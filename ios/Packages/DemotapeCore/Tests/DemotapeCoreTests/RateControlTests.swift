import XCTest
@testable import DemotapeCore

final class RateControlTests: XCTestCase {

    func testTierOrdering() {
        XCTAssertTrue(PerformanceTier.full < PerformanceTier.reduced)
        XCTAssertTrue(PerformanceTier.reduced < PerformanceTier.minimal)
        XCTAssertFalse(PerformanceTier.minimal < PerformanceTier.full)
        XCTAssertEqual(max(PerformanceTier.full, PerformanceTier.minimal), .minimal)
        XCTAssertEqual(PerformanceTier(rawValue: 1), .reduced)
    }

    func testTierMapping() {
        XCTAssertEqual(PerformancePolicy.tier(thermalStateRaw: 0, lowPowerMode: false), .full)
        XCTAssertEqual(PerformancePolicy.tier(thermalStateRaw: 1, lowPowerMode: false), .full)
        XCTAssertEqual(PerformancePolicy.tier(thermalStateRaw: 2, lowPowerMode: false), .reduced)
        XCTAssertEqual(PerformancePolicy.tier(thermalStateRaw: 3, lowPowerMode: false), .minimal)
        XCTAssertEqual(PerformancePolicy.tier(thermalStateRaw: 0, lowPowerMode: true), .reduced)
        XCTAssertEqual(PerformancePolicy.tier(thermalStateRaw: 1, lowPowerMode: true), .reduced)
        XCTAssertEqual(PerformancePolicy.tier(thermalStateRaw: 2, lowPowerMode: true), .minimal)
        XCTAssertEqual(PerformancePolicy.tier(thermalStateRaw: 3, lowPowerMode: true), .minimal)
        // unknown raw values
        XCTAssertEqual(PerformancePolicy.tier(thermalStateRaw: 7, lowPowerMode: false), .minimal)
        XCTAssertEqual(PerformancePolicy.tier(thermalStateRaw: -1, lowPowerMode: false), .full)
    }

    func testIntervals() {
        let expected: [(job: PeriodicJob, full: Double, reduced: Double, minimal: Double)] = [
            (job: .monocularDepth, full: 0.2, reduced: 0.5, minimal: 1.5),
            (job: .streetscapeGrid, full: 0.5, reduced: 1.0, minimal: 3.0),
            (job: .centerDepth, full: 0.066, reduced: 0.1, minimal: 0.25),
            (job: .hitTest, full: 0.1, reduced: 0.2, minimal: 0.5),
            (job: .debugText, full: 0.25, reduced: 0.5, minimal: 1.0),
            (job: .lidarSample, full: 0.1, reduced: 0.2, minimal: 0.5),
        ]
        XCTAssertEqual(expected.count, PeriodicJob.allCases.count)
        for e in expected {
            XCTAssertEqual(PerformancePolicy.interval(e.job, tier: .full), e.full, accuracy: 1e-12)
            XCTAssertEqual(PerformancePolicy.interval(e.job, tier: .reduced), e.reduced, accuracy: 1e-12)
            XCTAssertEqual(PerformancePolicy.interval(e.job, tier: .minimal), e.minimal, accuracy: 1e-12)
        }
        // lower tiers never run more often
        for job in PeriodicJob.allCases {
            let f = PerformancePolicy.interval(job, tier: .full)
            let r = PerformancePolicy.interval(job, tier: .reduced)
            let m = PerformancePolicy.interval(job, tier: .minimal)
            XCTAssertGreaterThan(f, 0.0)
            XCTAssertLessThanOrEqual(f, r)
            XCTAssertLessThanOrEqual(r, m)
        }
    }

    func testRateGate() {
        var gate = RateGate()
        XCTAssertTrue(gate.shouldRun(now: 100.0, interval: 0.5))      // first call
        XCTAssertFalse(gate.shouldRun(now: 100.2, interval: 0.5))
        XCTAssertFalse(gate.shouldRun(now: 100.4, interval: 0.5))
        XCTAssertTrue(gate.shouldRun(now: 100.5, interval: 0.5))      // exactly the interval
        // `last` is only stored on true: 100.9 is 0.4 after 100.5
        XCTAssertFalse(gate.shouldRun(now: 100.9, interval: 0.5))
        XCTAssertTrue(gate.shouldRun(now: 101.0, interval: 0.5))
        // interval may change between calls (tier change)
        XCTAssertTrue(gate.shouldRun(now: 101.1, interval: 0.1))
    }

    func testRateGateClockBackwardsAndNonFinite() {
        var gate = RateGate()
        XCTAssertFalse(gate.shouldRun(now: Double.nan, interval: 1.0))  // not recorded
        XCTAssertTrue(gate.shouldRun(now: 50.0, interval: 1.0))
        XCTAssertTrue(gate.shouldRun(now: 10.0, interval: 1.0))        // clock went backwards -> run
        XCTAssertFalse(gate.shouldRun(now: 10.5, interval: 1.0))       // re-based on the new clock
        XCTAssertTrue(gate.shouldRun(now: 11.0, interval: 1.0))
        XCTAssertFalse(gate.shouldRun(now: Double.infinity, interval: 1.0))
        XCTAssertTrue(gate.shouldRun(now: 12.0, interval: 0.0))        // zero interval always runs
    }
}
