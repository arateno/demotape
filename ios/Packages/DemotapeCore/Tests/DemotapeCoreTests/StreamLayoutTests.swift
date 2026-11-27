import XCTest
@testable import DemotapeCore

// Same scenarios / numbers as tools/reference/test_stream_ref.py.
final class StreamLayoutTests: XCTestCase {

    private func engine(columns: Int = 10) -> StreamLayoutEngine {
        var c = StreamLayoutConfig(screenHeight: 800.0)
        c.columnCount = columns
        return StreamLayoutEngine(config: c)
    }

    func testConfigDefaults() {
        let c = StreamLayoutConfig(screenHeight: 800.0)
        XCTAssertEqual(c.columnCount, 10)
        XCTAssertEqual(c.duration, 5.0)
        XCTAssertEqual(c.gap, 12.0)
        XCTAssertEqual(c.screenHeight, 800.0)
    }

    func testPlacementKinematics() {
        let p = engine().place(key: "a", height: 100.0, at: 2.0)
        XCTAssertEqual(p.lane, 0)
        XCTAssertEqual(p.speed, 180.0, accuracy: 1e-9)
        XCTAssertEqual(p.endTime, 7.0, accuracy: 1e-9)
        XCTAssertEqual(p.topEdge(at: 2.0), 0.0, accuracy: 1e-9)
        XCTAssertEqual(p.topEdge(at: 3.0), 180.0, accuracy: 1e-9)
        XCTAssertEqual(p.topEdge(at: p.endTime), 900.0, accuracy: 1e-9)       // screenHeight + height
        XCTAssertEqual(p.bottomEdge(at: p.endTime), 800.0, accuracy: 1e-9)    // bottom edge leaves the screen
    }

    func testTwoCloseCommentsUseDifferentLanes() {
        let e = engine()
        XCTAssertEqual(e.place(key: "a", height: 100.0, at: 0.0).lane, 0)
        XCTAssertEqual(e.place(key: "b", height: 100.0, at: 0.1).lane, 1)
    }

    func testLaneReusedOncePreviousMovedUp() {
        let e = engine()
        XCTAssertEqual(e.place(key: "a", height: 100.0, at: 0.0).lane, 0)
        // a.bottom(0.6) = 108 - 100 = 8 < gap 12  -> still blocked
        XCTAssertEqual(e.place(key: "b", height: 100.0, at: 0.6).lane, 1)
        // a.bottom(0.7) = 126 - 100 = 26 >= 12    -> lane 0 again
        XCTAssertEqual(e.place(key: "c", height: 100.0, at: 0.7).lane, 0)
    }

    func testFastLongCommentDoesNotCatchUp() {
        let e = engine()
        let a = e.place(key: "a", height: 50.0, at: 0.0)
        XCTAssertEqual(a.lane, 0)
        XCTAssertEqual(a.speed, 170.0, accuracy: 1e-9)
        // At t=1 a.bottom = 120 (free at entry), but b (speed 280) would reach
        // 1120 at t=5 while a.bottom is only 800 -> overlap -> lane 0 refused.
        let b = e.place(key: "b", height: 600.0, at: 1.0)
        XCTAssertEqual(b.speed, 280.0, accuracy: 1e-9)
        XCTAssertEqual(b.lane, 1)
        // A same-speed comment at the same instant fits lane 0.
        XCTAssertEqual(e.place(key: "c", height: 50.0, at: 1.0).lane, 0)
    }

    func testAllLanesBusyPicksEarliestFreeingLane() {
        let e = engine(columns: 3)
        XCTAssertEqual(e.place(key: "a", height: 100.0, at: 0.0).lane, 0)
        XCTAssertEqual(e.place(key: "b", height: 100.0, at: 0.1).lane, 1)
        XCTAssertEqual(e.place(key: "c", height: 100.0, at: 0.2).lane, 2)
        XCTAssertEqual(e.place(key: "d", height: 100.0, at: 0.7).lane, 0)      // lane 0 free again, ends 5.7
        // t=0.72: lane0 (d) just started, lane1 b.bottom = 11.6 < 12, lane2 c.bottom < 0.
        // Ends: lane0 5.7, lane1 5.1, lane2 5.2 -> lane 1.
        XCTAssertEqual(e.place(key: "e", height: 100.0, at: 0.72).lane, 1)
        // tie on end time -> lowest lane
        let e2 = engine(columns: 2)
        e2.place(key: "a", height: 100.0, at: 0.0)
        e2.place(key: "b", height: 100.0, at: 0.0)
        XCTAssertEqual(e2.place(key: "c", height: 100.0, at: 0.0).lane, 0)
    }

    func testPlaceSameKeyTwiceIsIdempotent() {
        // Regression: the Unity version re-created finished comments every frame.
        let e = engine()
        let p1 = e.place(key: "id@1.0", height: 100.0, at: 1.0)
        let p2 = e.place(key: "id@1.0", height: 300.0, at: 1.5)
        XCTAssertEqual(p1, p2)
        XCTAssertEqual(e.active.count, 1)
        XCTAssertEqual(e.place(key: "other@1.5", height: 100.0, at: 1.5).lane, 1)
        XCTAssertEqual(e.active.count, 2)
    }

    func testPrune() {
        let e = engine()
        e.place(key: "a", height: 100.0, at: 0.0)       // ends 5.0
        e.place(key: "b", height: 100.0, at: 1.0)       // ends 6.0
        e.prune(now: 4.999)
        XCTAssertEqual(e.active.map { $0.key }, ["a", "b"])
        e.prune(now: 5.0)                                // endTime <= now is removed
        XCTAssertEqual(e.active.map { $0.key }, ["b"])
        e.prune(now: 100.0)
        XCTAssertTrue(e.active.isEmpty)
        XCTAssertEqual(e.place(key: "c", height: 100.0, at: 100.0).lane, 0)
    }

    func testDegenerateConfig() {
        var c = StreamLayoutConfig(screenHeight: 800.0)
        c.columnCount = 0
        let e = StreamLayoutEngine(config: c)
        XCTAssertEqual(e.place(key: "a", height: 100.0, at: 0.0).lane, 0)
        XCTAssertEqual(e.place(key: "b", height: 100.0, at: 0.0).lane, 0)
        XCTAssertEqual(e.place(key: "c", height: -5.0, at: 0.0).height, 0.0)
    }

    // MARK: vertical text

    func testVerticalText() {
        let g = VerticalText.glyphs("ラーメン〜(笑)")
        XCTAssertEqual(g.map { $0.glyph }, ["ラ", "ー", "メ", "ン", "〜", "(", "笑", ")"])
        XCTAssertEqual(g.map { $0.rotate }, [false, true, false, false, true, true, false, true])
    }

    func testVerticalTextGraphemeClusters() {
        let family = "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}"     // family emoji (ZWJ sequence)
        let ga = "\u{304B}\u{3099}"                                     // か + combining dakuten
        let thumbs = "\u{1F44D}\u{1F3FD}"                               // thumbs up + skin tone
        let s = "w" + family + ga + thumbs + "\u{2026}"
        let g = VerticalText.glyphs(s)
        XCTAssertEqual(g.count, 5)
        XCTAssertEqual(g.map { $0.glyph }, ["w", family, ga, thumbs, "\u{2026}"])
        XCTAssertEqual(g.map { $0.rotate }, [false, false, false, false, true])
        if g.count == 5 {
            XCTAssertEqual(g[1].glyph.unicodeScalars.count, 5)
            XCTAssertEqual(g[2].glyph.unicodeScalars.count, 2)
            XCTAssertEqual(g[3].glyph.unicodeScalars.count, 2)
        }
        XCTAssertTrue(VerticalText.glyphs("").isEmpty)
        let none = VerticalText.glyphs("a-b", rotated: Set<Character>())
        XCTAssertEqual(none.map { $0.glyph }, ["a", "-", "b"])
        XCTAssertEqual(none.map { $0.rotate }, [false, false, false])
        XCTAssertEqual(VerticalText.defaultRotated.count, 23)
    }
}
