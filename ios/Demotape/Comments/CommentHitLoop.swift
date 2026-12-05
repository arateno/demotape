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
    private let transparencyConfig = TransparencyConfig()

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
        let results = detect(comments: comments, sample: sample, pose: pose,
                             depth: depth, lidarGrid: lidarGrid)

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

    /// Pure HIT evaluation (one result per comment, same order) without touching the
    /// scheduler or `lastResults`. Also used by the debug comment markers so they show
    /// exactly where — and how — the HIT logic sees each comment.
    func detect(comments: [Comment], sample: FrameSample, pose: GeoCameraPose,
                depth: DepthSnapshot?, lidarGrid: LiDARGrid?) -> [HitResult] {
        guard !comments.isEmpty else { return [] }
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

        // Glass in front of the camera (§4.9): LiDAR measures the pane, not the scene.
        let config = transparencyConfig
        var behindGlass = false
        if let depth = depth, abs(frameTime - depth.timestamp) <= 1.0 {
            behindGlass = depth.transparency?.isTransparent == true
        }

        // Metric range of the scene at an image point: LiDAR when it has a valid
        // (close) reading there, otherwise the scale-aligned monocular map. LiDAR is
        // skipped while the center verdict says "glass", and overruled per pixel when
        // the image depth is far behind it.
        let sceneRange: (NormalizedPoint) -> Double? = { point in
            let monoZ = depth?.monocularDepth(at: point, time: frameTime)
            if !behindGlass, let grid = freshGrid, let lidarZ = grid.depth(at: point),
               lidarValid.contains(lidarZ) {
                if let monoZ = monoZ,
                   TransparencyRule.isTransparentHit(near: lidarZ, far: monoZ, config: config) {
                    return monoZ * intrinsics.rangePerDepth(at: point)
                }
                return lidarZ * intrinsics.rangePerDepth(at: point)
            }
            if let monoZ = monoZ {
                return monoZ * intrinsics.rangePerDepth(at: point)
            }
            return nil
        }

        return detector.evaluate(comments: comments, camera: pose, intrinsics: intrinsics,
                                 centerRange: centerRange, sceneRange: sceneRange)
    }
}
