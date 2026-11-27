import XCTest
@testable import DemotapeCore

final class LocalizationTests: XCTestCase {

    func testDefaults() {
        let t = LocalizationThresholds()
        XCTAssertEqual(t.enterHorizontal, 10)
        XCTAssertEqual(t.exitHorizontal, 20)
        XCTAssertEqual(t.enterYaw, 15)
        XCTAssertEqual(t.exitYaw, 25)
        XCTAssertFalse(LocalizationGate().isLocalized)
    }

    func testEnterNeedsBothAccuracies() {
        var gate = LocalizationGate()
        XCTAssertFalse(gate.update(horizontalAccuracy: 9, yawAccuracyDegrees: 16, tracking: true))
        XCTAssertFalse(gate.update(horizontalAccuracy: 11, yawAccuracyDegrees: 5, tracking: true))
        XCTAssertFalse(gate.update(horizontalAccuracy: 10, yawAccuracyDegrees: 15, tracking: true))  // strict <
        XCTAssertTrue(gate.update(horizontalAccuracy: 9.9, yawAccuracyDegrees: 14.9, tracking: true))
        XCTAssertTrue(gate.isLocalized)
    }

    func testHysteresis() {
        var gate = LocalizationGate()
        XCTAssertTrue(gate.update(horizontalAccuracy: 5, yawAccuracyDegrees: 5, tracking: true))
        // between enter and exit thresholds: stays localized
        XCTAssertTrue(gate.update(horizontalAccuracy: 15, yawAccuracyDegrees: 20, tracking: true))
        XCTAssertTrue(gate.update(horizontalAccuracy: 20, yawAccuracyDegrees: 25, tracking: true))   // strict >
        // either one above its exit threshold: lost
        XCTAssertFalse(gate.update(horizontalAccuracy: 20.1, yawAccuracyDegrees: 5, tracking: true))
        // ...and it does not come back in the hysteresis band
        XCTAssertFalse(gate.update(horizontalAccuracy: 15, yawAccuracyDegrees: 20, tracking: true))
        XCTAssertTrue(gate.update(horizontalAccuracy: 5, yawAccuracyDegrees: 5, tracking: true))
        XCTAssertFalse(gate.update(horizontalAccuracy: 5, yawAccuracyDegrees: 25.1, tracking: true))
    }

    func testTrackingLostAndNonFinite() {
        var gate = LocalizationGate()
        XCTAssertFalse(gate.update(horizontalAccuracy: 1, yawAccuracyDegrees: 1, tracking: false))
        XCTAssertTrue(gate.update(horizontalAccuracy: 1, yawAccuracyDegrees: 1, tracking: true))
        XCTAssertFalse(gate.update(horizontalAccuracy: 1, yawAccuracyDegrees: 1, tracking: false))
        XCTAssertTrue(gate.update(horizontalAccuracy: 1, yawAccuracyDegrees: 1, tracking: true))
        XCTAssertFalse(gate.update(horizontalAccuracy: Double.nan, yawAccuracyDegrees: 1, tracking: true))
        XCTAssertTrue(gate.update(horizontalAccuracy: 1, yawAccuracyDegrees: 1, tracking: true))
        XCTAssertFalse(gate.update(horizontalAccuracy: 1, yawAccuracyDegrees: Double.infinity, tracking: true))
        XCTAssertFalse(gate.update(horizontalAccuracy: Double.nan, yawAccuracyDegrees: Double.nan, tracking: true))
        XCTAssertTrue(gate.update(horizontalAccuracy: 1, yawAccuracyDegrees: 1, tracking: true))
        XCTAssertFalse(gate.update(horizontalAccuracy: -1, yawAccuracyDegrees: 1, tracking: true))   // invalid marker
    }

    func testResetAndCustomThresholds() {
        var t = LocalizationThresholds()
        t.enterHorizontal = 2
        t.exitHorizontal = 4
        t.enterYaw = 3
        t.exitYaw = 6
        var gate = LocalizationGate(thresholds: t)
        XCTAssertEqual(gate.thresholds, t)
        XCTAssertFalse(gate.update(horizontalAccuracy: 3, yawAccuracyDegrees: 1, tracking: true))
        XCTAssertTrue(gate.update(horizontalAccuracy: 1.5, yawAccuracyDegrees: 1, tracking: true))
        XCTAssertTrue(gate.update(horizontalAccuracy: 3.5, yawAccuracyDegrees: 5, tracking: true))
        gate.reset()
        XCTAssertFalse(gate.isLocalized)
        XCTAssertFalse(gate.update(horizontalAccuracy: 3.5, yawAccuracyDegrees: 5, tracking: true))
    }
}
