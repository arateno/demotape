import ARKit
import CoreVideo
import Foundation
import DemotapeCore

/// Reads a handful of values out of `ARDepthData` (LiDAR). The depth map is in
/// the sensor orientation and covers the same field of view as `capturedImage`,
/// so normalized image points map directly onto it.
enum LiDARSampler {
    /// Median z-depth (m) of a 3×3 patch at the image center; nil if unusable.
    static func centerDepth(_ depthData: ARDepthData) -> Double? {
        let buffer = depthData.depthMap
        guard isFloat32Depth(buffer) else { return nil }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        guard width >= 3, height >= 3 else { return nil }

        let valid = DepthNoiseModel.validRange(kind: .lidar)
        let cx = width / 2
        let cy = height / 2
        var values: [Float] = []
        values.reserveCapacity(9)
        for dy in -1...1 {
            let row = base.advanced(by: (cy + dy) * rowBytes).assumingMemoryBound(to: Float32.self)
            for dx in -1...1 {
                let z = row[cx + dx]
                if z.isFinite, valid.contains(Double(z)) {
                    values.append(z)
                }
            }
        }
        guard values.count >= 5 else { return nil }
        values.sort()
        return Double(values[values.count / 2])
    }

    /// Samples a coarse grid of z-depths. Low-confidence pixels become `.nan`.
    static func sampleGrid(_ depthData: ARDepthData, columns: Int, rows: Int,
                           timestamp: TimeInterval) -> LiDARGrid? {
        let buffer = depthData.depthMap
        guard columns > 0, rows > 0, isFloat32Depth(buffer) else { return nil }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        guard width > 0, height > 0 else { return nil }

        // Optional confidence map (8-bit, same size as the depth map).
        var confidenceBase: UnsafeMutableRawPointer?
        var confidenceRowBytes = 0
        var lockedConfidence: CVPixelBuffer?
        if let confidence = depthData.confidenceMap,
           CVPixelBufferGetPixelFormatType(confidence) == kCVPixelFormatType_OneComponent8,
           CVPixelBufferGetWidth(confidence) == width,
           CVPixelBufferGetHeight(confidence) == height {
            CVPixelBufferLockBaseAddress(confidence, .readOnly)
            lockedConfidence = confidence
            confidenceBase = CVPixelBufferGetBaseAddress(confidence)
            confidenceRowBytes = CVPixelBufferGetBytesPerRow(confidence)
        }
        defer {
            if let locked = lockedConfidence {
                CVPixelBufferUnlockBaseAddress(locked, .readOnly)
            }
        }

        let valid = DepthNoiseModel.validRange(kind: .lidar)
        var depths = [Float](repeating: .nan, count: columns * rows)
        var confidences = [UInt8](repeating: 0, count: columns * rows)
        for r in 0..<rows {
            let y = min(height - 1, Int((Double(r) + 0.5) / Double(rows) * Double(height)))
            let depthRow = base.advanced(by: y * rowBytes).assumingMemoryBound(to: Float32.self)
            for c in 0..<columns {
                let x = min(width - 1, Int((Double(c) + 0.5) / Double(columns) * Double(width)))
                var level: UInt8 = 2
                if let cb = confidenceBase {
                    level = cb.advanced(by: y * confidenceRowBytes + x)
                        .assumingMemoryBound(to: UInt8.self).pointee
                }
                let z = depthRow[x]
                let index = r * columns + c
                confidences[index] = level
                if level >= 1, z.isFinite, valid.contains(Double(z)) {
                    depths[index] = z
                }
            }
        }
        return LiDARGrid(columns: columns, rows: rows, depths: depths,
                         confidences: confidences, timestamp: timestamp)
    }

    private static func isFloat32Depth(_ buffer: CVPixelBuffer) -> Bool {
        let format = CVPixelBufferGetPixelFormatType(buffer)
        return format == kCVPixelFormatType_DepthFloat32
            || format == kCVPixelFormatType_OneComponent32Float
    }
}
