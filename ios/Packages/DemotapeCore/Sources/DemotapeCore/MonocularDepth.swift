import Foundation

// Monocular relative depth → metric depth (ARCHITECTURE.md §4.6).
// Python mirror: tools/reference/depth_ref.py — keep both in sync.

/// Relative depth map from the monocular network (sensor orientation, row-major).
public struct RelativeDepthMap {
    public let width: Int
    public let height: Int
    public let values: [Float]

    public init(width: Int, height: Int, values: [Float]) {
        self.width = width
        self.height = height
        self.values = values
    }

    /// Bilinear sample at pixel centers (`x = u*width - 0.5`, `y = v*height - 0.5`,
    /// clamped to the edge pixels). nil outside `[0,1]`, for a malformed map
    /// (`values.count != width*height`) or when any of the four corners is
    /// non-finite.
    public func sample(_ n: NormalizedPoint) -> Float? {
        guard width > 0, height > 0, values.count == width * height else { return nil }
        let u = n.u
        let v = n.v
        guard u.isFinite, v.isFinite else { return nil }
        guard u >= 0, u <= 1, v >= 0, v <= 1 else { return nil }

        let x = min(max(u * Double(width) - 0.5, 0.0), Double(width - 1))
        let y = min(max(v * Double(height) - 0.5, 0.0), Double(height - 1))
        let x0 = Int(x.rounded(.down))
        let y0 = Int(y.rounded(.down))
        let x1 = min(x0 + 1, width - 1)
        let y1 = min(y0 + 1, height - 1)
        let fx = x - Double(x0)
        let fy = y - Double(y0)

        let f00 = values[y0 * width + x0]
        let f10 = values[y0 * width + x1]
        let f01 = values[y1 * width + x0]
        let f11 = values[y1 * width + x1]
        guard f00.isFinite, f10.isFinite, f01.isFinite, f11.isFinite else { return nil }

        let v00 = Double(f00)
        let v10 = Double(f10)
        let v01 = Double(f01)
        let v11 = Double(f11)
        let top = v00 + (v10 - v00) * fx
        let bottom = v01 + (v11 - v01) * fx
        let out = Float(top + (bottom - top) * fy)
        return out.isFinite ? out : nil
    }
}

/// Metric anchor for scale alignment: network value at a pixel + known metric z-depth.
public struct DepthAnchor: Equatable {
    public var point: NormalizedPoint
    public var metricDepth: Double                 // z (optical axis), meters
    public var weight: Double                      // 0...1 confidence
    public var kind: DepthSourceKind

    public init(point: NormalizedPoint, metricDepth: Double, weight: Double, kind: DepthSourceKind) {
        self.point = point
        self.metricDepth = metricDepth
        self.weight = weight
        self.kind = kind
    }
}

public enum RelativeDepthModel: String, Codable {
    case inverseDepth, depth
}

public struct ScaleFit: Equatable {
    public var model: RelativeDepthModel           // inverseDepth: 1/z = a*r + b ; depth: z = a*r + b
    public var a: Double
    public var b: Double
    public var relativeRMSE: Double                // RMS of (z_pred - z)/z over inliers
    public var inlierCount: Int

    public init(model: RelativeDepthModel, a: Double, b: Double, relativeRMSE: Double, inlierCount: Int) {
        self.model = model
        self.a = a
        self.b = b
        self.relativeRMSE = relativeRMSE
        self.inlierCount = inlierCount
    }

    /// Metric z-depth for a network value; nil if non-positive / non-finite.
    public func metricDepth(relative r: Double) -> Double? {
        guard r.isFinite else { return nil }
        let t = a * r + b
        guard t.isFinite, t > 0 else { return nil }
        let z: Double
        switch model {
        case .inverseDepth:
            z = 1.0 / t
        case .depth:
            z = t
        }
        guard z.isFinite, z > 0 else { return nil }
        return z
    }
}

/// Robust (IRLS + Huber) affine alignment of the network output to metric anchors,
/// trying both models and keeping the one with lower error; temporally smoothed.
public final class MonocularScaleAligner {
    public var minAnchors: Int = 8
    public var smoothing: Double = 0.3             // EMA weight of the new fit
    public var maxAcceptableRelativeRMSE: Double = 0.35

    public private(set) var current: ScaleFit?

    /// Anchors with a metric depth outside this range are ignored (meters).
    static let anchorDepthRange: ClosedRange<Double> = 0.2...200.0
    /// `metricDepth(map:at:)` returns nil outside this range (meters).
    static let outputDepthRange: ClosedRange<Double> = 0.2...300.0
    static let irlsIterations: Int = 8
    static let huberK: Double = 1.345
    static let madToSigma: Double = 1.4826
    /// |(z_pred - z)/z| below this counts as an inlier.
    static let inlierRelativeError: Double = 0.3
    /// Prediction change (relative) above which the EMA is bypassed.
    static let rescaleJump: Double = 0.25

    public init() {}

    /// Fit from anchors sampled on `map`; updates `current` if acceptable. Returns the raw fit.
    ///
    /// `current` becomes the raw fit when there was none, when the model
    /// changed, or when the prediction at the anchors' median network value
    /// moved by more than 25 % (the network re-scaled its output); otherwise
    /// `a` and `b` are blended with `smoothing`.
    @discardableResult
    public func update(map: RelativeDepthMap, anchors: [DepthAnchor]) -> ScaleFit? {
        guard let result = rawFit(map: map, anchors: anchors) else { return nil }
        let raw = result.fit

        if raw.relativeRMSE <= maxAcceptableRelativeRMSE {
            if let cur = current, cur.model == raw.model {
                let rMed = MonocularScaleAligner.median(result.rs)
                var jump = true
                if let pNew = raw.metricDepth(relative: rMed), let pCur = cur.metricDepth(relative: rMed) {
                    jump = abs(pNew - pCur) / pCur > MonocularScaleAligner.rescaleJump
                }
                if jump {
                    current = raw
                } else {
                    let s = min(max(smoothing, 0.0), 1.0)
                    current = ScaleFit(model: raw.model,
                                       a: cur.a + s * (raw.a - cur.a),
                                       b: cur.b + s * (raw.b - cur.b),
                                       relativeRMSE: raw.relativeRMSE,
                                       inlierCount: raw.inlierCount)
                }
            } else {
                current = raw
            }
        }
        return raw
    }

    /// The same robust fit `update` computes, but without the EMA and without
    /// touching `current` (ARCHITECTURE.md §4.9: used for the fit over
    /// independent anchors only). The result is NOT checked against
    /// `maxAcceptableRelativeRMSE`; like `update`, it is the raw fit.
    public func fit(map: RelativeDepthMap, anchors: [DepthAnchor]) -> ScaleFit? {
        guard let result = rawFit(map: map, anchors: anchors) else { return nil }
        return result.fit
    }

    /// Samples the anchors on `map` and fits both models, keeping the one with
    /// the lower relative RMSE. Also returns the sampled network values (the
    /// EMA in `update` needs their median). Reads no mutable state but the
    /// tuning properties.
    private func rawFit(map: RelativeDepthMap, anchors: [DepthAnchor]) -> (fit: ScaleFit, rs: [Double])? {
        var rs: [Double] = []
        var zs: [Double] = []
        var ws: [Double] = []
        for anchor in anchors {
            let z = anchor.metricDepth
            guard z.isFinite, MonocularScaleAligner.anchorDepthRange.contains(z) else { continue }
            guard anchor.weight.isFinite, anchor.weight > 0 else { continue }
            guard let sample = map.sample(anchor.point) else { continue }
            let r = Double(sample)
            guard r.isFinite else { continue }
            rs.append(r)
            zs.append(z)
            ws.append(anchor.weight)
        }
        if rs.count < max(minAnchors, 2) { return nil }

        var best: ScaleFit? = nil
        let models: [RelativeDepthModel] = [.inverseDepth, .depth]
        for model in models {
            guard let candidate = fitModel(model, rs: rs, zs: zs, ws: ws) else { continue }
            if let b = best {
                if candidate.relativeRMSE < b.relativeRMSE { best = candidate }
            } else {
                best = candidate
            }
        }
        guard let raw = best else { return nil }
        return (fit: raw, rs: rs)
    }

    public func reset() {
        current = nil
    }

    /// Metric z-depth at a point using `current`; nil without a fit or outside 0.2...300 m.
    public func metricDepth(map: RelativeDepthMap, at n: NormalizedPoint) -> Double? {
        guard let fit = current else { return nil }
        guard let sample = map.sample(n) else { return nil }
        guard let z = fit.metricDepth(relative: Double(sample)) else { return nil }
        guard MonocularScaleAligner.outputDepthRange.contains(z) else { return nil }
        return z
    }

    // MARK: - Fitting

    /// IRLS/Huber fit of one model; nil when degenerate, wrong-signed or with too few inliers.
    private func fitModel(_ model: RelativeDepthModel, rs: [Double], zs: [Double], ws: [Double]) -> ScaleFit? {
        let n = rs.count
        var ts: [Double] = []
        ts.reserveCapacity(n)
        for z in zs {
            switch model {
            case .inverseDepth:
                ts.append(1.0 / z)
            case .depth:
                ts.append(z)
            }
        }
        guard let first = MonocularScaleAligner.weightedLineFit(rs: rs, ts: ts, ws: ws) else { return nil }
        var a = first.a
        var b = first.b

        for _ in 0..<MonocularScaleAligner.irlsIterations {
            var res: [Double] = []
            res.reserveCapacity(n)
            for i in 0..<n {
                res.append(ts[i] - (a * rs[i] + b))
            }
            let med = MonocularScaleAligner.median(res)
            var deviations: [Double] = []
            deviations.reserveCapacity(n)
            for x in res {
                deviations.append(abs(x - med))
            }
            let scale = MonocularScaleAligner.madToSigma * MonocularScaleAligner.median(deviations)
            if !(scale > 1e-12) { break }          // (near) perfect fit
            let k = MonocularScaleAligner.huberK * scale
            var robust: [Double] = []
            robust.reserveCapacity(n)
            for i in 0..<n {
                let ar = abs(res[i])
                robust.append(ws[i] * (ar <= k ? 1.0 : k / ar))
            }
            guard let next = MonocularScaleAligner.weightedLineFit(rs: rs, ts: ts, ws: robust) else { break }
            a = next.a
            b = next.b
        }

        switch model {
        case .inverseDepth:
            // Disparity-like output (Depth Anything): larger value = closer.
            if !(a > 0) { return nil }
        case .depth:
            // Either sign is accepted; a constant prediction is not a fit.
            if a == 0 { return nil }
        }

        var fit = ScaleFit(model: model, a: a, b: b, relativeRMSE: 0.0, inlierCount: 0)
        var sumSq = 0.0
        var inliers = 0
        for i in 0..<n {
            guard let zPred = fit.metricDepth(relative: rs[i]) else { continue }
            let e = (zPred - zs[i]) / zs[i]
            if abs(e) < MonocularScaleAligner.inlierRelativeError {
                sumSq += e * e
                inliers += 1
            }
        }
        if inliers < max(minAnchors, 2) { return nil }
        fit.relativeRMSE = (sumSq / Double(inliers)).squareRoot()
        fit.inlierCount = inliers
        return fit
    }

    /// Weighted least squares `t ≈ a*r + b`; nil when degenerate (all `r` equal, no weight).
    static func weightedLineFit(rs: [Double], ts: [Double], ws: [Double]) -> (a: Double, b: Double)? {
        var sw = 0.0
        var sr = 0.0
        var st = 0.0
        var srr = 0.0
        var srt = 0.0
        for i in 0..<rs.count {
            let w = ws[i]
            sw += w
            sr += w * rs[i]
            st += w * ts[i]
            srr += w * rs[i] * rs[i]
            srt += w * rs[i] * ts[i]
        }
        if !(sw > 0) { return nil }
        let den = sw * srr - sr * sr
        if !(den > 1e-12 * max(sw * srr, 1e-300)) { return nil }
        let a = (sw * srt - sr * st) / den
        let b = (st - a * sr) / sw
        guard a.isFinite, b.isFinite else { return nil }
        return (a: a, b: b)
    }

    /// Median (mean of the two middle values for even counts); 0 for an empty array.
    static func median(_ xs: [Double]) -> Double {
        let s = xs.sorted()
        let n = s.count
        if n == 0 { return 0.0 }
        if n % 2 == 1 { return s[n / 2] }
        return 0.5 * (s[n / 2 - 1] + s[n / 2])
    }
}
