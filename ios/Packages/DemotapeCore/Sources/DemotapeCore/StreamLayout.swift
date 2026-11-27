import Foundation

// Vertical, Niconico-style comment stream layout (ARCHITECTURE.md §4.8).
// Python mirror: tools/reference/stream_ref.py — keep both in sync.
//
// Geometry: every comment is a vertical column of glyphs rising from below the
// screen to above it. "Edge" values are distances from the screen bottom
// (points, positive up). Lanes are columns; lane 0 is the right-most.

public struct StreamLayoutConfig: Equatable {
    public var columnCount: Int = 10
    public var duration: TimeInterval = 5          // seconds to cross the screen
    public var gap: Double = 12                    // points between consecutive comments in a lane
    public var screenHeight: Double

    public init(screenHeight: Double) {
        self.screenHeight = screenHeight
    }
}

public struct StreamPlacement: Equatable {
    public var key: String                         // unique per showing: "\(commentID)@\(startTime)"
    public var lane: Int                           // 0 = right-most column
    public var startTime: TimeInterval
    public var height: Double                      // text block height (points)
    public var speed: Double                       // points / second = (screenHeight + height) / duration
    public var duration: TimeInterval              // seconds on screen (config.duration when placed)

    public init(key: String, lane: Int, startTime: TimeInterval, height: Double, speed: Double,
                duration: TimeInterval) {
        self.key = key
        self.lane = lane
        self.startTime = startTime
        self.height = height
        self.speed = speed
        self.duration = duration
    }

    /// startTime + duration: the bottom edge reaches the top of the screen.
    public var endTime: TimeInterval {
        return startTime + duration
    }

    /// Top edge (distance from screen bottom, points); starts at 0 (just below), ends at screenHeight + height.
    public func topEdge(at t: TimeInterval) -> Double {
        return speed * (t - startTime)
    }

    /// Bottom edge = top edge − height; reaches screenHeight at `endTime`.
    public func bottomEdge(at t: TimeInterval) -> Double {
        return topEdge(at: t) - height
    }
}

/// Lane allocator. A new item may use a lane only if, for the whole time both are
/// on screen, its top edge stays at least `gap` below the previous item's bottom
/// edge (linear motion → check t=start and t=prev.endTime). If no lane is free,
/// use the lane whose last item frees up earliest. Never re-places a key twice.
///
/// Not thread-safe: use from one queue (the main thread in the app).
public final class StreamLayoutEngine {
    public var config: StreamLayoutConfig

    private var items: [StreamPlacement] = []              // insertion order
    private var byKey: [String: StreamPlacement] = [:]
    private var lastInLane: [Int: StreamPlacement] = [:]

    static let minDuration: TimeInterval = 0.001

    public init(config: StreamLayoutConfig) {
        self.config = config
    }

    /// Items placed and not yet pruned, in placement order.
    public var active: [StreamPlacement] {
        return items
    }

    /// Places a new showing. A key that is already active returns its existing
    /// placement unchanged (the Unity version re-created comments every frame).
    @discardableResult
    public func place(key: String, height: Double, at time: TimeInterval) -> StreamPlacement {
        if let existing = byKey[key] {
            return existing
        }
        let h = (height.isFinite && height > 0) ? height : 0.0
        let duration = max(config.duration, StreamLayoutEngine.minDuration)
        let lanes = max(config.columnCount, 1)
        var candidate = StreamPlacement(key: key, lane: 0, startTime: time, height: h,
                                        speed: (config.screenHeight + h) / duration,
                                        duration: duration)

        var chosen: Int? = nil
        for lane in 0..<lanes {
            if let prev = lastInLane[lane] {
                if laneIsFree(previous: prev, new: candidate) {
                    chosen = lane
                    break
                }
            } else {
                chosen = lane
                break
            }
        }

        let lane: Int
        if let c = chosen {
            lane = c
        } else {
            // All busy: the lane whose most recent item ends earliest (tie → lowest lane).
            var bestLane = 0
            var bestEnd = Double.infinity
            for l in 0..<lanes {
                let end: Double
                if let prev = lastInLane[l] {
                    end = prev.endTime
                } else {
                    end = -Double.infinity
                }
                if end < bestEnd {
                    bestEnd = end
                    bestLane = l
                }
            }
            lane = bestLane
        }

        candidate.lane = lane
        items.append(candidate)
        byKey[key] = candidate
        lastInLane[lane] = candidate
        return candidate
    }

    /// Drops finished items (`endTime <= now`).
    public func prune(now: TimeInterval) {
        items.removeAll { $0.endTime <= now }
        var keys: [String: StreamPlacement] = [:]
        for p in items {
            keys[p.key] = p
        }
        byKey = keys
        var lanes: [Int: StreamPlacement] = [:]
        for (lane, p) in lastInLane where p.endTime > now {
            lanes[lane] = p
        }
        lastInLane = lanes
    }

    /// Can `new` follow `previous` in the same lane without ever getting closer than `gap`?
    private func laneIsFree(previous: StreamPlacement, new: StreamPlacement) -> Bool {
        let gap = config.gap
        let start = new.startTime
        if previous.endTime <= start { return true }
        // When the new item appears (its top edge is at 0).
        if previous.bottomEdge(at: start) - new.topEdge(at: start) < gap { return false }
        // When the first of the two leaves. The distance is linear in t, so if
        // both ends are fine the whole interval is fine (catches a long, fast
        // item catching up with a short, slow one).
        let tEnd = min(previous.endTime, new.endTime)
        return previous.bottomEdge(at: tEnd) - new.topEdge(at: tEnd) >= gap
    }
}

public enum VerticalText {
    /// Glyphs drawn rotated 90° in vertical text:
    /// ー − ‐ 〜 ～ ＜ ＞ （ ） ( ) < > - ~ 「 」 『 』 … ‥ ＝ =
    public static let defaultRotated: Set<Character> = Set<Character>([
        "\u{30FC}",   // ー katakana prolonged sound mark
        "\u{2212}",   // − minus sign
        "\u{2010}",   // ‐ hyphen
        "\u{301C}",   // 〜 wave dash
        "\u{FF5E}",   // ～ full-width tilde
        "\u{FF1C}",   // ＜
        "\u{FF1E}",   // ＞
        "\u{FF08}",   // （
        "\u{FF09}",   // ）
        "(", ")", "<", ">", "-", "~",
        "\u{300C}",   // 「
        "\u{300D}",   // 」
        "\u{300E}",   // 『
        "\u{300F}",   // 』
        "\u{2026}",   // …
        "\u{2025}",   // ‥
        "\u{FF1D}",   // ＝
        "=",
    ] as [Character])

    /// Split into display glyphs (grapheme clusters) with a rotate flag.
    public static func glyphs(_ s: String, rotated: Set<Character> = defaultRotated) -> [(glyph: String, rotate: Bool)] {
        var out: [(glyph: String, rotate: Bool)] = []
        out.reserveCapacity(s.count)
        for ch in s {
            out.append((glyph: String(ch), rotate: rotated.contains(ch)))
        }
        return out
    }
}
