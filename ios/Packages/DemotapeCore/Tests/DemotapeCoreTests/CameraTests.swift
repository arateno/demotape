import Foundation
import XCTest
@testable import DemotapeCore

final class CameraTests: XCTestCase {
    private let omiya = TestSupport.omiya
    private let k = TestSupport.intrinsics

    func testIdentityFacesNorth() {
        // Identity: camera forward = EUS -Z = North, camera up = EUS +Y = Up.
        let p = TestSupport.pose(omiya)
        TestSupport.assertVec(p.forwardENU, Vec3(0, 1, 0), accuracy: 1e-12)
        TestSupport.assertVec(p.upENU, Vec3(0, 0, 1), accuracy: 1e-12)
        XCTAssertEqual(p.headingDegrees, 0.0, accuracy: 1e-9)
        XCTAssertEqual(p.elevationDegrees, 0.0, accuracy: 1e-9)
    }

    func testYawMinus90AboutUpFacesEast() {
        // -90° about EUS +Y maps EUS -Z (north) to +X (east).
        let p = TestSupport.pose(omiya, Quat(axis: Vec3(0, 1, 0), angleRadians: -Double.pi / 2))
        TestSupport.assertVec(p.forwardENU, Vec3(1, 0, 0), accuracy: 1e-12)
        XCTAssertEqual(p.headingDegrees, 90.0, accuracy: 1e-9)
        XCTAssertEqual(p.elevationDegrees, 0.0, accuracy: 1e-9)
    }

    func testPitchUp30() {
        let p = TestSupport.pose(omiya, Quat(axis: Vec3(1, 0, 0), angleRadians: 30.0 * Double.pi / 180.0))
        XCTAssertEqual(p.elevationDegrees, 30.0, accuracy: 1e-9)
        XCTAssertEqual(p.headingDegrees, 0.0, accuracy: 1e-9)
        TestSupport.assertVec(p.upENU, Vec3(0, -0.5, 3.0.squareRoot() / 2.0), accuracy: 1e-12)
    }

    func testLookQuatAndCameraVectors() {
        let cases: [[Double]] = [[0, 0], [90, 0], [225, -20], [10, 30]]
        for c in cases {
            let p = TestSupport.pose(omiya, TestSupport.lookQuat(heading: c[0], elevation: c[1]))
            XCTAssertEqual(p.headingDegrees, c[0], accuracy: 1e-9)
            XCTAssertEqual(p.elevationDegrees, c[1], accuracy: 1e-9)
            XCTAssertEqual(p.upENU.z, cos(c[1] * Double.pi / 180.0), accuracy: 1e-12)   // no roll
        }
        let east = TestSupport.pose(omiya, TestSupport.lookQuat(heading: 90, elevation: 0))
        TestSupport.assertVec(east.cameraVector(fromENU: Vec3(10, 0, 0)), Vec3(0, 0, -10), accuracy: 1e-9)  // ahead
        TestSupport.assertVec(east.cameraVector(fromENU: Vec3(0, -3, 0)), Vec3(3, 0, 0), accuracy: 1e-9)    // south = right
        TestSupport.assertVec(east.cameraVector(fromENU: Vec3(0, 0, 2)), Vec3(0, 2, 0), accuracy: 1e-9)     // up
        let v = Vec3(1.5, -2.5, 0.75)
        TestSupport.assertVec(east.enuVector(fromCamera: east.cameraVector(fromENU: v)), v, accuracy: 1e-12)
    }

    func testProject() throws {
        XCTAssertEqual(k.project(Vec3(0, 0, -5)), NormalizedPoint(u: 0.5, v: 0.5))
        let p = try XCTUnwrap(k.project(Vec3(1, 0.5, -5)))
        XCTAssertEqual(p.u, 0.6510416666666666, accuracy: 1e-12)   // right of center
        XCTAssertEqual(p.v, 0.3993055555555556, accuracy: 1e-12)   // above center (v grows down)
        XCTAssertNil(k.project(Vec3(0, 0, 1)))
        XCTAssertNil(k.project(Vec3(0, 0, 0)))
    }

    func testRayAndRange() throws {
        let n = NormalizedPoint(u: 0.75, v: 0.25)
        let d = k.rayDirection(through: n)
        TestSupport.assertVec(d, Vec3(0.30588143418103975, 0.2294110756357798, -0.9240168324218909), accuracy: 1e-12)
        XCTAssertEqual(d.length, 1.0, accuracy: 1e-12)
        let back = try XCTUnwrap(k.project(d * 12.0))
        XCTAssertEqual(back.u, n.u, accuracy: 1e-12)
        XCTAssertEqual(back.v, n.v, accuracy: 1e-12)
        let ratio = k.rangePerDepth(at: n)
        XCTAssertEqual(ratio, 1.0822313673431183, accuracy: 1e-12)
        XCTAssertEqual(ratio, 1.0 / -d.z, accuracy: 1e-12)          // range = z * k
        XCTAssertEqual(k.rangePerDepth(at: NormalizedPoint.center), 1.0)
        XCTAssertEqual(k.horizontalFOVDegrees, 67.01461297738007, accuracy: 1e-9)
        XCTAssertEqual(k.verticalFOVDegrees, 52.81355189132773, accuracy: 1e-9)
    }

    func testNormalizedPoint() {
        XCTAssertEqual(NormalizedPoint.center, NormalizedPoint(u: 0.5, v: 0.5))
        XCTAssertTrue(NormalizedPoint.center.isInsideImage)
        XCTAssertTrue(NormalizedPoint(u: 0.0, v: 1.0).isInsideImage)
        XCTAssertFalse(NormalizedPoint(u: -0.01, v: 0.5).isInsideImage)
        XCTAssertFalse(NormalizedPoint(u: 0.5, v: 1.01).isInsideImage)
    }

    func testPoseCodableRoundTrip() throws {
        let p = TestSupport.pose(omiya, TestSupport.lookQuat(heading: 225, elevation: -20))
        let data = try JSONEncoder().encode(p)
        let q = try JSONDecoder().decode(GeoCameraPose.self, from: data)
        XCTAssertEqual(q.coordinate.latitude, p.coordinate.latitude, accuracy: 1e-12)
        XCTAssertEqual(q.eastUpSouthFromCamera.w, p.eastUpSouthFromCamera.w, accuracy: 1e-12)
        XCTAssertEqual(q.headingDegrees, 225.0, accuracy: 1e-9)
    }
}
