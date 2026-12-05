import XCTest
@testable import DemotapeCore

// Same vectors / expected values as tools/reference/test_depth_ref.py
// (the generator below mirrors `LCG`, `true_depth` and `synthetic_scene`).

/// Knuth MMIX 64-bit LCG; `next()` is uniform in [0, 1).
private struct TestLCG {
    var state: UInt64

    init(seed: UInt64) {
        self.state = seed
    }

    mutating func next() -> Double {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return Double(state >> 11) / 9007199254740992.0   // 2^53
    }
}

private let sceneWidth = 24
private let sceneHeight = 16

/// Synthetic scene: z in [2, 20.7] m on a 24x16 map.
private func trueDepth(_ x: Int, _ y: Int) -> Double {
    return 2.0 + 0.6 * Double(x) + 0.3 * Double(y)
}

/// inverseDepth: r = scale / z + 0.1 (+ noise);  depth: r = 0.5 * z + 1 (+ noise).
/// One anchor per pixel centre on a 3-px lattice (8 x 5 = 40 anchors).
private func syntheticScene(model: RelativeDepthModel, seed: UInt64 = 42, scale: Double = 2.0,
                            noise: Double = 0.002, outlierFraction: Double = 0.2)
    -> (map: RelativeDepthMap, anchors: [DepthAnchor]) {
    var rng = TestLCG(seed: seed)
    var values: [Float] = []
    for y in 0..<sceneHeight {
        for x in 0..<sceneWidth {
            let z = trueDepth(x, y)
            var r: Double
            switch model {
            case .inverseDepth:
                r = scale / z + 0.1
            case .depth:
                r = 0.5 * z + 1.0
            }
            r += (rng.next() * 2.0 - 1.0) * noise
            values.append(Float(r))
        }
    }
    let map = RelativeDepthMap(width: sceneWidth, height: sceneHeight, values: values)
    var anchors: [DepthAnchor] = []
    for y in stride(from: 1, to: sceneHeight, by: 3) {
        for x in stride(from: 1, to: sceneWidth, by: 3) {
            var z = trueDepth(x, y)
            let isOutlier = rng.next() < outlierFraction
            let f = rng.next()
            if isOutlier {
                z = f >= 0.5 ? z * (2.0 + 2.0 * f) : z * (0.2 + 0.4 * f)
            }
            let p = NormalizedPoint(u: (Double(x) + 0.5) / Double(sceneWidth),
                                    v: (Double(y) + 0.5) / Double(sceneHeight))
            anchors.append(DepthAnchor(point: p, metricDepth: z, weight: 1.0, kind: .lidar))
        }
    }
    return (map: map, anchors: anchors)
}

final class MonocularDepthTests: XCTestCase {

    private func pt(_ u: Double, _ v: Double) -> NormalizedPoint {
        return NormalizedPoint(u: u, v: v)
    }

    private func sample(_ map: RelativeDepthMap, _ u: Double, _ v: Double) -> Double? {
        guard let s = map.sample(NormalizedPoint(u: u, v: v)) else { return nil }
        return Double(s)
    }

    private func worstRelativeError(_ aligner: MonocularScaleAligner, _ map: RelativeDepthMap) -> Double {
        var worst = 0.0
        for y in 0..<map.height {
            for x in 0..<map.width {
                let p = NormalizedPoint(u: (Double(x) + 0.5) / Double(map.width),
                                        v: (Double(y) + 0.5) / Double(map.height))
                guard let z = aligner.metricDepth(map: map, at: p) else {
                    XCTFail("no metric depth at \(x),\(y)")
                    return Double.infinity
                }
                worst = max(worst, abs(z - trueDepth(x, y)) / trueDepth(x, y))
            }
        }
        return worst
    }

    // MARK: sampling

    func testSampleBilinear() throws {
        let m = RelativeDepthMap(width: 2, height: 2, values: [0.0, 1.0, 2.0, 3.0])
        XCTAssertEqual(try XCTUnwrap(sample(m, 0.5, 0.5)), 1.5, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(sample(m, 0.25, 0.25)), 0.0, accuracy: 1e-6)   // pixel centre (0,0)
        XCTAssertEqual(try XCTUnwrap(sample(m, 0.75, 0.25)), 1.0, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(sample(m, 0.25, 0.75)), 2.0, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(sample(m, 0.5, 0.25)), 0.5, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(sample(m, 0.0, 0.0)), 0.0, accuracy: 1e-6)     // clamped to edge
        XCTAssertEqual(try XCTUnwrap(sample(m, 1.0, 1.0)), 3.0, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(sample(m, 0.4, 0.9)), 2.3, accuracy: 1e-6)
        XCTAssertNil(m.sample(pt(-0.01, 0.5)))
        XCTAssertNil(m.sample(pt(0.5, 1.01)))
        XCTAssertNil(m.sample(pt(Double.nan, 0.5)))
    }

    func testSampleNonFiniteAndMalformed() throws {
        let m = RelativeDepthMap(width: 2, height: 2, values: [0.0, Float.nan, 2.0, 3.0])
        XCTAssertNil(m.sample(pt(0.5, 0.5)))
        XCTAssertNil(m.sample(pt(0.25, 0.25)))          // NaN corner even with zero weight
        XCTAssertNil(RelativeDepthMap(width: 2, height: 2, values: [0.0, 1.0, 2.0]).sample(pt(0.5, 0.5)))
        XCTAssertNil(RelativeDepthMap(width: 0, height: 0, values: []).sample(pt(0.5, 0.5)))
        let one = RelativeDepthMap(width: 1, height: 1, values: [7.0])
        XCTAssertEqual(try XCTUnwrap(sample(one, 0.3, 0.9)), 7.0, accuracy: 1e-6)
    }

    // MARK: scale fit

    func testLCGVectors() {
        var rng = TestLCG(seed: 42)
        XCTAssertEqual(rng.next(), 0.5682303266439076, accuracy: 1e-15)
        XCTAssertEqual(rng.next(), 0.2254634289477513, accuracy: 1e-15)
        XCTAssertEqual(rng.next(), 0.41283831882951183, accuracy: 1e-15)
        XCTAssertEqual(rng.state, 7615522811268512075)
    }

    func testScaleFitMetricDepth() throws {
        let inv = ScaleFit(model: .inverseDepth, a: 0.5, b: -0.05, relativeRMSE: 0.0, inlierCount: 10)
        XCTAssertEqual(try XCTUnwrap(inv.metricDepth(relative: 0.3)), 10.0, accuracy: 1e-9)
        XCTAssertNil(inv.metricDepth(relative: 0.1))          // 1/z == 0
        XCTAssertNil(inv.metricDepth(relative: 0.05))         // negative
        XCTAssertNil(inv.metricDepth(relative: Double.nan))
        let dep = ScaleFit(model: .depth, a: 2.0, b: -2.0, relativeRMSE: 0.0, inlierCount: 10)
        XCTAssertEqual(try XCTUnwrap(dep.metricDepth(relative: 6.0)), 10.0, accuracy: 1e-9)
        XCTAssertNil(dep.metricDepth(relative: 1.0))
        XCTAssertNil(dep.metricDepth(relative: 0.5))
    }

    func testAlignerDisparityWithNoiseAndOutliers() throws {
        let scene = syntheticScene(model: .inverseDepth)
        XCTAssertEqual(scene.anchors.count, 40)
        var outliers = 0
        for (i, an) in scene.anchors.enumerated() {
            if abs(an.metricDepth - trueDepth(1 + 3 * (i % 8), 1 + 3 * (i / 8))) > 1e-9 {
                outliers += 1
            }
        }
        XCTAssertEqual(outliers, 4)

        let al = MonocularScaleAligner()
        let fit = try XCTUnwrap(al.update(map: scene.map, anchors: scene.anchors))
        XCTAssertEqual(fit.model, .inverseDepth)
        XCTAssertEqual(fit.a, 0.5008820975262621, accuracy: 1e-6)
        XCTAssertEqual(fit.b, -0.050407639901359345, accuracy: 1e-6)
        XCTAssertEqual(fit.relativeRMSE, 0.00614272017196242, accuracy: 1e-6)
        XCTAssertEqual(fit.inlierCount, 36)
        XCTAssertEqual(al.current, fit)
        XCTAssertLessThan(worstRelativeError(al, scene.map), 0.05)
        let center = try XCTUnwrap(al.metricDepth(map: scene.map, at: pt(0.5, 0.5)))
        XCTAssertEqual(center, 11.161926578500676, accuracy: 1e-4)
    }

    func testAlignerDepthLikeMapPicksDepthModel() throws {
        let scene = syntheticScene(model: .depth)
        let al = MonocularScaleAligner()
        let fit = try XCTUnwrap(al.update(map: scene.map, anchors: scene.anchors))
        XCTAssertEqual(fit.model, .depth)
        XCTAssertEqual(fit.a, 1.9995717516829945, accuracy: 1e-6)
        XCTAssertEqual(fit.b, -1.9981218655432536, accuracy: 1e-6)
        XCTAssertEqual(fit.inlierCount, 36)
        XCTAssertLessThan(worstRelativeError(al, scene.map), 0.05)
    }

    /// §4.9: `fit` is the raw fit of `update` without EMA / state.
    func testAlignerFitDoesNotMutate() throws {
        let scene = syntheticScene(model: .inverseDepth)
        let al = MonocularScaleAligner()
        let fit = try XCTUnwrap(al.fit(map: scene.map, anchors: scene.anchors))
        XCTAssertNil(al.current)
        XCTAssertEqual(fit.model, .inverseDepth)
        XCTAssertEqual(fit.a, 0.5008820975262621, accuracy: 1e-6)
        XCTAssertEqual(fit.b, -0.050407639901359345, accuracy: 1e-6)
        XCTAssertEqual(fit.inlierCount, 36)
        XCTAssertNil(al.fit(map: scene.map, anchors: Array(scene.anchors.prefix(7))))

        // fit == the raw fit `update` returns
        let updated = try XCTUnwrap(al.update(map: scene.map, anchors: scene.anchors))
        XCTAssertEqual(updated, fit)
        XCTAssertEqual(al.current, fit)
        // a different fit afterwards leaves `current` alone (no EMA, no replacement)
        let otherScene = syntheticScene(model: .inverseDepth, seed: 7, scale: 4.0)
        let other = try XCTUnwrap(al.fit(map: otherScene.map, anchors: otherScene.anchors))
        XCTAssertEqual(other.a, 0.25, accuracy: 0.01)
        XCTAssertEqual(al.current, fit)
    }

    func testAlignerTooFewAnchors() {
        let scene = syntheticScene(model: .inverseDepth, noise: 0.0, outlierFraction: 0.0)
        let al = MonocularScaleAligner()
        XCTAssertNil(al.update(map: scene.map, anchors: Array(scene.anchors.prefix(7))))
        XCTAssertNil(al.current)
        XCTAssertNil(al.metricDepth(map: scene.map, at: pt(0.5, 0.5)))
        XCTAssertNotNil(al.update(map: scene.map, anchors: Array(scene.anchors.prefix(8))))
        // unusable anchors do not count
        al.reset()
        XCTAssertNil(al.current)
        var bad: [DepthAnchor] = Array(scene.anchors.prefix(7))
        bad.append(DepthAnchor(point: pt(0.5, 0.5), metricDepth: 0.05, weight: 1.0, kind: .lidar))       // < 0.2
        bad.append(DepthAnchor(point: pt(0.5, 0.5), metricDepth: 500.0, weight: 1.0, kind: .lidar))      // > 200
        bad.append(DepthAnchor(point: pt(0.5, 0.5), metricDepth: Double.nan, weight: 1.0, kind: .lidar))
        bad.append(DepthAnchor(point: pt(1.5, 0.5), metricDepth: 5.0, weight: 1.0, kind: .lidar))        // outside image
        bad.append(DepthAnchor(point: pt(0.5, 0.5), metricDepth: 5.0, weight: 0.0, kind: .lidar))        // zero weight
        XCTAssertNil(al.update(map: scene.map, anchors: bad))
        XCTAssertNil(al.current)
    }

    func testAlignerDegenerateConstantMap() {
        let map = RelativeDepthMap(width: 4, height: 4, values: [Float](repeating: 1.0, count: 16))
        var anchors: [DepthAnchor] = []
        for i in 0..<16 {
            let p = NormalizedPoint(u: (Double(i % 4) + 0.5) / 4.0, v: (Double(i / 4) + 0.5) / 4.0)
            anchors.append(DepthAnchor(point: p, metricDepth: 2.0 + Double(i), weight: 1.0, kind: .lidar))
        }
        let al = MonocularScaleAligner()
        XCTAssertNil(al.update(map: map, anchors: anchors))
        XCTAssertNil(al.current)
    }

    func testAlignerRejectsBadFitButReturnsIt() throws {
        let scene = syntheticScene(model: .inverseDepth, noise: 0.0, outlierFraction: 0.0)
        let al = MonocularScaleAligner()
        al.maxAcceptableRelativeRMSE = 1e-12
        let fit = try XCTUnwrap(al.update(map: scene.map, anchors: scene.anchors))
        XCTAssertGreaterThan(fit.relativeRMSE, 1e-12)
        XCTAssertNil(al.current)
    }

    func testAlignerEMAAndRescaleJump() throws {
        let al = MonocularScaleAligner()

        let s1 = syntheticScene(model: .inverseDepth, scale: 2.0, noise: 0.0, outlierFraction: 0.0)
        let f1 = try XCTUnwrap(al.update(map: s1.map, anchors: s1.anchors))
        XCTAssertEqual(f1.a, 0.5, accuracy: 1e-6)
        XCTAssertEqual(f1.b, -0.05, accuracy: 1e-6)
        XCTAssertEqual(al.current, f1)                                   // first fit taken as is

        // ~9 % scale change -> EMA
        let s2 = syntheticScene(model: .inverseDepth, scale: 2.2, noise: 0.0, outlierFraction: 0.0)
        let f2 = try XCTUnwrap(al.update(map: s2.map, anchors: s2.anchors))
        XCTAssertEqual(f2.a, 1.0 / 2.2, accuracy: 1e-6)
        XCTAssertEqual(f2.b, -0.1 / 2.2, accuracy: 1e-6)
        let c2 = try XCTUnwrap(al.current)
        XCTAssertEqual(c2.model, .inverseDepth)
        XCTAssertEqual(c2.a, 0.5 + 0.3 * (1.0 / 2.2 - 0.5), accuracy: 1e-6)        // 0.4863636
        XCTAssertEqual(c2.b, -0.05 + 0.3 * (-0.1 / 2.2 + 0.05), accuracy: 1e-6)    // -0.0486364
        XCTAssertEqual(c2.inlierCount, 40)

        // 2x re-scale -> jump straight to the new fit
        let s3 = syntheticScene(model: .inverseDepth, scale: 4.0, noise: 0.0, outlierFraction: 0.0)
        let f3 = try XCTUnwrap(al.update(map: s3.map, anchors: s3.anchors))
        XCTAssertEqual(al.current, f3)
        XCTAssertEqual(f3.a, 0.25, accuracy: 1e-6)
        XCTAssertEqual(f3.b, -0.025, accuracy: 1e-6)

        // model change -> replace
        let s4 = syntheticScene(model: .depth, noise: 0.0, outlierFraction: 0.0)
        let f4 = try XCTUnwrap(al.update(map: s4.map, anchors: s4.anchors))
        XCTAssertEqual(f4.model, .depth)
        XCTAssertEqual(al.current, f4)
        XCTAssertEqual(f4.a, 2.0, accuracy: 1e-6)
        XCTAssertEqual(f4.b, -2.0, accuracy: 1e-6)

        al.reset()
        XCTAssertNil(al.current)
    }

    func testAlignerOutputRangeLimit() throws {
        let al = MonocularScaleAligner()
        let scene = syntheticScene(model: .inverseDepth, noise: 0.0, outlierFraction: 0.0)
        al.update(map: scene.map, anchors: scene.anchors)
        // r = 0.1001 -> 1/z = 0.00005 -> z = 20 km: outside 0.2...300
        let far = RelativeDepthMap(width: 1, height: 1, values: [0.1001])
        XCTAssertNil(al.metricDepth(map: far, at: pt(0.5, 0.5)))
        // r = 20 -> z = 0.1005 m: too close
        let near = RelativeDepthMap(width: 1, height: 1, values: [20.0])
        XCTAssertNil(al.metricDepth(map: near, at: pt(0.5, 0.5)))
        let ok = RelativeDepthMap(width: 1, height: 1, values: [0.3])
        XCTAssertEqual(try XCTUnwrap(al.metricDepth(map: ok, at: pt(0.5, 0.5))), 10.0, accuracy: 1e-4)
    }
}
