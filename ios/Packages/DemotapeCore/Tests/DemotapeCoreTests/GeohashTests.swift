import Foundation
import XCTest
@testable import DemotapeCore

final class GeohashTests: XCTestCase {
    func testKnownVectors() {
        XCTAssertEqual(Geohash.encode(latitude: 42.6, longitude: -5.6, precision: 5), "ezs42")
        XCTAssertEqual(Geohash.encode(latitude: 57.64911, longitude: 10.40744, precision: 11), "u4pruydqqvj")
        XCTAssertEqual(Geohash.encode(latitude: 35.906, longitude: 139.624, precision: 9), "xn7k30rpe")
        XCTAssertEqual(Geohash.encode(latitude: 35.906, longitude: 139.624, precision: 0), "")
        XCTAssertEqual(Geohash.encode(latitude: Double.nan, longitude: 139.624, precision: 9), "")
        XCTAssertEqual(Geohash.encode(latitude: 35.906, longitude: 139.624 + 360.0, precision: 9), "xn7k30rpe")
    }

    func testBounds() throws {
        let b = try XCTUnwrap(Geohash.bounds(of: "ezs42"))
        XCTAssertEqual(b.minLat, 42.5830078125)
        XCTAssertEqual(b.maxLat, 42.626953125)
        XCTAssertEqual(b.minLon, -5.625)
        XCTAssertEqual(b.maxLon, -5.5810546875)
        XCTAssertNil(Geohash.bounds(of: ""))
        XCTAssertNil(Geohash.bounds(of: "abc"))       // 'a' is not in the alphabet
        let o = try XCTUnwrap(Geohash.bounds(of: "xn7k30rpe"))
        XCTAssertTrue(o.minLat <= 35.906 && 35.906 <= o.maxLat)
        XCTAssertTrue(o.minLon <= 139.624 && 139.624 <= o.maxLon)
    }

    func testNeighbors() {
        XCTAssertEqual(Geohash.neighbors(of: "dqcjq"),
                       ["dqcjw", "dqcjx", "dqcjr", "dqcjp", "dqcjn", "dqcjj", "dqcjm", "dqcjt"])
        XCTAssertEqual(Geohash.neighbors(of: "ezs42"),
                       ["ezs48", "ezs49", "ezs43", "ezs41", "ezs40", "ezefp", "ezefr", "ezefx"])
        // antimeridian wrap
        XCTAssertEqual(Geohash.neighbors(of: "xbpbp"),
                       ["xbpbr", "80002", "80000", "2pbpb", "rzzzz", "rzzzy", "xbpbn", "xbpbq"])
        // pole: the northern row clamps onto existing cells -> deduped
        XCTAssertEqual(Geohash.neighbors(of: "u"), ["v", "t", "s", "e", "g"])
        XCTAssertEqual(Geohash.neighbors(of: "a!"), [])
    }

    func testQueryPrecision() {
        let radii: [Double] = [10, 50, 100, 150, 200, 1000, 5000, 1e7, 0]
        let expected: [Int] = [8, 7, 7, 6, 6, 5, 4, 1, 9]
        for i in 0..<radii.count {
            XCTAssertEqual(Geohash.queryPrecision(latitude: 35.906, radiusMeters: radii[i]), expected[i],
                           "radius \(radii[i])")
        }
    }

    func testQueryBoundsCoverCircle() {
        let bounds = Geohash.queryBounds(latitude: 35.906, longitude: 139.624, radiusMeters: 100.0)
        XCTAssertEqual(bounds.map { $0.start },
                       ["xn7k30n", "xn7k30p", "xn7k30q", "xn7k30r", "xn7k30w", "xn7k30x", "xn7k320", "xn7k322", "xn7k328"])
        for b in bounds {
            XCTAssertEqual(b.end, b.start + "~")
        }
        // every point on (and inside) the circle falls in one of the ranges
        let radii: [Double] = [25.0, 100.0, 149.0, 600.0]
        for radius in radii {
            let bs = Geohash.queryBounds(latitude: 35.906, longitude: 139.624, radiusMeters: radius)
            XCTAssertEqual(bs.count, 9)
            XCTAssertEqual(bs.map { $0.start }, bs.map { $0.start }.sorted())
            for i in 0..<72 {
                let fractions: [Double] = [0.5, 1.0]
                for fraction in fractions {
                    let heading = Double(i) * 5.0
                    let dir = Geodesy.direction(headingDegrees: heading, elevationDegrees: 0.0)
                    let c = Geodesy.coordinate(atENU: dir * (radius * fraction), from: TestSupport.omiya)
                    let g = Geohash.encode(latitude: c.latitude, longitude: c.longitude, precision: 9)
                    let covered = bs.contains { $0.start <= g && g < $0.end }
                    XCTAssertTrue(covered, "radius \(radius) heading \(heading)")
                }
            }
        }
        XCTAssertTrue(Geohash.queryBounds(latitude: Double.nan, longitude: 0.0, radiusMeters: 10.0).isEmpty)
    }
}
