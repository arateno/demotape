import XCTest
@testable import DemotapeCore

// Same vectors / expected values as tools/reference/test_depth_ref.py.
final class DepthFusionTests: XCTestCase {

    private func meas(_ kind: DepthSourceKind, _ range: Double,
                      geo: Double? = nil, fit: Double? = nil) -> DepthMeasurement {
        let s = DepthNoiseModel.sigma(kind: kind, range: range, geoHorizontalAccuracy: geo, fitRelativeError: fit)
        return DepthMeasurement(kind: kind, range: range, sigma: s)
    }

    private func sigma(_ kind: DepthSourceKind, _ range: Double,
                       geo: Double? = nil, fit: Double? = nil) -> Double {
        return DepthNoiseModel.sigma(kind: kind, range: range, geoHorizontalAccuracy: geo, fitRelativeError: fit)
    }

    // MARK: noise model

    func testValidRanges() {
        XCTAssertEqual(DepthNoiseModel.validRange(kind: .lidar), 0.2...5.0)
        XCTAssertEqual(DepthNoiseModel.validRange(kind: .arRaycast), 0.2...15.0)
        XCTAssertEqual(DepthNoiseModel.validRange(kind: .streetscape), 1.0...200.0)
        XCTAssertEqual(DepthNoiseModel.validRange(kind: .monocular), 0.3...150.0)
        XCTAssertEqual(DepthNoiseModel.validRange(kind: .featurePoint), 0.2...80.0)
    }

    func testSigmaValues() {
        XCTAssertEqual(sigma(.lidar, 2.0), 0.04, accuracy: 1e-12)
        XCTAssertEqual(sigma(.arRaycast, 3.0), 0.17, accuracy: 1e-12)
        XCTAssertEqual(sigma(.streetscape, 40.0), 2.808914381037628, accuracy: 1e-12)
        XCTAssertEqual(sigma(.streetscape, 40.0, geo: 2.0), 1.624807680927192, accuracy: 1e-12)
        XCTAssertEqual(sigma(.monocular, 2.6), 0.78, accuracy: 1e-12)
        XCTAssertEqual(sigma(.monocular, 10.0, fit: 0.1), 1.5, accuracy: 1e-12)
        XCTAssertEqual(sigma(.monocular, 0.3, fit: 0.1), 0.115, accuracy: 1e-12)   // floor 0.1
        XCTAssertEqual(sigma(.featurePoint, 10.0), 0.55, accuracy: 1e-12)          // 0.05 + 0.3 + 0.2
        XCTAssertEqual(sigma(.lidar, Double.nan), Double.infinity)
        // bad optional inputs fall back to the defaults
        XCTAssertEqual(sigma(.streetscape, 40.0, geo: Double.nan), sigma(.streetscape, 40.0))
        XCTAssertEqual(sigma(.monocular, 2.6, fit: -1.0), sigma(.monocular, 2.6))
    }

    func testSigmaMonotonicInRange() {
        let ranges: [Double] = [0.5, 1.0, 2.0, 5.0, 20.0, 100.0]
        for kind in DepthSourceKind.allCases {
            var prev = 0.0
            for r in ranges {
                let s = sigma(kind, r)
                XCTAssertGreaterThan(s, 0.0)
                XCTAssertGreaterThanOrEqual(s, prev)
                prev = s
            }
        }
    }

    func testRawValues() {
        XCTAssertEqual(DepthSourceKind.allCases.map { $0.rawValue },
                       ["lidar", "arRaycast", "streetscape", "monocular", "featurePoint"])
    }

    // MARK: fusion

    func testFuseEmptyAndInvalid() {
        XCTAssertNil(DepthFusion.fuse([]))
        let garbage: [DepthMeasurement] = [
            DepthMeasurement(kind: .lidar, range: Double.nan, sigma: 0.1),
            DepthMeasurement(kind: .lidar, range: 7.0, sigma: 0.1),              // > 5 m
            DepthMeasurement(kind: .arRaycast, range: 0.1, sigma: 0.1),          // < 0.2 m
            DepthMeasurement(kind: .monocular, range: 5.0, sigma: 0.0),          // sigma 0
            DepthMeasurement(kind: .monocular, range: 5.0, sigma: -1.0),
            DepthMeasurement(kind: .streetscape, range: 30.0, sigma: Double.infinity),
            DepthMeasurement(kind: .streetscape, range: 30.0, sigma: Double.nan),
        ]
        XCTAssertNil(DepthFusion.fuse(garbage))
    }

    func testFuseSinglePassthrough() throws {
        let f = try XCTUnwrap(DepthFusion.fuse([meas(.streetscape, 40.0)]))
        XCTAssertEqual(f.range, 40.0, accuracy: 1e-12)
        XCTAssertEqual(f.sigma, 2.808914381037628, accuracy: 1e-12)
        XCTAssertEqual(f.primary, .streetscape)
        XCTAssertEqual(f.contributors, [.streetscape])
    }

    func testFuseLidarDominatesMonocular() throws {
        let f = try XCTUnwrap(DepthFusion.fuse([meas(.lidar, 2.0), meas(.monocular, 2.6)]))
        XCTAssertEqual(f.range, 2.0015737704918033, accuracy: 1e-9)
        XCTAssertEqual(f.sigma, 0.039947506539063544, accuracy: 1e-9)
        XCTAssertLessThan(abs(f.range - 2.0), 0.01)
        XCTAssertEqual(f.primary, .lidar)
        XCTAssertEqual(f.contributors, [.lidar, .monocular])
        // order of the input must not matter
        let g = try XCTUnwrap(DepthFusion.fuse([meas(.monocular, 2.6), meas(.lidar, 2.0)]))
        XCTAssertEqual(g.range, f.range, accuracy: 1e-12)
        XCTAssertEqual(g.contributors, f.contributors)
    }

    func testFuseConflictStreetscapeVsNearRaycast() throws {
        // NOTE (ARCHITECTURE.md §4.9): this "near precise hit wins" behaviour is intentional and
        // stays. Glass in front of the camera is handled BEFORE fusion: `TransparencyDetector`
        // compares the glass-sensitive kinds against independent evidence and, when transparent,
        // the app removes `TransparencyRule.glassSensitiveKinds` from the fusion input.
        // Streetscape says 40 m (sigma 2.81), an ARKit plane raycast says 3 m (sigma 0.17).
        // They disagree by far more than 3 combined sigma, so exactly one survives.
        // The weighted median is the heavier (more precise) measurement = the 3 m
        // raycast, so the streetscape value is the one that is rejected.
        let f = try XCTUnwrap(DepthFusion.fuse([meas(.streetscape, 40.0), meas(.arRaycast, 3.0)]))
        XCTAssertEqual(f.range, 3.0, accuracy: 1e-12)
        XCTAssertEqual(f.sigma, 0.17, accuracy: 1e-12)
        XCTAssertEqual(f.primary, .arRaycast)
        XCTAssertEqual(f.contributors, [.arRaycast])
        // ...even when monocular agrees with streetscape (inverse-variance weights).
        let g = try XCTUnwrap(DepthFusion.fuse([meas(.streetscape, 40.0), meas(.monocular, 43.0),
                                                meas(.arRaycast, 3.0)]))
        XCTAssertEqual(g.contributors, [.arRaycast])
        // Without the near raycast, streetscape + monocular fuse normally.
        let h = try XCTUnwrap(DepthFusion.fuse([meas(.streetscape, 40.0), meas(.monocular, 43.0)]))
        XCTAssertEqual(h.range, 40.13580034423408, accuracy: 1e-9)
        XCTAssertEqual(h.sigma, 2.744602902910432, accuracy: 1e-9)
        XCTAssertEqual(h.contributors, [.streetscape, .monocular])
    }

    func testFuseMixedWithOutlierAndGarbage() throws {
        let ms: [DepthMeasurement] = [
            DepthMeasurement(kind: .arRaycast, range: 4.0, sigma: 0.2),
            DepthMeasurement(kind: .lidar, range: 4.1, sigma: 0.06),
            DepthMeasurement(kind: .monocular, range: 4.4, sigma: 1.3),
            DepthMeasurement(kind: .lidar, range: 6.0, sigma: 0.1),              // out of LiDAR range
            DepthMeasurement(kind: .streetscape, range: Double.nan, sigma: 1.0),
            DepthMeasurement(kind: .monocular, range: 5.0, sigma: 0.0),
        ]
        let f = try XCTUnwrap(DepthFusion.fuse(ms))
        XCTAssertEqual(f.range, 4.092344367990464, accuracy: 1e-9)
        XCTAssertEqual(f.sigma, 0.057413503141328266, accuracy: 1e-9)
        XCTAssertEqual(f.primary, .lidar)
        XCTAssertEqual(f.contributors, [.lidar, .arRaycast, .monocular])
    }

    func testFuseRejects3SigmaOutlier() throws {
        let ms: [DepthMeasurement] = [
            DepthMeasurement(kind: .arRaycast, range: 10.0, sigma: 0.3),
            DepthMeasurement(kind: .monocular, range: 10.4, sigma: 0.5),
            // |14-10| = 4 > 3*sqrt(0.36+0.09) = 2.01
            DepthMeasurement(kind: .streetscape, range: 14.0, sigma: 0.6),
        ]
        let f = try XCTUnwrap(DepthFusion.fuse(ms))
        XCTAssertEqual(f.contributors, [.arRaycast, .monocular])
        XCTAssertEqual(f.range, 10.105882352941176, accuracy: 1e-9)
        XCTAssertEqual(f.sigma, 0.2572478777137633, accuracy: 1e-9)
    }
}
