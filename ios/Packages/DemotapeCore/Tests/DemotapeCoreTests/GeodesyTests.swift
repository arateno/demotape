import Foundation
import XCTest
@testable import DemotapeCore

/// Shared fixtures. Same numeric vectors as tools/reference/test_geo_ref.py.
enum TestSupport {
    static let omiya = GeoCoordinate(latitude: 35.906, longitude: 139.624, altitude: 70.0)
    /// 100 m along the meridian / the parallel from `omiya`.
    static let north100 = GeoCoordinate(latitude: 35.90690123800592, longitude: 139.624, altitude: 70.0)
    static let east100 = GeoCoordinate(latitude: 35.906, longitude: 139.62510776864863, altitude: 70.0)
    static let intrinsics = CameraIntrinsics(fx: 1450.0, fy: 1450.0, cx: 960.0, cy: 720.0,
                                             width: 1920.0, height: 1440.0)

    /// EUS-from-camera quaternion of an un-rolled camera looking along heading/elevation:
    /// yaw about EUS +Y (up) by -heading, then pitch about camera +X by +elevation.
    static func lookQuat(heading: Double, elevation: Double) -> Quat {
        let yaw = Quat(axis: Vec3(0, 1, 0), angleRadians: -heading * Double.pi / 180.0)
        let pitch = Quat(axis: Vec3(1, 0, 0), angleRadians: elevation * Double.pi / 180.0)
        return yaw * pitch
    }

    static func pose(_ coordinate: GeoCoordinate, _ q: Quat = Quat.identity) -> GeoCameraPose {
        return GeoCameraPose(coordinate: coordinate, eastUpSouthFromCamera: q,
                             horizontalAccuracy: 1.0, verticalAccuracy: 1.0, yawAccuracyDegrees: 2.0)
    }

    static func assertVec(_ a: Vec3, _ b: Vec3, accuracy: Double,
                          file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(a.x, b.x, accuracy: accuracy, "x", file: file, line: line)
        XCTAssertEqual(a.y, b.y, accuracy: accuracy, "y", file: file, line: line)
        XCTAssertEqual(a.z, b.z, accuracy: accuracy, "z", file: file, line: line)
    }
}

final class GeodesyTests: XCTestCase {
    private let omiya = TestSupport.omiya

    // MARK: vectors / quaternions

    func testVecBasics() {
        XCTAssertEqual(Vec3(1, 0, 0).cross(Vec3(0, 1, 0)), Vec3(0, 0, 1))
        XCTAssertEqual(Vec3(1, 2, 3).dot(Vec3(4, 5, 6)), 32.0)
        XCTAssertEqual(Vec3(3, 4, 12).length, 13.0)
        XCTAssertEqual(Vec3.zero.normalized, Vec3.zero)
        TestSupport.assertVec(Vec3(0, 3, 4).normalized, Vec3(0, 0.6, 0.8), accuracy: 1e-15)
        XCTAssertEqual(Vec3(1, 2, 3) + Vec3(1, 1, 1), Vec3(2, 3, 4))
        XCTAssertEqual(Vec3(1, 2, 3) - Vec3(1, 1, 1), Vec3(0, 1, 2))
        XCTAssertEqual(Vec3(1, 2, 3) * 2.0, Vec3(2, 4, 6))
        XCTAssertEqual(-Vec3(1, -2, 3), Vec3(-1, 2, -3))
    }

    func testQuatRotationIsRightHanded() {
        let q = Quat(axis: Vec3(0, 1, 0), angleRadians: Double.pi / 2)
        TestSupport.assertVec(q.act(Vec3(0, 0, 1)), Vec3(1, 0, 0), accuracy: 1e-12)   // +Z -> +X
        TestSupport.assertVec(q.act(Vec3(1, 0, 0)), Vec3(0, 0, -1), accuracy: 1e-12)  // +X -> -Z
        let v = Vec3(0.3, -2, 5)
        TestSupport.assertVec(q.conjugate.act(q.act(v)), v, accuracy: 1e-12)
    }

    func testQuatProductComposes() {
        let a = Quat(axis: Vec3(0, 0, 1), angleRadians: Double.pi / 2)   // X -> Y
        let b = Quat(axis: Vec3(1, 0, 0), angleRadians: Double.pi / 2)   // Y -> Z
        let v = Vec3(0, 1, 0)
        // (a*b) acts as "b first, then a"
        TestSupport.assertVec((a * b).act(v), a.act(b.act(v)), accuracy: 1e-12)
        TestSupport.assertVec((a * b).act(v), Vec3(0, 0, 1), accuracy: 1e-12)
        XCTAssertEqual(Quat(x: 0, y: 0, z: 0, w: 0).normalized, Quat.identity)
        XCTAssertEqual(Quat(x: 0, y: 0, z: 0, w: 2).normalized, Quat.identity)
        XCTAssertEqual(Quat(axis: Vec3.zero, angleRadians: 1.0), Quat.identity)
    }

    // MARK: geodesy

    func testECEFKnownValues() {
        TestSupport.assertVec(Geodesy.ecef(omiya),
                              Vec3(-3940216.4036663226, 3350542.084580786, 3719789.6034566257),
                              accuracy: 1e-6)
        TestSupport.assertVec(Geodesy.ecef(GeoCoordinate(latitude: 0, longitude: 0, altitude: 0)),
                              Vec3(6378137.0, 0, 0), accuracy: 1e-9)
        TestSupport.assertVec(Geodesy.ecef(GeoCoordinate(latitude: 90, longitude: 0, altitude: 0)),
                              Vec3(0, 0, 6356752.314245179), accuracy: 1e-6)
        XCTAssertEqual(Geodesy.wgs84A, 6378137.0)
        XCTAssertEqual(Geodesy.wgs84F, 1.0 / 298.257223563)
    }

    func testECEFRoundTrip() {
        let cases: [GeoCoordinate] = [
            omiya,
            GeoCoordinate(latitude: -33.8568, longitude: 151.2153, altitude: 5.0),
            GeoCoordinate(latitude: 64.1466, longitude: -21.9426, altitude: 30.0),
            GeoCoordinate(latitude: 0.0, longitude: 10.0, altitude: 0.0),
            GeoCoordinate(latitude: 89.9999999, longitude: 10.0, altitude: 5.0),
            GeoCoordinate(latitude: 90.0, longitude: 0.0, altitude: 10.0),
            GeoCoordinate(latitude: -90.0, longitude: 0.0, altitude: 10.0),
            GeoCoordinate(latitude: 35.0, longitude: -179.9999, altitude: 8000.0),
            GeoCoordinate(latitude: -12.5, longitude: 45.25, altitude: -400.0),
        ]
        for c in cases {
            let g = Geodesy.geodetic(fromECEF: Geodesy.ecef(c))
            XCTAssertEqual(g.latitude, c.latitude, accuracy: 1e-9)
            XCTAssertEqual(g.longitude, c.longitude, accuracy: 1e-9)
            XCTAssertEqual(g.altitude, c.altitude, accuracy: 1e-6)   // far below the 1 mm requirement
        }
    }

    func testENU100mOffsets() {
        TestSupport.assertVec(Geodesy.enu(of: TestSupport.north100, from: omiya), Vec3(0, 100, 0), accuracy: 0.01)
        TestSupport.assertVec(Geodesy.enu(of: TestSupport.east100, from: omiya), Vec3(100, 0, 0), accuracy: 0.01)
        let up = GeoCoordinate(latitude: 35.906, longitude: 139.624, altitude: 170.0)
        TestSupport.assertVec(Geodesy.enu(of: up, from: omiya), Vec3(0, 0, 100), accuracy: 1e-6)
        XCTAssertEqual(Geodesy.enu(of: omiya, from: omiya), Vec3.zero)
    }

    func testENURoundTrip() {
        let offset = Vec3(30.0, -40.0, 12.0)
        let c = Geodesy.coordinate(atENU: offset, from: omiya)
        XCTAssertEqual(c.latitude, 35.9056395050074, accuracy: 1e-9)
        XCTAssertEqual(c.longitude, 139.6243323284628, accuracy: 1e-9)
        XCTAssertEqual(c.altitude, 82.00019630789757, accuracy: 1e-6)
        TestSupport.assertVec(Geodesy.enu(of: c, from: omiya), offset, accuracy: 1e-6)
    }

    func testHaversineAgreesWithENU() {
        for target in [TestSupport.north100, TestSupport.east100] {
            let h = Geodesy.haversineDistance(omiya, target)
            let e = Geodesy.enu(of: target, from: omiya).length
            XCTAssertLessThan(abs(h - e) / e, 0.005)
        }
        XCTAssertEqual(Geodesy.haversineDistance(omiya, TestSupport.north100), 100.213232378458, accuracy: 1e-6)
        XCTAssertEqual(Geodesy.haversineDistance(omiya, omiya), 0.0)
    }

    func testDirectionAndInverse() {
        TestSupport.assertVec(Geodesy.direction(headingDegrees: 0, elevationDegrees: 0), Vec3(0, 1, 0), accuracy: 1e-12)
        TestSupport.assertVec(Geodesy.direction(headingDegrees: 90, elevationDegrees: 0), Vec3(1, 0, 0), accuracy: 1e-12)
        TestSupport.assertVec(Geodesy.direction(headingDegrees: 180, elevationDegrees: 0), Vec3(0, -1, 0), accuracy: 1e-12)
        TestSupport.assertVec(Geodesy.direction(headingDegrees: 0, elevationDegrees: 90), Vec3(0, 0, 1), accuracy: 1e-12)
        XCTAssertEqual(Geodesy.direction(headingDegrees: 45, elevationDegrees: -30).z, -0.5, accuracy: 1e-12)

        let cases: [[Double]] = [[0, 0], [90, 0], [225, -20], [359.5, 45], [10, 30]]
        for c in cases {
            let d = Geodesy.direction(headingDegrees: c[0], elevationDegrees: c[1]) * 7.0
            let r = Geodesy.headingElevation(of: d)
            XCTAssertEqual(r.heading, c[0], accuracy: 1e-9)
            XCTAssertEqual(r.elevation, c[1], accuracy: 1e-9)
        }
        let up = Geodesy.headingElevation(of: Vec3(0, 0, 5))
        XCTAssertEqual(up.heading, 0.0)
        XCTAssertEqual(up.elevation, 90.0)
        let down = Geodesy.headingElevation(of: Vec3(0, 0, -5))
        XCTAssertEqual(down.heading, 0.0)
        XCTAssertEqual(down.elevation, -90.0)
        XCTAssertEqual(Geodesy.headingElevation(of: Vec3(-1, 0, 0)).heading, 270.0, accuracy: 1e-12)
        let none = Geodesy.headingElevation(of: Vec3.zero)
        XCTAssertEqual(none.heading, 0.0)
        XCTAssertEqual(none.elevation, 0.0)
    }

    func testEUSENUSwap() {
        XCTAssertEqual(Geodesy.eusToENU(Vec3(1, 2, 3)), Vec3(1, -3, 2))
        XCTAssertEqual(Geodesy.enuToEUS(Vec3(1, -3, 2)), Vec3(1, 2, 3))
    }

    func testCoordinateValidity() {
        XCTAssertTrue(omiya.isValid)
        XCTAssertFalse(GeoCoordinate(latitude: 0, longitude: 0, altitude: 0).isValid)
        XCTAssertFalse(GeoCoordinate(latitude: 91, longitude: 10, altitude: 0).isValid)
        XCTAssertFalse(GeoCoordinate(latitude: 10, longitude: 181, altitude: 0).isValid)
        XCTAssertFalse(GeoCoordinate(latitude: Double.nan, longitude: 10, altitude: 0).isValid)
        XCTAssertFalse(GeoCoordinate(latitude: 10, longitude: 10, altitude: Double.infinity).isValid)
    }
}
