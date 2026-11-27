import Foundation
import DemotapeCore

/// Periodic HIT evaluation: which nearby comments' projection points are in
/// view and not hidden behind nearer geometry → which ones start streaming now.
///
/// Driven by `AppModel` at the `hitTest` rate; holds no timers itself.
@MainActor
final class CommentHitLoop {
    private let detector: HitDetector
    private var scheduler: HitScheduler

    /// Result of the latest evaluation per commentId (for the debug list).
    private(set) var lastResults: [String: HitResult] = [:]

    init(config: HitConfig = HitConfig()) {
        detector = HitDetector(config: config)
        scheduler = HitScheduler(rehitInterval: config.rehitInterval)
    }

    func lastShown(_ id: String) -> Date? {
        scheduler.lastShown(id)
    }

    /// Clears per-evaluation state (e.g. when localization is lost). The re-hit
    /// cooldowns are kept so comments do not replay immediately afterwards.
    func clearResults() {
        if !lastResults.isEmpty { lastResults.removeAll() }
    }

    /// Evaluates all comments against the current camera and returns the ones
    /// that should start streaming now (in detector order).
    func evaluate(comments: [Comment], sample: FrameSample, pose: GeoCameraPose,
                  depth: DepthSnapshot?, lidarGrid: LiDARGrid?, now: Date) -> [Comment] {
        guard !comments.isEmpty else {
            clearResults()
            return []
        }
        let intrinsics = sample.intrinsics
        let frameTime = sample.timestamp

        // Only trust a fused center range that belongs to (roughly) this view.
        var centerRange: Double?
        if let depth = depth, abs(frameTime - depth.timestamp) <= 1.0 {
            centerRange = depth.fused?.range
        }

        let lidarValid = DepthNoiseModel.validRange(kind: .lidar)
        let freshGrid: LiDARGrid? = {
            guard let grid = lidarGrid,
                  abs(frameTime - grid.timestamp) <= AppConfig.lidarGridMaxAge else { return nil }
            return grid
        }()

        // Metric range of the scene at an image point: LiDAR when it has a valid
        // (close) reading there, otherwise the scale-aligned monocular map.
        let sceneRange: (NormalizedPoint) -> Double? = { point in
            if let grid = freshGrid, let z = grid.depth(at: point), lidarValid.contains(z) {
                return z * intrinsics.rangePerDepth(at: point)
            }
            if let z = depth?.monocularDepth(at: point, time: frameTime) {
                return z * intrinsics.rangePerDepth(at: point)
            }
            return nil
        }

        let results = detector.evaluate(comments: comments, camera: pose, intrinsics: intrinsics,
                                        centerRange: centerRange, sceneRange: sceneRange)

        var byID: [String: HitResult] = [:]
        byID.reserveCapacity(results.count)
        for result in results {
            byID[result.commentID] = result
        }
        lastResults = byID

        var known = Set<String>()
        known.reserveCapacity(comments.count)
        for comment in comments {
            known.insert(comment.id)
        }
        let ids = scheduler.update(results: results, knownIDs: known, now: now)
        guard !ids.isEmpty else { return [] }

        var lookup: [String: Comment] = [:]
        for comment in comments {
            lookup[comment.id] = comment
        }
        return ids.compactMap { lookup[$0] }
    }
}
