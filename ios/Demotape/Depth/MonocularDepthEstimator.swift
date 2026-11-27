import Accelerate
import CoreML
import CoreVideo
import Foundation
import Vision
import os
import DemotapeCore

/// Depth Anything V2 (Core ML) → `RelativeDepthMap` in sensor orientation.
///
/// The compiled model is looked up at runtime, so the app builds and runs when
/// the optional `.mlpackage` was not downloaded (`init?` then returns nil).
/// Not thread-safe: use from one serial queue.
final class MonocularDepthEstimator {
    private static let log = Logger(subsystem: "net.uebit.arateno.demotape", category: "mono-depth")

    private let request: VNCoreMLRequest

    init?() {
        guard let url = Bundle.main.url(forResource: AppConfig.depthModelName,
                                        withExtension: "mlmodelc") else {
            Self.log.debug("depth model not bundled; monocular depth disabled")
            return nil
        }
        do {
            let configuration = MLModelConfiguration()
            configuration.computeUnits = .all
            let model = try MLModel(contentsOf: url, configuration: configuration)
            let visionModel = try VNCoreMLModel(for: model)
            let request = VNCoreMLRequest(model: visionModel)
            // Stretch the whole sensor image onto the network input so that
            // normalized image coordinates map 1:1 onto the output.
            request.imageCropAndScaleOption = .scaleFill
            self.request = request
        } catch {
            Self.log.error("failed to load depth model: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// Runs one inference synchronously. `pixelBuffer` is `ARFrame.capturedImage`
    /// (sensor orientation); `.up` keeps the output in the same orientation.
    func estimate(pixelBuffer: CVPixelBuffer) -> RelativeDepthMap? {
        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .up, options: [:])
        do {
            try handler.perform([request])
        } catch {
            Self.log.debug("inference failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
        guard let results = request.results else { return nil }
        for observation in results {
            if let pixelObservation = observation as? VNPixelBufferObservation {
                return Self.map(from: pixelObservation.pixelBuffer)
            }
            if let featureObservation = observation as? VNCoreMLFeatureValueObservation {
                if let array = featureObservation.featureValue.multiArrayValue {
                    return Self.map(from: array)
                }
                if let buffer = featureObservation.featureValue.imageBufferValue {
                    return Self.map(from: buffer)
                }
            }
        }
        return nil
    }

    // MARK: - CVPixelBuffer → RelativeDepthMap

    static func map(from buffer: CVPixelBuffer) -> RelativeDepthMap? {
        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        guard width > 0, height > 0, !CVPixelBufferIsPlanar(buffer) else { return nil }
        let format = CVPixelBufferGetPixelFormatType(buffer)

        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)

        var values = [Float](repeating: 0, count: width * height)
        var converted = false

        switch format {
        case kCVPixelFormatType_OneComponent16Half,
             kCVPixelFormatType_DepthFloat16,
             kCVPixelFormatType_DisparityFloat16:
            guard rowBytes >= width * 2 else { return nil }
            converted = convertFloat16(source: base, sourceRowBytes: rowBytes,
                                       width: width, height: height, into: &values)

        case kCVPixelFormatType_OneComponent32Float,
             kCVPixelFormatType_DepthFloat32,
             kCVPixelFormatType_DisparityFloat32:
            guard rowBytes >= width * MemoryLayout<Float>.stride else { return nil }
            values.withUnsafeMutableBytes { destination in
                guard let destinationBase = destination.baseAddress else { return }
                let destinationRowBytes = width * MemoryLayout<Float>.stride
                for y in 0..<height {
                    memcpy(destinationBase.advanced(by: y * destinationRowBytes),
                           base.advanced(by: y * rowBytes),
                           destinationRowBytes)
                }
                converted = true
            }

        case kCVPixelFormatType_OneComponent8:
            guard rowBytes >= width else { return nil }
            for y in 0..<height {
                let row = base.advanced(by: y * rowBytes).assumingMemoryBound(to: UInt8.self)
                for x in 0..<width {
                    values[y * width + x] = Float(row[x]) / 255
                }
            }
            converted = true

        default:
            log.debug("unsupported depth pixel format \(format)")
        }

        guard converted else { return nil }
        return RelativeDepthMap(width: width, height: height, values: values)
    }

    // MARK: - MLMultiArray → RelativeDepthMap

    static func map(from array: MLMultiArray) -> RelativeDepthMap? {
        let shape = array.shape.map { $0.intValue }
        guard shape.count >= 2 else { return nil }
        let height = shape[shape.count - 2]
        let width = shape[shape.count - 1]
        let count = array.count
        // Leading dimensions (batch / channel) must all be 1.
        guard width > 0, height > 0, count == width * height else { return nil }

        let strides = array.strides.map { $0.intValue }
        let contiguous = strides.count == shape.count
            && strides[strides.count - 1] == 1
            && strides[strides.count - 2] == width

        var values = [Float](repeating: 0, count: count)
        var converted = false

        if contiguous {
            switch array.dataType {
            case .float32:
                array.withUnsafeBytes { raw in
                    guard let source = raw.baseAddress,
                          raw.count >= count * MemoryLayout<Float>.stride else { return }
                    values.withUnsafeMutableBytes { destination in
                        guard let destinationBase = destination.baseAddress else { return }
                        memcpy(destinationBase, source, count * MemoryLayout<Float>.stride)
                        converted = true
                    }
                }
            case .float16:
                array.withUnsafeBytes { raw in
                    guard let source = raw.baseAddress, raw.count >= count * 2 else { return }
                    converted = convertFloat16(source: source, sourceRowBytes: width * 2,
                                               width: width, height: height, into: &values)
                }
            case .double:
                array.withUnsafeBytes { raw in
                    guard raw.count >= count * MemoryLayout<Double>.stride else { return }
                    let source = raw.bindMemory(to: Double.self)
                    for i in 0..<count {
                        values[i] = Float(source[i])
                    }
                    converted = true
                }
            default:
                break
            }
        }

        if !converted {
            // Slow but always-correct path (non-contiguous layout or other data types).
            for i in 0..<count {
                values[i] = array[i].floatValue
            }
        }
        return RelativeDepthMap(width: width, height: height, values: values)
    }

    // MARK: - Float16 → Float32 (vImage)

    private static func convertFloat16(source: UnsafeRawPointer, sourceRowBytes: Int,
                                       width: Int, height: Int,
                                       into values: inout [Float]) -> Bool {
        guard values.count == width * height else { return false }
        return values.withUnsafeMutableBytes { destination -> Bool in
            guard let destinationBase = destination.baseAddress else { return false }
            var sourceBuffer = vImage_Buffer(data: UnsafeMutableRawPointer(mutating: source),
                                             height: vImagePixelCount(height),
                                             width: vImagePixelCount(width),
                                             rowBytes: sourceRowBytes)
            var destinationBuffer = vImage_Buffer(data: destinationBase,
                                                  height: vImagePixelCount(height),
                                                  width: vImagePixelCount(width),
                                                  rowBytes: width * MemoryLayout<Float>.stride)
            let status = vImageConvert_Planar16FtoPlanarF(&sourceBuffer, &destinationBuffer,
                                                          vImage_Flags(kvImageNoFlags))
            return status == kvImageNoError
        }
    }
}
