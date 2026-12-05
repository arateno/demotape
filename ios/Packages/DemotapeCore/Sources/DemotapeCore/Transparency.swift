import Foundation

// Transparent surfaces / glass (ARCHITECTURE.md §4.9).
// Python mirror: tools/reference/transparency_ref.py — keep both in sync.
//
// With glass in front of the camera, LiDAR and ARKit plane raycasts return the
// GLASS distance. These helpers compare such glass-sensitive sources against
// independent evidence that glass does not fool (ARKit raw feature points,
// streetscape geometry, monocular depth scaled with independent anchors only)
// so the app can fall back to the image depth.

public struct TransparencyConfig: Equatable {
    /// `far` must exceed `near * ratio` ...
    public var ratio: Double = 1.6
    /// ... and `near + minGap` (meters).
    public var minGap: Double = 1.0
    /// The verdict stays transparent this long after the last positive frame.
    public var holdSeconds: TimeInterval = 1.5
    /// Normalized radius around the image center.
    public var centerRadius: Double = 0.12
    public var minCenterFeaturePoints: Int = 3

    public init() {}
}

public enum TransparencyRule {
    /// Sources that report the glass surface itself.
    public static let glassSensitiveKinds: Set<DepthSourceKind> = [.lidar, .arRaycast]
    /// Sources that see the scene behind clean glass.
    public static let independentKinds: Set<DepthSourceKind> = [.featurePoint, .streetscape]

    /// near (glass-sensitive) vs far (independent) ranges — same quantity (both range or both z).
    /// True when `far > near * ratio && far - near > minGap`; false unless both are finite and > 0.
    public static func isTransparentHit(near: Double, far: Double, config: TransparencyConfig) -> Bool {
        guard near.isFinite, far.isFinite, near > 0, far > 0 else { return false }
        return far > near * config.ratio && far - near > config.minGap
    }

    /// Median range of `.featurePoint` anchors within `centerRadius` of the image center
    /// (Euclidean distance in normalized u,v from (0.5, 0.5), boundary included; z converted
    /// to range with `intrinsics.rangePerDepth`); nil if fewer than `minCenterFeaturePoints`.
    /// The median is the LOWER median for even counts (the nearer of the two middle values).
    /// Anchors whose range is non-finite or <= 0 are ignored.
    public static func centerFeatureRange(anchors: [DepthAnchor], intrinsics: CameraIntrinsics,
                                          config: TransparencyConfig) -> Double? {
        var ranges: [Double] = []
        for anchor in anchors {
            if anchor.kind != .featurePoint { continue }
            let du = anchor.point.u - 0.5
            let dv = anchor.point.v - 0.5
            let distance = (du * du + dv * dv).squareRoot()
            guard distance.isFinite, distance <= config.centerRadius else { continue }
            let range = anchor.metricDepth * intrinsics.rangePerDepth(at: anchor.point)
            guard range.isFinite, range > 0 else { continue }
            ranges.append(range)
        }
        if ranges.isEmpty || ranges.count < config.minCenterFeaturePoints { return nil }
        return lowerMedian(ranges)
    }

    /// Drops glass-sensitive anchors that `independentFit` says are transparent hits at their pixel
    /// (anchor.metricDepth vs independentFit.metricDepth(relative: map.sample(point))).
    /// Keeps everything when `independentFit` is nil; anchors of other kinds and anchors
    /// without a usable independent depth are kept unchanged. Order is preserved.
    public static func filterAnchors(_ anchors: [DepthAnchor], map: RelativeDepthMap,
                                     independentFit: ScaleFit?, config: TransparencyConfig)
        -> (kept: [DepthAnchor], rejected: Int) {
        guard let fit = independentFit else {
            return (kept: anchors, rejected: 0)
        }
        var kept: [DepthAnchor] = []
        kept.reserveCapacity(anchors.count)
        var rejected = 0
        for anchor in anchors {
            var drop = false
            if glassSensitiveKinds.contains(anchor.kind) {
                if let sample = map.sample(anchor.point),
                   let independentDepth = fit.metricDepth(relative: Double(sample)) {
                    drop = isTransparentHit(near: anchor.metricDepth, far: independentDepth, config: config)
                }
            }
            if drop {
                rejected += 1
            } else {
                kept.append(anchor)
            }
        }
        return (kept: kept, rejected: rejected)
    }

    /// Lower median: the element at index `(count - 1) / 2` of the sorted values; nil when empty.
    static func lowerMedian(_ xs: [Double]) -> Double? {
        if xs.isEmpty { return nil }
        let s = xs.sorted()
        return s[(s.count - 1) / 2]
    }
}

public struct TransparencyVerdict: Equatable {
    /// Includes the hold period.
    public var isTransparent: Bool
    /// Min of the glass-sensitive center ranges (this frame).
    public var nearRange: Double?
    /// Median (lower) of the independent center ranges (this frame).
    public var farEstimate: Double?
    /// Kinds that formed `farEstimate`, unique, in `DepthSourceKind` declaration order.
    public var evidence: [DepthSourceKind]

    public init(isTransparent: Bool, nearRange: Double?, farEstimate: Double?, evidence: [DepthSourceKind]) {
        self.isTransparent = isTransparent
        self.nearRange = nearRange
        self.farEstimate = farEstimate
        self.evidence = evidence
    }
}

public struct TransparencyDetector {
    public var config: TransparencyConfig
    public private(set) var isTransparent: Bool
    /// Time (same clock as `now`) until which the verdict stays transparent.
    private var holdUntil: TimeInterval

    public init(config: TransparencyConfig = TransparencyConfig()) {
        self.config = config
        self.isTransparent = false
        self.holdUntil = -Double.infinity
    }

    /// `measurements`: center measurements of any kinds (lidar/arRaycast/streetscape/featurePoint/monocular).
    /// The monocular one must come from the independent fit. Measurements with a non-finite or
    /// non-positive range are ignored (sigma is not used).
    ///
    /// near = min range over the glass-sensitive kinds; far = lower median over all other kinds.
    /// Transparent when `isTransparentHit(near:far:)`; stays transparent for `holdSeconds` after the
    /// last positive frame. `nearRange` / `farEstimate` / `evidence` always describe THIS frame.
    /// Non-finite `now` → no state change (the verdict carries the previous `isTransparent`).
    public mutating func update(measurements: [DepthMeasurement], now: TimeInterval) -> TransparencyVerdict {
        var near: Double? = nil
        var farRanges: [Double] = []
        var farKinds: [DepthSourceKind] = []
        for m in measurements {
            guard m.range.isFinite, m.range > 0 else { continue }
            if TransparencyRule.glassSensitiveKinds.contains(m.kind) {
                if let n = near {
                    near = min(n, m.range)
                } else {
                    near = m.range
                }
            } else {
                farRanges.append(m.range)
                if !farKinds.contains(m.kind) {
                    farKinds.append(m.kind)
                }
            }
        }
        let far = TransparencyRule.lowerMedian(farRanges)
        let evidence = farKinds.sorted { lhs, rhs in
            return DepthFusion.kindOrder(lhs) < DepthFusion.kindOrder(rhs)
        }

        guard now.isFinite else {
            return TransparencyVerdict(isTransparent: isTransparent, nearRange: near,
                                       farEstimate: far, evidence: evidence)
        }

        var positive = false
        if let n = near, let f = far {
            positive = TransparencyRule.isTransparentHit(near: n, far: f, config: config)
        }
        if positive {
            holdUntil = now + config.holdSeconds
        }
        isTransparent = positive || now < holdUntil
        return TransparencyVerdict(isTransparent: isTransparent, nearRange: near,
                                   farEstimate: far, evidence: evidence)
    }

    /// Clears the hold; `isTransparent` becomes false.
    public mutating func reset() {
        isTransparent = false
        holdUntil = -Double.infinity
    }
}
