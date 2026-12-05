import Foundation
import XCTest
@testable import DemotapeCore

final class HitDetectionTests: XCTestCase {
    private let eye = 1.5
    private let poster = GeoCoordinate(latitude: 35.906, longitude: 139.624, altitude: 71.5)
    private let k = TestSupport.intrinsics
    private let detector = HitDetector()

    private var downDegrees: Double { return atan2(1.5, 5.0) * 180.0 / Double.pi }
    private var downDistance: Double { return (5.0 * 5.0 + 1.5 * 1.5).squareRoot() }

    private func noDepth(_ n: NormalizedPoint) -> Double? {
        return nil
    }

    /// Posted by the legacy app: looking NORTH and DOWN at the ground 5 m ahead.
    private func groundComment() throws -> Comment {
        let doc: [String: Any] = [
            "comment": "足元", "commentId": "ground", "userId": "u",
            "latitude": poster.latitude, "longitude": poster.longitude, "altitude": poster.altitude,
            "heading": 0, "pitch": downDegrees, "projectionDistance": downDistance,
        ]
        return try XCTUnwrap(CommentSchema.decode(doc, createdAt: nil))
    }

    /// A comment at Omiya looking north, level, 50 m: projection point 50 m north of Omiya.
    private func northComment(id: String) throws -> Comment {
        let doc: [String: Any] = [
            "comment": "a", "commentId": id,
            "latitude": TestSupport.omiya.latitude, "longitude": TestSupport.omiya.longitude,
            "altitude": 70, "heading": 0, "pitch": 0, "projectionDistance": 50,
        ]
        return try XCTUnwrap(CommentSchema.decode(doc, createdAt: nil))
    }

    /// Camera at `viewer` (ENU offset from the poster) aimed at `target` (ENU offset from the poster).
    private func viewer(lookingAt target: Vec3, from viewer: Vec3) -> GeoCameraPose {
        let viewerCoordinate = Geodesy.coordinate(atENU: viewer, from: poster)
        let targetCoordinate = Geodesy.coordinate(atENU: target, from: poster)
        let look = Geodesy.headingElevation(of: Geodesy.enu(of: targetCoordinate, from: viewerCoordinate))
        return TestSupport.pose(viewerCoordinate, TestSupport.lookQuat(heading: look.heading, elevation: look.elevation))
    }

    func testConstants() {
        XCTAssertEqual(downDegrees, 16.69924423399362, accuracy: 1e-12)
        XCTAssertEqual(downDistance, 5.220153254455275, accuracy: 1e-12)
        let config = HitConfig()
        XCTAssertEqual(config.halfFOVDegrees, 30)
        XCTAssertEqual(config.maxViewDistance, 120)
        XCTAssertEqual(config.fallbackProjectionDistance, 20)
        XCTAssertEqual(config.occlusionRatio, 1.2)
        XCTAssertEqual(config.occlusionMargin, 1.5)
        XCTAssertEqual(config.rehitInterval, 10)
    }

    func testLookingDownProjectsBelowPoster() throws {
        let c = try groundComment()
        XCTAssertLessThan(c.elevationDegrees, 0)
        let p = c.projectionPoint(fallbackDistance: 20.0)
        XCTAssertLessThan(p.altitude, poster.altitude)            // the Unity sign bug put it ABOVE
        TestSupport.assertVec(Geodesy.enu(of: p, from: poster), Vec3(0, 5, -eye), accuracy: 1e-6)
    }

    func testSecondUserHitsGroundPointNotSky() throws {
        let c = try groundComment()
        // viewer stands 10 m east of the ground point, eye height 1.5 m
        let cam = viewer(lookingAt: Vec3(0, 5, -eye), from: Vec3(10, 5, 0))
        let hit = try XCTUnwrap(detector.evaluate(comments: [c], camera: cam, intrinsics: k,
                                                  centerRange: nil, sceneRange: noDepth).first)
        XCTAssertEqual(hit.commentID, "ground")
        XCTAssertTrue(hit.isHit)
        XCTAssertFalse(hit.occluded)
        XCTAssertEqual(hit.distance, (100.0 + eye * eye).squareRoot(), accuracy: 1e-4)
        XCTAssertLessThan(hit.angleDegrees, 0.01)
        let ip = try XCTUnwrap(hit.imagePoint)
        XCTAssertEqual(ip.u, 0.5, accuracy: 1e-6)
        XCTAssertEqual(ip.v, 0.5, accuracy: 1e-6)

        // same place, looking at the sky above the point (what the buggy version matched)
        let sky = viewer(lookingAt: Vec3(0, 5, 2.0 * eye + 40.0), from: Vec3(10, 5, 0))
        let miss = try XCTUnwrap(detector.evaluate(comments: [c], camera: sky, intrinsics: k,
                                                   centerRange: nil, sceneRange: noDepth).first)
        XCTAssertFalse(miss.isHit)
        XCTAssertGreaterThan(miss.angleDegrees, 30.0)

        // looking the opposite way: behind the camera, no image point
        let back = TestSupport.pose(cam.coordinate, TestSupport.lookQuat(heading: 90.0, elevation: 0.0))
        let behind = try XCTUnwrap(detector.evaluate(comments: [c], camera: back, intrinsics: k,
                                                     centerRange: nil, sceneRange: noDepth).first)
        XCTAssertFalse(behind.isHit)
        XCTAssertNil(behind.imagePoint)
    }

    func testFOVConeAndDistanceLimits() throws {
        let c = try northComment(id: "far")
        func at(_ heading: Double, south: Double) throws -> HitResult {
            let coordinate = Geodesy.coordinate(atENU: Vec3(0, -south, 0), from: TestSupport.omiya)
            let cam = TestSupport.pose(coordinate, TestSupport.lookQuat(heading: heading, elevation: 0.0))
            return try XCTUnwrap(detector.evaluate(comments: [c], camera: cam, intrinsics: nil,
                                                   centerRange: nil, sceneRange: noDepth).first)
        }
        let straight = try at(0.0, south: 0.0)
        XCTAssertTrue(straight.isHit)
        XCTAssertNil(straight.imagePoint)
        XCTAssertEqual(straight.distance, 50.0, accuracy: 1e-6)
        let inside = try at(29.0, south: 0.0)
        XCTAssertTrue(inside.isHit)
        XCTAssertEqual(inside.angleDegrees, 29.0, accuracy: 1e-6)
        XCTAssertFalse(try at(31.0, south: 0.0).isHit)
        XCTAssertTrue(try at(0.0, south: 69.0).isHit)        // 119 m
        XCTAssertFalse(try at(0.0, south: 71.0).isHit)       // 121 m > maxViewDistance
    }

    func testRelativeBearing() throws {
        func helper(_ offset: Vec3, _ forward: Vec3) -> Double {
            return HitDetector.relativeBearingDegrees(offset: offset, forward: forward)
        }
        // helper: (offset, forward) in ENU, only the horizontal (E, N) parts matter
        XCTAssertEqual(helper(Vec3(1, 0, 0), Vec3(0, 1, 0)), 90.0, accuracy: 1e-12)     // east of north-facing
        XCTAssertEqual(helper(Vec3(-1, 0, 0), Vec3(0, 1, 0)), -90.0, accuracy: 1e-12)
        XCTAssertEqual(helper(Vec3(0, -1, 0), Vec3(0, 1, 0)), 180.0)                    // behind
        XCTAssertEqual(helper(Vec3(-0.0, -1, 0), Vec3(-0.0, 1, 0)), 180.0)              // atan2 = -pi -> +180
        XCTAssertEqual(helper(Vec3(0, 7, 0), Vec3(0, 1, 0)), 0.0)
        XCTAssertEqual(helper(Vec3(0, 5, 0), Vec3(1, 0, 0)), -90.0, accuracy: 1e-12)    // north of east-facing
        XCTAssertEqual(helper(Vec3(-1, -1, 0), Vec3(0, 1, 0)), -135.0, accuracy: 1e-12)
        XCTAssertEqual(helper(Vec3(1, 1, 5), Vec3(0, 1, -3)), 45.0, accuracy: 1e-12)    // vertical parts ignored
        XCTAssertEqual(helper(Vec3(0, 0, 5), Vec3(0, 1, 0)), 0.0)                       // target straight above
        XCTAssertEqual(helper(Vec3(3, 0, 0), Vec3(0, 0, 1)), 0.0)                       // camera looking straight up
        XCTAssertEqual(helper(Vec3(Double.nan, 1, 0), Vec3(0, 1, 0)), 0.0)

        // through evaluate: the projection point is 50 m north of Omiya
        let c = try northComment(id: "far")
        func bearing(_ heading: Double, _ elevation: Double) throws -> Double {
            let cam = TestSupport.pose(TestSupport.omiya, TestSupport.lookQuat(heading: heading, elevation: elevation))
            let result = try XCTUnwrap(detector.evaluate(comments: [c], camera: cam, intrinsics: nil,
                                                         centerRange: nil, sceneRange: noDepth).first)
            return result.relativeBearingDegrees
        }
        XCTAssertEqual(try bearing(0.0, 0.0), 0.0, accuracy: 1e-6)
        XCTAssertEqual(try bearing(270.0, 0.0), 90.0, accuracy: 1e-6)      // facing west: north is to the right
        XCTAssertEqual(try bearing(90.0, 0.0), -90.0, accuracy: 1e-6)      // facing east: north is to the left
        let behind = try bearing(180.0, 0.0)                               // +180 or just above -180
        XCTAssertEqual(abs(behind), 180.0, accuracy: 1e-6)
        XCTAssertEqual(try bearing(300.0, 40.0), 60.0, accuracy: 1e-6)     // independent of elevation
        XCTAssertEqual(try bearing(30.0, -20.0), -30.0, accuracy: 1e-6)
        let plain = HitResult(commentID: "x", isHit: true, distance: 1.0, angleDegrees: 0.0,
                              imagePoint: nil, occluded: false)
        XCTAssertEqual(plain.relativeBearingDegrees, 0.0)
    }

    func testOcclusion() throws {
        let c = try northComment(id: "occ")
        let cam = TestSupport.pose(TestSupport.omiya, TestSupport.lookQuat(heading: 0.0, elevation: 0.0))
        var seen: [NormalizedPoint] = []

        func run(range: Double?, intrinsics: CameraIntrinsics?, centerRange: Double?,
                 camera: GeoCameraPose) throws -> HitResult {
            let results = detector.evaluate(comments: [c], camera: camera, intrinsics: intrinsics,
                                            centerRange: centerRange, sceneRange: { n in
                seen.append(n)
                return range
            })
            XCTAssertEqual(results.count, 1)
            return try XCTUnwrap(results.first)
        }

        // threshold: dist <= range * 1.2 + 1.5  ->  50 <= r*1.2+1.5  <=>  r >= 40.4166..
        let blocked = try run(range: 40.0, intrinsics: k, centerRange: nil, camera: cam)
        XCTAssertTrue(blocked.occluded)
        XCTAssertFalse(blocked.isHit)
        let sampled = try XCTUnwrap(seen.last)
        XCTAssertEqual(sampled.u, 0.5, accuracy: 1e-6)
        XCTAssertEqual(sampled.v, 0.5, accuracy: 1e-6)
        let visible = try run(range: 41.0, intrinsics: k, centerRange: nil, camera: cam)
        XCTAssertFalse(visible.occluded)
        XCTAssertTrue(visible.isHit)

        // invalid depth samples are "no depth"
        let invalid: [Double?] = [nil, 0.0, -3.0, Double.nan]
        for bad in invalid {
            XCTAssertTrue(try run(range: bad, intrinsics: k, centerRange: nil, camera: cam).isHit)
        }
        // with intrinsics, centerRange is ignored
        XCTAssertTrue(try run(range: nil, intrinsics: k, centerRange: 10.0, camera: cam).isHit)
        // without intrinsics, centerRange is the occluder
        let center = try run(range: 100.0, intrinsics: nil, centerRange: 10.0, camera: cam)
        XCTAssertTrue(center.occluded)
        XCTAssertFalse(center.isHit)
        XCTAssertTrue(try run(range: nil, intrinsics: nil, centerRange: 45.0, camera: cam).isHit)

        // in the cone but outside the image -> sceneRange is not consulted
        let narrow = CameraIntrinsics(fx: 6000.0, fy: 6000.0, cx: 960.0, cy: 720.0, width: 1920.0, height: 1440.0)
        let turned = TestSupport.pose(TestSupport.omiya, TestSupport.lookQuat(heading: 20.0, elevation: 0.0))
        seen.removeAll()
        let outside = try run(range: 1.0, intrinsics: narrow, centerRange: nil, camera: turned)
        XCTAssertTrue(outside.isHit)
        XCTAssertTrue(seen.isEmpty)
        let ip = try XCTUnwrap(outside.imagePoint)
        XCTAssertFalse(ip.isInsideImage)
    }

    func testSchedulerEmitsOnceUntilInterval() {
        var s = HitScheduler(rehitInterval: 10.0)
        let hit = HitResult(commentID: "a", isHit: true, distance: 5.0, angleDegrees: 1.0,
                            imagePoint: nil, occluded: false)
        let miss = HitResult(commentID: "b", isHit: false, distance: 5.0, angleDegrees: 80.0,
                             imagePoint: nil, occluded: false)
        let known: Set<String> = ["a", "b"]
        func t(_ seconds: Double) -> Date {
            return Date(timeIntervalSince1970: seconds)
        }

        XCTAssertEqual(s.update(results: [hit, miss], knownIDs: known, now: t(100.0)), ["a"])
        XCTAssertEqual(s.lastShown("a"), t(100.0))
        XCTAssertNil(s.lastShown("b"))
        // The Unity version re-emitted every frame.
        let early: [Double] = [100.1, 105.0, 109.9]
        for seconds in early {
            XCTAssertEqual(s.update(results: [hit, miss], knownIDs: known, now: t(seconds)), [])
        }
        XCTAssertEqual(s.update(results: [hit, miss], knownIDs: known, now: t(110.0)), ["a"])
        XCTAssertEqual(s.lastShown("a"), t(110.0))
        XCTAssertEqual(s.update(results: [hit, hit], knownIDs: known, now: t(130.0)), ["a"])   // duplicates in one frame

        // forgetting: id leaves knownIDs -> state dropped -> immediate re-emit when it is back
        let onlyB: Set<String> = ["b"]
        XCTAssertEqual(s.update(results: [], knownIDs: onlyB, now: t(131.0)), [])
        XCTAssertNil(s.lastShown("a"))
        XCTAssertEqual(s.update(results: [hit], knownIDs: known, now: t(132.0)), ["a"])

        // results for unknown ids are ignored
        let stranger = HitResult(commentID: "zz", isHit: true, distance: 1.0, angleDegrees: 1.0,
                                 imagePoint: nil, occluded: false)
        XCTAssertEqual(s.update(results: [stranger], knownIDs: known, now: t(200.0)), [])
    }
}
