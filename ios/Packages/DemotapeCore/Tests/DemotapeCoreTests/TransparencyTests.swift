import Foundation
import XCTest
@testable import DemotapeCore

// ARCHITECTURE.md §4.9. Same vectors / expected values as
// tools/reference/test_transparency_ref.py (the generator below mirrors
// `LCG`, `true_depth`, `synthetic_scene` and `glass_scene`).

/// Knuth MMIX 64-bit LCG; `next()` is uniform in [0, 1).
private struct GlassLCG {
    var state: UInt64

    init(seed: UInt64) {
        self.state = seed
    }

    mutating func next() -> Double {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return Double(state >> 11) / 9007199254740992.0   // 2^53
    }
}

private let glassWidth = 24
private let glassHeight = 16

/// Synthetic scene: z in [2, 20.7] m on a 24x16 map.
private func glassTrueDepth(_ x: Int, _ y: Int) -> Double {
    return 2.0 + 0.6 * Double(x) + 0.3 * Double(y)
}

/// Disparity map `r = 2 / z + 0.1 (+ noise 0.002, seed 42)`. On the 3-px lattice
/// (40 pixels), in row-major order, each pixel gets a feature point at the true depth
/// followed by a glass-sensitive anchor: for x < 13 a LiDAR hit at the true depth, for
/// x >= 13 (a window; true depth >= 10.1 m) a hit on the glass at 1.0 m (LiDAR on odd
/// rows, ARKit raycast on even rows).
private func glassScene() -> (map: RelativeDepthMap, anchors: [DepthAnchor]) {
    var rng = GlassLCG(seed: 42)
    var values: [Float] = []
    for y in 0..<glassHeight {
        for x in 0..<glassWidth {
            let z = glassTrueDepth(x, y)
            var r = 2.0 / z + 0.1
            r += (rng.next() * 2.0 - 1.0) * 0.002
            values.append(Float(r))
        }
    }
    let map = RelativeDepthMap(width: glassWidth, height: glassHeight, values: values)
    var anchors: [DepthAnchor] = []
    for y in stride(from: 1, to: glassHeight, by: 3) {
        for x in stride(from: 1, to: glassWidth, by: 3) {
            let p = NormalizedPoint(u: (Double(x) + 0.5) / Double(glassWidth),
                                    v: (Double(y) + 0.5) / Double(glassHeight))
            let z = glassTrueDepth(x, y)
            anchors.append(DepthAnchor(point: p, metricDepth: z, weight: 1.0, kind: .featurePoint))
            if x >= 13 {
                let kind: DepthSourceKind = (y % 2 == 1) ? .lidar : .arRaycast
                anchors.append(DepthAnchor(point: p, metricDepth: 1.0, weight: 1.0, kind: kind))
            } else {
                anchors.append(DepthAnchor(point: p, metricDepth: z, weight: 1.0, kind: .lidar))
            }
        }
    }
    return (map: map, anchors: anchors)
}

final class TransparencyTests: XCTestCase {

    private func meas(_ kind: DepthSourceKind, _ range: Double) -> DepthMeasurement {
        let s = DepthNoiseModel.sigma(kind: kind, range: range, geoHorizontalAccuracy: nil, fitRelativeError: nil)
        return DepthMeasurement(kind: kind, range: range, sigma: s)
    }

    private func verdict(_ isTransparent: Bool, _ near: Double?, _ far: Double?,
                         _ evidence: [DepthSourceKind]) -> TransparencyVerdict {
        return TransparencyVerdict(isTransparent: isTransparent, nearRange: near, farEstimate: far,
                                   evidence: evidence)
    }

    private func anchor(_ u: Double, _ v: Double, _ z: Double, _ kind: DepthSourceKind) -> DepthAnchor {
        return DepthAnchor(point: NormalizedPoint(u: u, v: v), metricDepth: z, weight: 1.0, kind: kind)
    }

    private func count(_ anchors: [DepthAnchor], _ kind: DepthSourceKind) -> Int {
        var n = 0
        for a in anchors where a.kind == kind {
            n += 1
        }
        return n
    }

    // MARK: rule

    func testConfigDefaultsAndKindSets() {
        let c = TransparencyConfig()
        XCTAssertEqual(c.ratio, 1.6)
        XCTAssertEqual(c.minGap, 1.0)
        XCTAssertEqual(c.holdSeconds, 1.5)
        XCTAssertEqual(c.centerRadius, 0.12)
        XCTAssertEqual(c.minCenterFeaturePoints, 3)
        let glass: Set<DepthSourceKind> = [.lidar, .arRaycast]
        let independent: Set<DepthSourceKind> = [.featurePoint, .streetscape]
        XCTAssertEqual(TransparencyRule.glassSensitiveKinds, glass)
        XCTAssertEqual(TransparencyRule.independentKinds, independent)
    }

    func testFeaturePointNoiseModel() {
        XCTAssertEqual(DepthSourceKind.allCases,
                       [.lidar, .arRaycast, .streetscape, .monocular, .featurePoint])
        XCTAssertEqual(DepthSourceKind.featurePoint.rawValue, "featurePoint")
        XCTAssertEqual(DepthNoiseModel.validRange(kind: .featurePoint), 0.2...80.0)
        XCTAssertEqual(meas(.featurePoint, 10.0).sigma, 0.55, accuracy: 1e-12)
        XCTAssertEqual(meas(.featurePoint, 12.0).sigma, 0.698, accuracy: 1e-12)
        XCTAssertEqual(meas(.featurePoint, -5.0).sigma, 0.05, accuracy: 1e-12)
        XCTAssertEqual(meas(.featurePoint, Double.nan).sigma, Double.infinity)
    }

    func testIsTransparentHit() {
        var c = TransparencyConfig()
        func hit(_ near: Double, _ far: Double) -> Bool {
            return TransparencyRule.isTransparentHit(near: near, far: far, config: c)
        }
        XCTAssertTrue(hit(0.8, 12.0))
        XCTAssertFalse(hit(2.0, 2.1))
        XCTAssertFalse(hit(1.0, 1.9))        // ratio ok (1.9 > 1.6), gap 0.9 <= 1.0
        XCTAssertTrue(hit(1.0, 2.5))
        XCTAssertFalse(hit(10.0, 15.0))      // gap ok, ratio 1.5 <= 1.6
        XCTAssertFalse(hit(10.0, 16.0))      // strict: far must EXCEED near * ratio
        XCTAssertTrue(hit(10.0, 16.5))
        XCTAssertFalse(hit(12.0, 0.8))       // far closer than near
        let nan = Double.nan
        let inf = Double.infinity
        let bad: [(Double, Double)] = [(nan, 12.0), (0.8, nan), (0.8, inf), (inf, inf),
                                       (0.0, 12.0), (-1.0, 12.0), (0.8, 0.0)]
        for pair in bad {
            XCTAssertFalse(hit(pair.0, pair.1))
        }
        c.ratio = 20.0
        XCTAssertFalse(TransparencyRule.isTransparentHit(near: 0.8, far: 12.0, config: c))
    }

    func testLowerMedian() {
        XCTAssertNil(TransparencyRule.lowerMedian([]))
        XCTAssertEqual(TransparencyRule.lowerMedian([3.0]), 3.0)
        XCTAssertEqual(TransparencyRule.lowerMedian([14.0, 11.0]), 11.0)
        XCTAssertEqual(TransparencyRule.lowerMedian([12.0, 14.0, 11.0]), 12.0)
        XCTAssertEqual(TransparencyRule.lowerMedian([4.0, 1.0, 3.0, 2.0]), 2.0)
    }

    // MARK: detector

    func testDetectorGlassScenario() {
        var d = TransparencyDetector()
        XCTAssertFalse(d.isTransparent)
        let v = d.update(measurements: [meas(.lidar, 0.8), meas(.arRaycast, 0.9), meas(.monocular, 11.0),
                                        meas(.featurePoint, 12.0), meas(.streetscape, 14.0)], now: 0.0)
        XCTAssertEqual(v, verdict(true, 0.8, 12.0, [.streetscape, .monocular, .featurePoint]))
        XCTAssertTrue(d.isTransparent)
    }

    func testDetectorAgreementIsNotTransparent() {
        var d = TransparencyDetector()
        let v = d.update(measurements: [meas(.lidar, 2.0), meas(.featurePoint, 2.1)], now: 0.0)
        XCTAssertEqual(v, verdict(false, 2.0, 2.1, [.featurePoint]))
        XCTAssertFalse(d.isTransparent)
    }

    func testDetectorHold() {
        var d = TransparencyDetector()
        let glass = [meas(.lidar, 0.8), meas(.featurePoint, 12.0)]
        let wall = [meas(.lidar, 2.0), meas(.featurePoint, 2.1)]
        XCTAssertTrue(d.update(measurements: glass, now: 0.0).isTransparent)
        var v = d.update(measurements: wall, now: 1.0)        // negative evidence, inside the 1.5 s hold
        XCTAssertEqual(v, verdict(true, 2.0, 2.1, [.featurePoint]))
        XCTAssertTrue(d.update(measurements: [], now: 1.4).isTransparent)
        XCTAssertFalse(d.update(measurements: wall, now: 1.6).isTransparent)
        XCTAssertFalse(d.isTransparent)
        // a new positive frame restarts the hold; the hold ends exactly at now + holdSeconds
        XCTAssertTrue(d.update(measurements: glass, now: 10.0).isTransparent)
        XCTAssertTrue(d.update(measurements: wall, now: 11.25).isTransparent)
        XCTAssertFalse(d.update(measurements: wall, now: 11.5).isTransparent)
        // non-finite `now` changes nothing
        XCTAssertTrue(d.update(measurements: glass, now: 20.0).isTransparent)
        v = d.update(measurements: wall, now: Double.nan)
        XCTAssertEqual(v, verdict(true, 2.0, 2.1, [.featurePoint]))
        XCTAssertTrue(d.update(measurements: wall, now: 21.0).isTransparent)   // the hold from t = 20 is still running
        d.reset()
        XCTAssertFalse(d.isTransparent)
        XCTAssertFalse(d.update(measurements: wall, now: 20.5).isTransparent)  // reset cleared the hold
        var fresh = TransparencyDetector()
        v = fresh.update(measurements: glass, now: Double.nan)
        XCTAssertEqual(v, verdict(false, 0.8, 12.0, [.featurePoint]))
        XCTAssertFalse(fresh.update(measurements: wall, now: 0.1).isTransparent)   // the NaN frame did not start a hold
    }

    func testDetectorNeedsNearAndFar() {
        var d = TransparencyDetector()
        XCTAssertEqual(d.update(measurements: [], now: 0.0), verdict(false, nil, nil, []))
        var v = d.update(measurements: [meas(.featurePoint, 12.0), meas(.streetscape, 14.0)], now: 0.1)   // no near
        XCTAssertEqual(v, verdict(false, nil, 12.0, [.streetscape, .featurePoint]))
        v = d.update(measurements: [meas(.lidar, 0.8), meas(.arRaycast, 0.9)], now: 0.2)                  // no far
        XCTAssertEqual(v, verdict(false, 0.8, nil, []))
        // unusable ranges are ignored
        let garbage: [DepthMeasurement] = [
            DepthMeasurement(kind: .lidar, range: Double.nan, sigma: 0.1),
            DepthMeasurement(kind: .arRaycast, range: 0.0, sigma: 0.1),
            DepthMeasurement(kind: .lidar, range: -2.0, sigma: 0.1),
            meas(.featurePoint, 12.0),
            DepthMeasurement(kind: .streetscape, range: Double.infinity, sigma: 1.0),
        ]
        v = d.update(measurements: garbage, now: 0.3)
        XCTAssertEqual(v, verdict(false, nil, 12.0, [.featurePoint]))
        XCTAssertFalse(d.isTransparent)
    }

    func testDetectorUsesMinNearAndLowerMedianFar() {
        var d = TransparencyDetector()
        // near = min(3.0, 0.9); far = lower median of [30, 2, 2.2, 40] = 2.2 -> gap 1.3, ratio 2.4
        var v = d.update(measurements: [meas(.arRaycast, 3.0), meas(.lidar, 0.9), meas(.streetscape, 30.0),
                                        meas(.featurePoint, 2.0), meas(.featurePoint, 2.2),
                                        meas(.monocular, 40.0)], now: 0.0)
        XCTAssertEqual(v, verdict(true, 0.9, 2.2, [.streetscape, .monocular, .featurePoint]))
        // one far outlier among agreeing sources does not make glass
        d.reset()
        v = d.update(measurements: [meas(.lidar, 2.0), meas(.featurePoint, 2.1), meas(.monocular, 2.2),
                                    meas(.streetscape, 40.0)], now: 0.0)
        XCTAssertEqual(v, verdict(false, 2.0, 2.2, [.streetscape, .monocular, .featurePoint]))
    }

    // MARK: center features

    func testCenterFeatureRange() throws {
        let k = TestSupport.intrinsics
        let anchors: [DepthAnchor] = [
            anchor(0.5, 0.5, 12.0, .featurePoint),
            anchor(0.55, 0.5, 10.0, .featurePoint),
            anchor(0.5, 0.6, 14.0, .featurePoint),
            anchor(0.5, 0.65, 3.0, .featurePoint),     // 0.15 from the center: outside 0.12
            anchor(0.5, 0.5, 0.8, .lidar),             // not a feature point
        ]
        var c = TransparencyConfig()
        // ranges: 12.0, 10.0219, 14.0689 -> median 12.0
        let three = try XCTUnwrap(TransparencyRule.centerFeatureRange(anchors: anchors, intrinsics: k, config: c))
        XCTAssertEqual(three, 12.0, accuracy: 1e-12)
        c.minCenterFeaturePoints = 4
        XCTAssertNil(TransparencyRule.centerFeatureRange(anchors: anchors, intrinsics: k, config: c))
        c.centerRadius = 0.2                           // now 4 points: 3.03, 10.02, 12, 14.07
        let four = try XCTUnwrap(TransparencyRule.centerFeatureRange(anchors: anchors, intrinsics: k, config: c))
        XCTAssertEqual(four, 10.021892801018232, accuracy: 1e-9)   // lower median
        c.minCenterFeaturePoints = 5
        XCTAssertNil(TransparencyRule.centerFeatureRange(anchors: anchors, intrinsics: k, config: c))
        XCTAssertNil(TransparencyRule.centerFeatureRange(anchors: [], intrinsics: k, config: TransparencyConfig()))
        // unusable depths do not count
        let bad: [DepthAnchor] = [
            anchor(0.5, 0.5, Double.nan, .featurePoint),
            anchor(0.5, 0.5, -1.0, .featurePoint),
            anchor(0.5, 0.5, 5.0, .featurePoint),
            anchor(0.5, 0.5, 6.0, .featurePoint),
        ]
        XCTAssertNil(TransparencyRule.centerFeatureRange(anchors: bad, intrinsics: k, config: TransparencyConfig()))
        var two = TransparencyConfig()
        two.minCenterFeaturePoints = 2
        let pair = try XCTUnwrap(TransparencyRule.centerFeatureRange(anchors: bad, intrinsics: k, config: two))
        XCTAssertEqual(pair, 5.0, accuracy: 1e-12)
    }

    // MARK: anchor filter

    func testFilterAnchorsDropsOnlyGlassHits() throws {
        let scene = glassScene()
        let anchors = scene.anchors
        XCTAssertEqual(anchors.count, 80)
        let c = TransparencyConfig()
        let al = MonocularScaleAligner()
        let independent = anchors.filter { TransparencyRule.independentKinds.contains($0.kind) }
        XCTAssertEqual(independent.count, 40)
        let fit = try XCTUnwrap(al.fit(map: scene.map, anchors: independent))
        XCTAssertEqual(fit.model, .inverseDepth)
        XCTAssertEqual(fit.a, 0.501157940065284, accuracy: 1e-6)
        XCTAssertEqual(fit.b, -0.050534196276483576, accuracy: 1e-6)
        XCTAssertEqual(fit.inlierCount, 40)
        XCTAssertNil(al.current)

        let result = TransparencyRule.filterAnchors(anchors, map: scene.map, independentFit: fit, config: c)
        XCTAssertEqual(result.rejected, 20)
        XCTAssertEqual(result.kept.count, 60)
        // exactly the glass hits are gone; order preserved
        let expected = anchors.filter { a in
            return !(TransparencyRule.glassSensitiveKinds.contains(a.kind) && a.metricDepth == 1.0)
        }
        XCTAssertEqual(result.kept, expected)
        XCTAssertEqual(count(result.kept, .featurePoint), 40)
        XCTAssertEqual(count(result.kept, .lidar), 20)
        XCTAssertEqual(count(result.kept, .arRaycast), 0)

        // no independent fit -> nothing is filtered
        let unfiltered = TransparencyRule.filterAnchors(anchors, map: scene.map, independentFit: nil, config: c)
        XCTAssertEqual(unfiltered.kept, anchors)
        XCTAssertEqual(unfiltered.rejected, 0)

        // non-glass-sensitive kinds are never dropped, nor anchors without a map sample / usable depth
        let extra: [DepthAnchor] = [
            anchor(0.9, 0.5, 1.0, .featurePoint),
            anchor(0.9, 0.5, 1.0, .streetscape),
            anchor(0.9, 0.5, 1.0, .monocular),
            anchor(1.5, 0.5, 1.0, .lidar),             // outside the map
            anchor(0.9, 0.5, Double.nan, .lidar),
            anchor(0.9, 0.5, 1.0, .lidar),             // the only glass hit
        ]
        let extraResult = TransparencyRule.filterAnchors(extra, map: scene.map, independentFit: fit, config: c)
        XCTAssertEqual(extraResult.rejected, 1)
        XCTAssertEqual(extraResult.kept.count, 5)
        XCTAssertEqual(Array(extraResult.kept.prefix(4)), Array(extra.prefix(4)))
        XCTAssertTrue(extraResult.kept[4].metricDepth.isNaN)

        // the glass anchors skew the scale fit; the filtered set does not
        let p = NormalizedPoint(u: 0.9, v: 0.5)
        let skewed = MonocularScaleAligner()
        skewed.update(map: scene.map, anchors: anchors)
        XCTAssertEqual(try XCTUnwrap(skewed.metricDepth(map: scene.map, at: p)), 14.938895673922495, accuracy: 1e-3)
        let clean = MonocularScaleAligner()
        clean.update(map: scene.map, anchors: result.kept)
        XCTAssertEqual(try XCTUnwrap(clean.metricDepth(map: scene.map, at: p)), 16.935670801894776, accuracy: 1e-3)
    }
}
