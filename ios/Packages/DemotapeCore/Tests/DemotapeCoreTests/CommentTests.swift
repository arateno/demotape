import Foundation
import XCTest
@testable import DemotapeCore

final class CommentTests: XCTestCase {
    /// A document as written by the legacy Unity app.
    private func legacyDoc() -> [String: Any] {
        let doc: [String: Any] = [
            "comment": "  ここにいるよ \n",
            "commentId": "0123456789abcdef0123456789abcdef",
            "userId": "user-1",
            "latitude": 35.906,
            "longitude": 139.624,
            "altitude": 71,              // Int on purpose
            "heading": 90,
            "pitch": 16.5,               // Unity: positive = looking DOWN
            "projectionDistance": 5.25,
            "geohash": "xn7k30rpe",
        ]
        return doc
    }

    func testSanitize() {
        XCTAssertEqual(CommentSchema.sanitize(text: "  hi \n"), "hi")
        XCTAssertNil(CommentSchema.sanitize(text: " \n\t "))
        let max = String(repeating: "a", count: 120)
        XCTAssertEqual(CommentSchema.sanitize(text: max), max)
        XCTAssertNil(CommentSchema.sanitize(text: max + "a"))
    }

    func testDecodeLegacy() throws {
        let created = Date(timeIntervalSince1970: 1_700_000_000)
        let c = try XCTUnwrap(CommentSchema.decode(legacyDoc(), createdAt: created))
        XCTAssertEqual(c.id, "0123456789abcdef0123456789abcdef")
        XCTAssertEqual(c.text, "ここにいるよ")
        XCTAssertEqual(c.origin, GeoCoordinate(latitude: 35.906, longitude: 139.624, altitude: 71.0))
        XCTAssertEqual(c.headingDegrees, 90.0)
        XCTAssertEqual(c.elevationDegrees, -16.5)                 // sign flipped
        XCTAssertEqual(c.projectionDistance, 5.25)
        XCTAssertEqual(c.geohash, "xn7k30rpe")
        XCTAssertEqual(c.userId, "user-1")
        XCTAssertNil(c.depthSource)
        XCTAssertEqual(c.schemaVersion, 1)
        XCTAssertEqual(c.createdAt, created)
    }

    func testDecodeNumberTypes() throws {
        // Every numeric representation must decode (no reliance on Darwin NSNumber bridging).
        let values: [Any] = [71.0, Float(71), 71, Int64(71), Int32(71), UInt(71), NSNumber(value: 71), " 71 "]
        for value in values {
            var d = legacyDoc()
            d["altitude"] = value
            let c = try XCTUnwrap(CommentSchema.decode(d, createdAt: nil), "\(type(of: value))")
            XCTAssertEqual(c.origin.altitude, 71.0, "\(type(of: value))")
            XCTAssertNil(c.createdAt)
        }
        XCTAssertNil(CommentSchema.number(nil))
        XCTAssertNil(CommentSchema.number("abc"))
        XCTAssertNil(CommentSchema.number(Double.nan))
        XCTAssertNil(CommentSchema.number([1, 2]))
    }

    func testDecodeVariants() throws {
        var d = legacyDoc()
        d["projectionDistance"] = -1
        XCTAssertNil(try XCTUnwrap(CommentSchema.decode(d, createdAt: nil)).projectionDistance)
        d["projectionDistance"] = 0
        XCTAssertNil(try XCTUnwrap(CommentSchema.decode(d, createdAt: nil)).projectionDistance)
        d["projectionDistance"] = 500.0
        XCTAssertEqual(try XCTUnwrap(CommentSchema.decode(d, createdAt: nil)).projectionDistance, 150.0)
        d["projectionDistance"] = "42.5"            // numbers as strings are tolerated
        XCTAssertEqual(try XCTUnwrap(CommentSchema.decode(d, createdAt: nil)).projectionDistance, 42.5)
        d.removeValue(forKey: "projectionDistance")
        XCTAssertNil(try XCTUnwrap(CommentSchema.decode(d, createdAt: nil)).projectionDistance)

        d = legacyDoc()
        d["elevation"] = 12.0                       // v2 field wins over pitch
        d["schemaVersion"] = 2
        d["depthSource"] = "lidar"
        let v2 = try XCTUnwrap(CommentSchema.decode(d, createdAt: nil))
        XCTAssertEqual(v2.elevationDegrees, 12.0)
        XCTAssertEqual(v2.schemaVersion, 2)
        XCTAssertEqual(v2.depthSource, "lidar")

        d = legacyDoc()
        d["pitch"] = 350.0                          // Unity eulerAngles.x for "10 deg up"
        XCTAssertEqual(try XCTUnwrap(CommentSchema.decode(d, createdAt: nil)).elevationDegrees, 10.0, accuracy: 1e-12)
        d["heading"] = -90
        XCTAssertEqual(try XCTUnwrap(CommentSchema.decode(d, createdAt: nil)).headingDegrees, 270.0)

        d = legacyDoc()
        d.removeValue(forKey: "geohash")
        d.removeValue(forKey: "userId")
        let bare = try XCTUnwrap(CommentSchema.decode(d, createdAt: nil))
        XCTAssertEqual(bare.geohash, "xn7k30rpe")
        XCTAssertEqual(bare.userId, "")

        d = legacyDoc()
        d["comment"] = String(repeating: "x", count: 300)
        XCTAssertEqual(try XCTUnwrap(CommentSchema.decode(d, createdAt: nil)).text, String(repeating: "x", count: 120))
    }

    func testDecodeRejects() {
        let required = ["commentId", "comment", "latitude", "longitude", "altitude", "heading", "pitch"]
        for key in required {
            var d = legacyDoc()
            d.removeValue(forKey: key)
            XCTAssertNil(CommentSchema.decode(d, createdAt: nil), key)
        }
        let bad: [(key: String, value: Any)] = [
            (key: "comment", value: "   "),
            (key: "commentId", value: ""),
            (key: "latitude", value: 123.0),
            (key: "longitude", value: Double.nan),
            (key: "latitude", value: "abc"),
        ]
        for entry in bad {
            var d = legacyDoc()
            d[entry.key] = entry.value
            XCTAssertNil(CommentSchema.decode(d, createdAt: nil), entry.key)
        }
        var d = legacyDoc()
        d["latitude"] = 0
        d["longitude"] = 0
        XCTAssertNil(CommentSchema.decode(d, createdAt: nil))
    }

    func testEncodeRoundTrip() throws {
        var c = try XCTUnwrap(CommentSchema.decode(legacyDoc(), createdAt: nil))
        c.depthSource = "monocular"
        var e = CommentSchema.encode(c)
        XCTAssertEqual(e["schemaVersion"] as? Int, 2)
        XCTAssertEqual(e["elevation"] as? Double, -16.5)
        XCTAssertEqual(e["pitch"] as? Double, 16.5)
        XCTAssertEqual(e["projectionDistance"] as? Double, 5.25)
        XCTAssertEqual(e["comment"] as? String, "ここにいるよ")
        XCTAssertEqual(e["commentId"] as? String, c.id)
        XCTAssertEqual(e["depthSource"] as? String, "monocular")
        XCTAssertNil(e["timestamp"])
        let c2 = try XCTUnwrap(CommentSchema.decode(e, createdAt: nil))
        XCTAssertEqual(c2.elevationDegrees, c.elevationDegrees)
        XCTAssertEqual(c2.headingDegrees, c.headingDegrees)
        XCTAssertEqual(c2.origin, c.origin)
        XCTAssertEqual(c2.schemaVersion, 2)
        XCTAssertEqual(c2.geohash, c.geohash)
        XCTAssertEqual(c2.depthSource, "monocular")

        c.projectionDistance = nil
        c.depthSource = nil
        e = CommentSchema.encode(c)
        XCTAssertEqual(e["projectionDistance"] as? Double, -1.0)
        XCTAssertNil(e["depthSource"])
        XCTAssertNil(try XCTUnwrap(CommentSchema.decode(e, createdAt: nil)).projectionDistance)
    }

    func testMake() throws {
        let coordinate = GeoCoordinate(latitude: 35.906, longitude: 139.624, altitude: 71.5)
        let pose = TestSupport.pose(coordinate, TestSupport.lookQuat(heading: 225.0, elevation: -20.0))
        let now = Date(timeIntervalSince1970: 123)
        let c = try XCTUnwrap(CommentSchema.make(text: "  hello ", pose: pose, projectionDistance: 500.0,
                                                 depthSource: "lidar", userId: "u1", now: now, id: "abc"))
        XCTAssertEqual(c.text, "hello")
        XCTAssertEqual(c.id, "abc")
        XCTAssertEqual(c.userId, "u1")
        XCTAssertEqual(c.headingDegrees, 225.0, accuracy: 1e-9)
        XCTAssertEqual(c.elevationDegrees, -20.0, accuracy: 1e-9)
        XCTAssertEqual(c.projectionDistance, 150.0)
        XCTAssertEqual(c.geohash, "xn7k30rpe")
        XCTAssertEqual(c.schemaVersion, 2)
        XCTAssertEqual(c.depthSource, "lidar")
        XCTAssertEqual(c.createdAt, now)
        XCTAssertEqual(c.origin, coordinate)

        let unknown = try XCTUnwrap(CommentSchema.make(text: "x", pose: pose, projectionDistance: -1.0,
                                                       depthSource: nil, userId: "u1", now: now, id: "abc"))
        XCTAssertNil(unknown.projectionDistance)
        let missing = try XCTUnwrap(CommentSchema.make(text: "x", pose: pose, projectionDistance: nil,
                                                       depthSource: nil, userId: "u1", now: now, id: "abc"))
        XCTAssertNil(missing.projectionDistance)
        XCTAssertNil(CommentSchema.make(text: "   ", pose: pose, projectionDistance: 5.0,
                                        depthSource: nil, userId: "u1", now: now, id: "abc"))
        let nullIsland = TestSupport.pose(GeoCoordinate(latitude: 0, longitude: 0, altitude: 0))
        XCTAssertNil(CommentSchema.make(text: "x", pose: nullIsland, projectionDistance: 5.0,
                                        depthSource: nil, userId: "u1", now: now, id: "abc"))
    }

    func testProjectionPoint() throws {
        var d = legacyDoc()
        d["heading"] = 0
        d["pitch"] = 0
        d["projectionDistance"] = 100.0
        d["altitude"] = 70
        var c = try XCTUnwrap(CommentSchema.decode(d, createdAt: nil))
        let p = c.projectionPoint(fallbackDistance: 20.0)
        TestSupport.assertVec(Geodesy.enu(of: p, from: TestSupport.omiya), Vec3(0, 100, 0), accuracy: 1e-6)
        c.projectionDistance = nil
        let q = c.projectionPoint(fallbackDistance: 20.0)
        TestSupport.assertVec(Geodesy.enu(of: q, from: TestSupport.omiya), Vec3(0, 20, 0), accuracy: 1e-6)
    }
}
