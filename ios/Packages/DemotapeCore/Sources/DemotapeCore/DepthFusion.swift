import Foundation

// Depth sources, their noise model and robust fusion (ARCHITECTURE.md §4.6).
// Python mirror: tools/reference/depth_ref.py — keep both in sync.

public enum DepthSourceKind: String, Codable, CaseIterable {
    // `featurePoint` (ARKit raw feature points, §4.9) is appended last so the raw
    // values and declaration order of the older cases stay unchanged.
    case lidar, arRaycast, streetscape, monocular, featurePoint
}

public struct DepthMeasurement: Equatable {
    public var kind: DepthSourceKind
    public var range: Double                       // meters along the ray
    public var sigma: Double                       // 1-sigma meters

    public init(kind: DepthSourceKind, range: Double, sigma: Double) {
        self.kind = kind
        self.range = range
        self.sigma = sigma
    }
}

public enum DepthNoiseModel {
    /// Horizontal accuracy assumed for streetscape when the caller has none (meters).
    static let defaultGeoHorizontalAccuracy: Double = 5.0
    /// Relative error assumed for the monocular scale fit when the caller has none.
    static let defaultFitRelativeError: Double = 0.25

    /// Default 1-sigma for a source at a range. `geoHorizontalAccuracy` matters for streetscape.
    ///
    /// Reasoning per source (all values are 1-sigma, meters):
    /// - `lidar`: the iPhone/iPad dToF sensor is accurate to a couple of
    ///   centimeters close up and degrades roughly linearly towards its ~5 m
    ///   limit: `0.02 + 0.01 r` (2 cm floor, +1 % of range).
    /// - `arRaycast`: ARKit plane / estimated-plane hits depend on VIO feature
    ///   triangulation, whose error grows with distance and plane extrapolation:
    ///   `0.05 + 0.04 r`.
    /// - `streetscape`: ARCore building / terrain meshes are coarse (≈1 m mesh
    ///   error) and are positioned by VPS, so a horizontal localization error
    ///   shifts the wall along the ray. On average about half of the horizontal
    ///   error projects onto the range (oblique viewing), plus a 2 % range term
    ///   for heading error / mesh simplification:
    ///   `sqrt(1² + (0.5 h)² + (0.02 r)²)`, h defaulting to 5 m.
    /// - `monocular`: the network output is only as good as its metric scale
    ///   alignment. The relative RMSE of the fit (default 25 %) scales with
    ///   range, floored at 10 cm, plus 5 % for the per-pixel error the fit
    ///   cannot see: `max(0.1, e r) + 0.05 r`.
    /// - `featurePoint`: ARKit raw feature points are VIO triangulations; with
    ///   a hand-held baseline the depth error grows quadratically with range:
    ///   `0.05 + 0.03 r + 0.002 r²`.
    ///
    /// A non-finite `range` yields `.infinity` (never fused). Non-finite or
    /// negative optional inputs fall back to their defaults.
    public static func sigma(kind: DepthSourceKind, range: Double, geoHorizontalAccuracy: Double?,
                             fitRelativeError: Double?) -> Double {
        guard range.isFinite else { return Double.infinity }
        let r = max(0.0, range)
        switch kind {
        case .lidar:
            return 0.02 + 0.01 * r
        case .arRaycast:
            return 0.05 + 0.04 * r
        case .streetscape:
            var h = defaultGeoHorizontalAccuracy
            if let g = geoHorizontalAccuracy, g.isFinite, g >= 0 {
                h = g
            }
            let rangeTerm = 0.02 * r
            return (1.0 * 1.0 + h * h * 0.25 + rangeTerm * rangeTerm).squareRoot()
        case .monocular:
            var e = defaultFitRelativeError
            if let f = fitRelativeError, f.isFinite, f >= 0 {
                e = f
            }
            return max(0.1, e * r) + 0.05 * r
        case .featurePoint:
            return 0.05 + 0.03 * r + 0.002 * r * r
        }
    }

    /// Valid working ranges (meters) per source; measurements outside are dropped.
    public static func validRange(kind: DepthSourceKind) -> ClosedRange<Double> {
        switch kind {
        case .lidar:
            return 0.2...5.0
        case .arRaycast:
            return 0.2...15.0
        case .streetscape:
            return 1.0...200.0
        case .monocular:
            return 0.3...150.0
        case .featurePoint:
            return 0.2...80.0
        }
    }
}

public struct FusedDepth: Equatable {
    public var range: Double
    public var sigma: Double
    public var primary: DepthSourceKind            // largest weight
    public var contributors: [DepthSourceKind]     // surviving sources, largest weight first, unique

    public init(range: Double, sigma: Double, primary: DepthSourceKind, contributors: [DepthSourceKind]) {
        self.range = range
        self.sigma = sigma
        self.primary = primary
        self.contributors = contributors
    }
}

public enum DepthFusion {
    /// Measurements further than this many combined sigmas from the weighted median are rejected.
    static let rejectionSigmas: Double = 3.0

    /// Robust inverse-variance fusion: drop invalid/out-of-range, weighted median,
    /// reject > 3 sigma (combined) from median, then inverse-variance mean.
    ///
    /// Note: the weighted median of two conflicting measurements is the more
    /// precise one, so e.g. an ARKit raycast at 3 m (sigma 0.17) beats a
    /// streetscape hit at 40 m (sigma 2.8) — the nearer, sharper surface wins.
    public static func fuse(_ ms: [DepthMeasurement]) -> FusedDepth? {
        // 1. Validity filter.
        var valid: [(m: DepthMeasurement, w: Double)] = []
        for m in ms {
            guard m.range.isFinite, m.sigma.isFinite, m.sigma > 0 else { continue }
            guard DepthNoiseModel.validRange(kind: m.kind).contains(m.range) else { continue }
            let w = 1.0 / (m.sigma * m.sigma)
            guard w.isFinite, w > 0 else { continue }
            valid.append((m: m, w: w))
        }
        if valid.isEmpty { return nil }

        // 2. Weighted (lower) median: first element by ascending range whose
        //    cumulative weight reaches half of the total.
        let byRange = valid.sorted { lhs, rhs in
            if lhs.m.range != rhs.m.range { return lhs.m.range < rhs.m.range }
            if lhs.w != rhs.w { return lhs.w > rhs.w }
            return kindOrder(lhs.m.kind) < kindOrder(rhs.m.kind)
        }
        var total = 0.0
        for e in byRange { total += e.w }
        let half = 0.5 * total
        var median = byRange[byRange.count - 1].m
        var acc = 0.0
        for e in byRange {
            acc += e.w
            if acc >= half {
                median = e.m
                break
            }
        }

        // 3. Reject measurements more than 3 combined sigmas from the median.
        var survivors: [(m: DepthMeasurement, w: Double)] = []
        for e in valid {
            let limit = rejectionSigmas * (e.m.sigma * e.m.sigma + median.sigma * median.sigma).squareRoot()
            if abs(e.m.range - median.range) <= limit {
                survivors.append(e)
            }
        }
        if survivors.isEmpty { return nil }   // defensive: the median always survives

        // 4. Inverse-variance mean.
        var sw = 0.0
        var swr = 0.0
        for e in survivors {
            sw += e.w
            swr += e.w * e.m.range
        }
        let ordered = survivors.sorted { lhs, rhs in
            if lhs.w != rhs.w { return lhs.w > rhs.w }
            let lk = kindOrder(lhs.m.kind)
            let rk = kindOrder(rhs.m.kind)
            if lk != rk { return lk < rk }
            return lhs.m.range < rhs.m.range
        }
        var contributors: [DepthSourceKind] = []
        for e in ordered where !contributors.contains(e.m.kind) {
            contributors.append(e.m.kind)
        }
        return FusedDepth(range: swr / sw,
                          sigma: 1.0 / sw.squareRoot(),
                          primary: ordered[0].m.kind,
                          contributors: contributors)
    }

    /// Declaration order of `DepthSourceKind` (deterministic tie-break).
    static func kindOrder(_ kind: DepthSourceKind) -> Int {
        switch kind {
        case .lidar: return 0
        case .arRaycast: return 1
        case .streetscape: return 2
        case .monocular: return 3
        case .featurePoint: return 4
        }
    }
}
