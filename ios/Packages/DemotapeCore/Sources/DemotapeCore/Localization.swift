import Foundation

// VPS localization gate (ARCHITECTURE.md §4.7).

public struct LocalizationThresholds: Equatable {
    public var enterHorizontal: Double = 10        // meters
    public var exitHorizontal: Double = 20         // meters
    public var enterYaw: Double = 15               // degrees
    public var exitYaw: Double = 25                // degrees

    public init() {}
}

/// Hysteresis like Google's sample: becomes localized when both accuracies are
/// below the enter thresholds; loses it when either exceeds the exit thresholds.
/// Not tracking, or a non-finite / negative accuracy, always means "not localized".
public struct LocalizationGate {
    public var thresholds: LocalizationThresholds
    public private(set) var isLocalized: Bool

    public init(thresholds: LocalizationThresholds = LocalizationThresholds()) {
        self.thresholds = thresholds
        self.isLocalized = false
    }

    @discardableResult
    public mutating func update(horizontalAccuracy: Double, yawAccuracyDegrees: Double, tracking: Bool) -> Bool {
        let finite = horizontalAccuracy.isFinite && yawAccuracyDegrees.isFinite
            && horizontalAccuracy >= 0 && yawAccuracyDegrees >= 0
        if !tracking || !finite {
            isLocalized = false
            return isLocalized
        }
        if isLocalized {
            if horizontalAccuracy > thresholds.exitHorizontal || yawAccuracyDegrees > thresholds.exitYaw {
                isLocalized = false
            }
        } else {
            if horizontalAccuracy < thresholds.enterHorizontal && yawAccuracyDegrees < thresholds.enterYaw {
                isLocalized = true
            }
        }
        return isLocalized
    }

    public mutating func reset() {
        isLocalized = false
    }
}
