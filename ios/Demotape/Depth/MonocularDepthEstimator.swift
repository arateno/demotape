import Accelerate
import CoreML
import CoreVideo
import Foundation
import Vision
import os
import DemotapeCore

/// Depth Anything V2 (Core ML) → `RelativeDepthMap` in sensor orientation.
///
/// The model is looked up at runtime, so the app builds and runs when the
/// optional `.mlpackage` was not downloaded (`init?` then returns nil).
/// `Resources/Models` is bundled as a folder reference (see project.yml), so the
/// package arrives uncompiled and is compiled on the device once, then cached.
/// Not thread-safe: use from one serial queue (it may block for seconds the
/// first time while compiling).
final class MonocularDepthEstimator {
    private static let log = Logger(subsystem: "net.uebit.arateno.demotape", category: "mono-depth")

    private let request: VNCoreMLRequest

    init?() {
        guard let url = Self.compiledModelURL() else {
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

    // MARK: - Model lookup

    /// A precompiled `.mlmodelc` (bundle root or `Models/`), otherwise the
    /// `.mlpackage` from `Models/` compiled into Caches (re-compiled when the
    /// bundled package changes). nil when no model is bundled or compiling fails.
    private static func compiledModelURL() -> URL? {
        let name = AppConfig.depthModelName
        let subdirectory = AppConfig.depthModelSubdirectory
        let bundle = Bundle.main
        if let url = bundle.url(forResource: name, withExtension: "mlmodelc")
            ?? bundle.url(forResource: name, withExtension: "mlmodelc", subdirectory: subdirectory) {
            return url
        }
        guard let package = bundle.url(forResource: name, withExtension: "mlpackage",
                                       subdirectory: subdirectory) else {
            return nil
        }

        let fileManager = FileManager.default
        do {
            let caches = try fileManager.url(for: .cachesDirectory, in: .userDomainMask,
                                             appropriateFor: nil, create: true)
            let directory = caches.appendingPathComponent("DepthModel", isDirectory: true)
            let cached = directory.appendingPathComponent(
                "\(name)-\(fingerprint(of: package)).mlmodelc", isDirectory: true)
            if fileManager.fileExists(atPath: cached.path) {
                return cached
            }
            log.info("compiling the depth model (first launch)")
            let compiled = try MLModel.compileModel(at: package)
            // Drop models compiled from older packages, then keep the new one.
            try? fileManager.removeItem(at: directory)
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            try fileManager.moveItem(at: compiled, to: cached)
            return cached
        } catch {
            log.error("failed to compile depth model: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// Cheap, stable identity of a bundled package: file count + total size.
    private static func fingerprint(of package: URL) -> String {
        var count = 0
        var bytes: Int64 = 0
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey]
        if let enumerator = FileManager.default.enumerator(at: package, includingPropertiesForKeys: keys) {
            for case let file as URL in enumerator {
                guard let values = try? file.resourceValues(forKeys: Set(keys)),
                      values.isRegularFile == true else { continue }
                count += 1
                bytes += Int64(values.fileSize ?? 0)
            }
        }
        return "\(count)-\(bytes)"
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

        // Rows may be padded (e.g. a pixel-buffer backed output), so honour the row
        // stride; the innermost dimension must be dense for the fast paths.
        let strides = array.strides.map { $0.intValue }
        let rowStride = strides.count == shape.count ? strides[strides.count - 2] : 0
        let rowsAreDense = strides.count == shape.count
            && strides[strides.count - 1] == 1
            && rowStride >= width
        let elementsSpanned = (height - 1) * rowStride + width

        var values = [Float](repeating: 0, count: count)
        var converted = false

        if rowsAreDense {
            switch array.dataType {
            case .float32:
                array.withUnsafeBytes { raw in
                    let elementSize = MemoryLayout<Float>.stride
                    guard let source = raw.baseAddress, raw.count >= elementsSpanned * elementSize else {
                        return
                    }
                    values.withUnsafeMutableBytes { destination in
                        guard let destinationBase = destination.baseAddress else { return }
                        for y in 0..<height {
                            memcpy(destinationBase.advanced(by: y * width * elementSize),
                                   source.advanced(by: y * rowStride * elementSize),
                                   width * elementSize)
                        }
                        converted = true
                    }
                }
            case .float16:
                array.withUnsafeBytes { raw in
                    guard let source = raw.baseAddress, raw.count >= elementsSpanned * 2 else { return }
                    converted = convertFloat16(source: source, sourceRowBytes: rowStride * 2,
                                               width: width, height: height, into: &values)
                }
            case .double:
                array.withUnsafeBytes { raw in
                    guard raw.count >= elementsSpanned * MemoryLayout<Double>.stride else { return }
                    let source = raw.bindMemory(to: Double.self)
                    for y in 0..<height {
                        for x in 0..<width {
                            values[y * width + x] = Float(source[y * rowStride + x])
                        }
                    }
                    converted = true
                }
            default:
                break
            }
        }

        if !converted {
            // Slow but always-correct path (any layout / data type): index by
            // coordinates so the array's own strides are applied.
            var key = [NSNumber](repeating: 0, count: shape.count)
            for y in 0..<height {
                key[shape.count - 2] = NSNumber(value: y)
                for x in 0..<width {
                    key[shape.count - 1] = NSNumber(value: x)
                    values[y * width + x] = array[key].floatValue
                }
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
