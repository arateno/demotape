import CoreGraphics
import Foundation
import simd
import DemotapeCore

/// Lightweight, value-only snapshot of one `ARFrame` + `GARFrame`.
/// The `ARFrame` itself is never stored (retaining frames starves ARKit's
/// capture buffer pool).
struct FrameSample {
    /// `ARFrame.timestamp` (seconds, monotonic).
    var timestamp: TimeInterval
    /// ARKit camera → world. Camera frame: +X right, +Y up, +Z back (sensor / landscape-right).
    var cameraTransform: simd_float4x4
    var intrinsics: CameraIntrinsics
    /// ARKit world tracking is `.normal`.
    var arTrackingNormal: Bool
    /// ARCore Earth is tracking and `geoPose` is valid.
    var earthTracking: Bool
    var earthState: String
    var geoPose: GeoCameraPose?
    /// Output of `LocalizationGate` for this frame.
    var isLocalized: Bool
    /// `ARFrame.displayTransform(for: .portrait, viewportSize:)`: normalized sensor-image
    /// coordinates → normalized view coordinates. Only captured while the debug comment
    /// markers are on screen (nil otherwise).
    var displayTransform: CGAffineTransform?
    /// Size (points) of the AR view `displayTransform` was computed for.
    var viewportSize: CGSize?
}

/// Coarse grid of LiDAR z-depths (sensor orientation, row-major).
struct LiDARGrid {
    let columns: Int
    let rows: Int
    /// z-depth in meters along the optical axis; `.nan` where invalid / low confidence.
    let depths: [Float]
    /// `ARConfidenceLevel` raw values (0 low, 1 medium, 2 high).
    let confidences: [UInt8]
    let timestamp: TimeInterval

    /// Image point at the center of cell (column, row).
    func point(column: Int, row: Int) -> NormalizedPoint {
        NormalizedPoint(u: (Double(column) + 0.5) / Double(columns),
                        v: (Double(row) + 0.5) / Double(rows))
    }

    /// z-depth of the cell containing `n`, or nil.
    func depth(at n: NormalizedPoint) -> Double? {
        guard n.isInsideImage, columns > 0, rows > 0 else { return nil }
        let c = min(columns - 1, max(0, Int(n.u * Double(columns))))
        let r = min(rows - 1, max(0, Int(n.v * Double(rows))))
        let z = depths[r * columns + c]
        guard z.isFinite, z > 0 else { return nil }
        return Double(z)
    }
}

/// Center-of-view range measurements gathered on the main thread.
struct CenterMeasurements {
    var timestamp: TimeInterval
    var intrinsics: CameraIntrinsics
    /// Ranges in meters along the center ray; nil when the source has no value.
    var lidar: Double?
    var arRaycast: Double?
    var streetscape: Double?
    var geoHorizontalAccuracy: Double?
}

/// Everything the depth queue needs for one monocular inference besides the image.
struct MonoJob {
    var timestamp: TimeInterval
    var intrinsics: CameraIntrinsics
    var anchors: [DepthAnchor]
}

/// Result published by `DepthEngine` to the main thread.
struct DepthSnapshot {
    var timestamp: TimeInterval
    var fused: FusedDepth?
    /// Per-source center ranges (m). While `transparency?.isTransparent` is true the
    /// glass-sensitive ones (LiDAR, ARKit raycast) are reported but not fused.
    var lidar: Double?
    var arRaycast: Double?
    var streetscape: Double?
    var monocular: Double?
    /// Median range of ARKit raw feature points around the image center.
    var featurePoint: Double?
    /// Glass verdict for the center of the view (nil until the first center publication).
    var transparency: TransparencyVerdict?
    /// Glass-sensitive scale anchors dropped by the last monocular job.
    var rejectedGlassAnchors: Int = 0
    var scaleFit: ScaleFit?
    /// Latest relative depth map (sensor orientation) and the frame time it belongs to.
    var relativeMap: RelativeDepthMap?
    var mapTimestamp: TimeInterval?
    var lastInferenceMilliseconds: Double?

    func range(of kind: DepthSourceKind) -> Double? {
        switch kind {
        case .lidar: return lidar
        case .arRaycast: return arRaycast
        case .streetscape: return streetscape
        case .monocular: return monocular
        case .featurePoint: return featurePoint
        }
    }

    /// Metric z-depth from the monocular map at `n` if the map is fresh relative to `time`.
    func monocularDepth(at n: NormalizedPoint, time: TimeInterval) -> Double? {
        guard let map = relativeMap, let fit = scaleFit, let mapTime = mapTimestamp,
              abs(time - mapTime) <= AppConfig.monoMapMaxAge,
              let r = map.sample(n) else { return nil }
        return fit.metricDepth(relative: Double(r))
    }
}
