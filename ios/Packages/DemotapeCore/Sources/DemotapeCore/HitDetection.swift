import Foundation

public struct HitConfig: Equatable, Sendable {
    /// Cone around camera forward.
    public var halfFOVDegrees: Double = 30
    public var maxViewDistance: Double = 120
    public var fallbackProjectionDistance: Double = 20
    /// Visible if dist <= sceneDepth * ratio + margin.
    public var occlusionRatio: Double = 1.2
    public var occlusionMargin: Double = 1.5
    public var rehitInterval: TimeInterval = 10

    public init() {}
}

public struct HitResult: Equatable, Sendable {
    public var commentID: String
    public var isHit: Bool
    /// Camera → projection point, meters.
    public var distance: Double
    /// From camera forward.
    public var angleDegrees: Double
    /// Where it projects (if intrinsics given and the point is in front of the camera).
    public var imagePoint: NormalizedPoint?
    /// True when depth says something is in front.
    public var occluded: Bool
    /// Horizontal bearing of the projection point relative to the camera heading,
    /// degrees in (−180, 180]; positive = right / clockwise (seen from above).
    /// From `forwardENU` and the ENU offset projected on the (E, N) plane, so it
    /// does not depend on device roll. 0 when either horizontal vector is ~zero.
    public var relativeBearingDegrees: Double

    public init(commentID: String, isHit: Bool, distance: Double, angleDegrees: Double,
                imagePoint: NormalizedPoint?, occluded: Bool, relativeBearingDegrees: Double = 0) {
        self.commentID = commentID
        self.isHit = isHit
        self.distance = distance
        self.angleDegrees = angleDegrees
        self.imagePoint = imagePoint
        self.occluded = occluded
        self.relativeBearingDegrees = relativeBearingDegrees
    }
}

public struct HitDetector {
    public var config: HitConfig

    public init(config: HitConfig = HitConfig()) {
        self.config = config
    }

    /// `sceneRange(n)` returns metric range at a normalized image point or nil.
    /// Rules: dist <= maxViewDistance AND angle <= halfFOV AND
    ///        (no depth available at its image point OR dist <= range*ratio + margin).
    /// When `intrinsics` is nil, uses `centerRange` for the occlusion test.
    /// Non-finite / non-positive ranges count as "no depth". One result per comment, same order.
    public func evaluate(comments: [Comment], camera: GeoCameraPose,
                         intrinsics: CameraIntrinsics?, centerRange: Double?,
                         sceneRange: (NormalizedPoint) -> Double?) -> [HitResult] {
        let forward = camera.forwardENU
        var out: [HitResult] = []
        out.reserveCapacity(comments.count)
        for comment in comments {
            let point = comment.projectionPoint(fallbackDistance: config.fallbackProjectionDistance)
            let rel = Geodesy.enu(of: point, from: camera.coordinate)
            let dist = rel.length
            let cosAngle = Swift.min(1.0, Swift.max(-1.0, rel.normalized.dot(forward)))
            let angle = acos(cosAngle) * 180.0 / Double.pi

            var imagePoint: NormalizedPoint? = nil
            var sceneR: Double? = nil
            if let k = intrinsics {
                imagePoint = k.project(camera.cameraVector(fromENU: rel))
                if let ip = imagePoint, ip.isInsideImage {
                    sceneR = HitDetector.usableRange(sceneRange(ip))
                }
            } else {
                sceneR = HitDetector.usableRange(centerRange)
            }

            var occluded = false
            if let r = sceneR {
                occluded = dist > r * config.occlusionRatio + config.occlusionMargin
            }
            let isHit = dist <= config.maxViewDistance && angle <= config.halfFOVDegrees && !occluded
            let bearing = HitDetector.relativeBearingDegrees(offset: rel, forward: forward)
            out.append(HitResult(commentID: comment.id, isHit: isHit, distance: dist,
                                 angleDegrees: angle, imagePoint: imagePoint, occluded: occluded,
                                 relativeBearingDegrees: bearing))
        }
        return out
    }

    /// Horizontal vectors shorter than this (meters / unit length) have no bearing.
    static let minHorizontalLength: Double = 1e-9

    /// Signed angle from `forward` to `offset`, both projected on the horizontal
    /// (E, N) plane: degrees in (−180, 180], positive = clockwise / right (a target
    /// east of a north-facing camera is +90). 0 if either projection is ~zero
    /// (looking straight up/down, target directly above/below) or non-finite.
    static func relativeBearingDegrees(offset: Vec3, forward: Vec3) -> Double {
        let offsetE = offset.x
        let offsetN = offset.y
        let forwardE = forward.x
        let forwardN = forward.y
        let offsetLength = (offsetE * offsetE + offsetN * offsetN).squareRoot()
        let forwardLength = (forwardE * forwardE + forwardN * forwardN).squareRoot()
        guard offsetLength.isFinite, forwardLength.isFinite else { return 0.0 }
        guard offsetLength > minHorizontalLength, forwardLength > minHorizontalLength else { return 0.0 }
        // heading(v) = atan2(E, N); the difference heading(offset) - heading(forward)
        // is atan2(cross, dot) with the clockwise-positive cross product below.
        let crossValue = offsetE * forwardN - offsetN * forwardE
        let dotValue = offsetE * forwardE + offsetN * forwardN
        let degrees = atan2(crossValue, dotValue) * 180.0 / Double.pi
        guard degrees.isFinite else { return 0.0 }
        if degrees <= -180.0 { return 180.0 }
        return degrees
    }

    static func usableRange(_ r: Double?) -> Double? {
        guard let value = r, value.isFinite, value > 0 else {
            return nil
        }
        return value
    }
}

/// Turns per-frame hits into "show now" events with a re-hit cooldown.
public struct HitScheduler {
    public var rehitInterval: TimeInterval
    private var shown: [String: Date] = [:]

    public init(rehitInterval: TimeInterval) {
        self.rehitInterval = rehitInterval
    }

    /// Returns ids that should start streaming now (in `results` order): hits that
    /// were never shown or whose last showing is at least `rehitInterval` old.
    /// Forgets ids not in `knownIDs`; results whose id is not in `knownIDs` are ignored.
    public mutating func update(results: [HitResult], knownIDs: Set<String>, now: Date) -> [String] {
        shown = shown.filter { knownIDs.contains($0.key) }
        var out: [String] = []
        for result in results {
            if !result.isHit || !knownIDs.contains(result.commentID) {
                continue
            }
            if let last = shown[result.commentID], now.timeIntervalSince(last) < rehitInterval {
                continue
            }
            shown[result.commentID] = now
            out.append(result.commentID)
        }
        return out
    }

    public func lastShown(_ id: String) -> Date? {
        return shown[id]
    }
}
