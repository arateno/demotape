import Foundation

// Thermal-aware rate limiting (ARCHITECTURE.md §4.7).

public enum PerformanceTier: Int, Comparable {
    case full = 0, reduced = 1, minimal = 2

    public static func < (lhs: PerformanceTier, rhs: PerformanceTier) -> Bool {
        return lhs.rawValue < rhs.rawValue
    }
}

public enum PeriodicJob: CaseIterable {
    case monocularDepth, streetscapeGrid, centerDepth, hitTest, debugText, lidarSample
}

/// Maps ProcessInfo.ThermalState.rawValue (0 nominal … 3 critical) + low-power flag to a tier.
public enum PerformancePolicy {
    /// nominal/fair → full, serious → reduced, critical (or above) → minimal;
    /// low-power mode bumps the result one tier (capped at minimal).
    public static func tier(thermalStateRaw: Int, lowPowerMode: Bool) -> PerformanceTier {
        let base: PerformanceTier
        if thermalStateRaw <= 1 {
            base = .full
        } else if thermalStateRaw == 2 {
            base = .reduced
        } else {
            base = .minimal
        }
        if !lowPowerMode { return base }
        switch base {
        case .full:
            return .reduced
        case .reduced:
            return .minimal
        case .minimal:
            return .minimal
        }
    }

    /// Minimum seconds between runs of each job at a tier.
    public static func interval(_ job: PeriodicJob, tier: PerformanceTier) -> TimeInterval {
        let table: (full: TimeInterval, reduced: TimeInterval, minimal: TimeInterval)
        switch job {
        case .monocularDepth:
            table = (full: 0.2, reduced: 0.5, minimal: 1.5)
        case .streetscapeGrid:
            table = (full: 0.5, reduced: 1.0, minimal: 3.0)
        case .centerDepth:
            table = (full: 0.066, reduced: 0.1, minimal: 0.25)
        case .hitTest:
            table = (full: 0.1, reduced: 0.2, minimal: 0.5)
        case .debugText:
            table = (full: 0.25, reduced: 0.5, minimal: 1.0)
        case .lidarSample:
            table = (full: 0.1, reduced: 0.2, minimal: 0.5)
        }
        switch tier {
        case .full:
            return table.full
        case .reduced:
            return table.reduced
        case .minimal:
            return table.minimal
        }
    }
}

public struct RateGate {
    /// Slack for floating-point timestamp differences (1 µs).
    static let tolerance: TimeInterval = 1e-6
    private var last: TimeInterval?

    public init() {
        self.last = nil
    }

    /// true (and records `now`) if at least `interval` passed since the last true.
    /// The first call is always true. If the clock went backwards the job runs
    /// (and the gate re-bases on the new clock). A non-finite `now` never runs.
    public mutating func shouldRun(now: TimeInterval, interval: TimeInterval) -> Bool {
        guard now.isFinite else { return false }
        guard let previous = last else {
            last = now
            return true
        }
        let elapsed = now - previous
        // Tolerance: timestamps are Doubles, so e.g. 101.1 - 101.0 == 0.0999999999999943.
        // Without it a job scheduled exactly on its cadence would skip a beat.
        if elapsed < 0 || elapsed >= interval - RateGate.tolerance {
            last = now
            return true
        }
        return false
    }
}
