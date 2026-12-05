import CoreVideo
import Foundation
import QuartzCore
import DemotapeCore

/// Depth pipeline that runs off the main thread.
///
/// * Main thread → `submitCenter(_:)` (cheap, coalesced) and `submitMono(pixelBuffer:job:)`
///   (at most one inference in flight; callers check `canAcceptMonoFrame` first).
/// * Serial queue: Core ML inference, scale alignment, center fusion.
/// * Results come back through `onSnapshot` on the main thread.
///
/// The class is deliberately not actor-isolated: the small amount of state that
/// both sides touch is guarded by `lock`, everything else is queue-confined.
final class DepthEngine {
    enum ModelState: Equatable {
        case notLoaded
        case loading
        case ready
        case unavailable
    }

    /// Called on the main thread. Set once before `start()`.
    var onSnapshot: ((DepthSnapshot) -> Void)?
    /// Called on the main thread when the model finished (or failed) loading.
    var onModelState: ((ModelState) -> Void)?

    private let queue = DispatchQueue(label: "net.uebit.arateno.demotape.depth", qos: .userInitiated)
    private let lock = NSLock()

    // Guarded by `lock`.
    private var lockedModelState: ModelState = .notLoaded
    private var monoBusy = false
    private var pendingCenter: CenterMeasurements?
    private var centerDrainScheduled = false

    // Confined to `queue`.
    private var estimator: MonocularDepthEstimator?
    private let aligner = MonocularScaleAligner()
    private var latestMap: RelativeDepthMap?
    private var latestMapTime: TimeInterval?
    private var latestMapIntrinsics: CameraIntrinsics?
    private var lastCenter: CenterMeasurements?
    private var lastInferenceMilliseconds: Double?
    // Glass handling (§4.9), also confined to `queue`.
    private let transparencyConfig = TransparencyConfig()
    private var transparencyDetector = TransparencyDetector()
    /// Anchors of the last monocular job (image points are in that job's frame).
    private var latestAnchors: [DepthAnchor] = []
    private var latestAnchorsTime: TimeInterval?
    private var latestAnchorsIntrinsics: CameraIntrinsics?
    /// Fit of `latestMap` from glass-independent anchors only (nil when unusable).
    private var independentFit: ScaleFit?
    private var rejectedGlassAnchors = 0

    // MARK: - Main-thread API

    var modelState: ModelState {
        lock.lock()
        defer { lock.unlock() }
        return lockedModelState
    }

    /// True when a new camera image would be processed right away.
    var canAcceptMonoFrame: Bool {
        lock.lock()
        defer { lock.unlock() }
        return lockedModelState == .ready && !monoBusy
    }

    /// Loads the Core ML model in the background (takes a few seconds on first launch).
    func start() {
        lock.lock()
        let shouldLoad = lockedModelState == .notLoaded
        if shouldLoad { lockedModelState = .loading }
        lock.unlock()
        guard shouldLoad else { return }

        queue.async { [weak self] in
            let estimator = MonocularDepthEstimator()
            guard let self = self else { return }
            self.estimator = estimator
            let state: ModelState = (estimator == nil) ? .unavailable : .ready
            self.lock.lock()
            self.lockedModelState = state
            self.lock.unlock()
            DispatchQueue.main.async { [weak self] in
                self?.onModelState?(state)
            }
        }
    }

    /// Latest center measurements; only the newest pending one is processed.
    func submitCenter(_ measurements: CenterMeasurements) {
        lock.lock()
        pendingCenter = measurements
        let schedule = !centerDrainScheduled
        if schedule { centerDrainScheduled = true }
        lock.unlock()
        guard schedule else { return }

        queue.async { [weak self] in
            guard let self = self else { return }
            self.lock.lock()
            let next = self.pendingCenter
            self.pendingCenter = nil
            self.centerDrainScheduled = false
            self.lock.unlock()
            guard let center = next else { return }
            self.lastCenter = center
            self.publish(timestamp: center.timestamp)
        }
    }

    /// Starts one inference unless one is already running. The pixel buffer is
    /// the only camera resource retained, and only until the inference ends.
    @discardableResult
    func submitMono(pixelBuffer: CVPixelBuffer, job: MonoJob) -> Bool {
        lock.lock()
        let accepted = lockedModelState == .ready && !monoBusy
        if accepted { monoBusy = true }
        lock.unlock()
        guard accepted else { return false }

        queue.async { [weak self] in
            guard let self = self else { return }
            self.runMono(pixelBuffer: pixelBuffer, job: job)
            self.lock.lock()
            self.monoBusy = false
            self.lock.unlock()
        }
        return true
    }

    /// Forget the scale fit and the current map (after a tracking reset).
    func reset() {
        queue.async { [weak self] in
            guard let self = self else { return }
            self.aligner.reset()
            self.latestMap = nil
            self.latestMapTime = nil
            self.latestMapIntrinsics = nil
            self.lastCenter = nil
            self.latestAnchors = []
            self.latestAnchorsTime = nil
            self.latestAnchorsIntrinsics = nil
            self.independentFit = nil
            self.rejectedGlassAnchors = 0
            self.transparencyDetector.reset()
        }
    }

    // MARK: - Queue

    private func runMono(pixelBuffer: CVPixelBuffer, job: MonoJob) {
        guard let estimator = estimator else { return }
        let started = CACurrentMediaTime()
        guard let map = estimator.estimate(pixelBuffer: pixelBuffer) else { return }
        lastInferenceMilliseconds = (CACurrentMediaTime() - started) * 1000

        latestMap = map
        latestMapTime = job.timestamp
        latestMapIntrinsics = job.intrinsics
        latestAnchors = job.anchors
        latestAnchorsTime = job.timestamp
        latestAnchorsIntrinsics = job.intrinsics
        // A fit belongs to the map it was made on (the network output has no stable
        // scale between inferences), so the previous independent fit is dropped.
        independentFit = nil
        rejectedGlassAnchors = 0
        if !job.anchors.isEmpty {
            // 1. Fit from evidence glass cannot fool (feature points, Streetscape).
            let independent = job.anchors.filter { TransparencyRule.independentKinds.contains($0.kind) }
            var indep = aligner.fit(map: map, anchors: independent)
            if let fit = indep, !(fit.relativeRMSE <= aligner.maxAcceptableRelativeRMSE) {
                // Too poor to overrule LiDAR / plane hits (also catches NaN).
                indep = nil
            }
            // 2. Drop LiDAR / plane anchors that it says sit on glass, then fit as usual.
            let (kept, rejected) = TransparencyRule.filterAnchors(job.anchors, map: map,
                                                                 independentFit: indep,
                                                                 config: transparencyConfig)
            aligner.update(map: map, anchors: kept)
            independentFit = indep
            rejectedGlassAnchors = rejected
        }
        publish(timestamp: job.timestamp)
    }

    private func publish(timestamp: TimeInterval) {
        var snapshot = DepthSnapshot(timestamp: timestamp)
        snapshot.scaleFit = aligner.current
        snapshot.relativeMap = latestMap
        snapshot.mapTimestamp = latestMapTime
        snapshot.lastInferenceMilliseconds = lastInferenceMilliseconds

        // Ignore center measurements that are much older than this publication
        // (e.g. the session was paused in between).
        let center = lastCenter.flatMap { abs(timestamp - $0.timestamp) <= 1.0 ? $0 : nil }
        let intrinsics = center?.intrinsics ?? latestMapIntrinsics
        let horizontalAccuracy = center?.geoHorizontalAccuracy
        // Monocular center range from the aligned map (only while the map is fresh):
        // once from the smoothed fit, once from the glass-independent fit.
        var smoothedMono: Double?
        var independentMono: Double?
        if let map = latestMap, let mapTime = latestMapTime, let intrinsics = intrinsics,
           abs(timestamp - mapTime) <= AppConfig.monoMapMaxAge {
            let k = intrinsics.rangePerDepth(at: .center)
            if let z = aligner.metricDepth(map: map, at: .center) {
                smoothedMono = z * k
            }
            if let fit = independentFit, let r = map.sample(.center),
               let z = fit.metricDepth(relative: Double(r)) {
                independentMono = z * k
            }
        }

        // ARKit feature points around the image center (from the last monocular job).
        var featureRange: Double?
        if let anchorsTime = latestAnchorsTime, let anchorIntrinsics = latestAnchorsIntrinsics,
           abs(timestamp - anchorsTime) <= AppConfig.monoMapMaxAge {
            featureRange = TransparencyRule.centerFeatureRange(anchors: latestAnchors,
                                                               intrinsics: anchorIntrinsics,
                                                               config: transparencyConfig)
        }

        func measurement(_ kind: DepthSourceKind, _ range: Double?,
                         fitError: Double? = nil) -> DepthMeasurement? {
            guard let range = range, range.isFinite, range > 0,
                  DepthNoiseModel.validRange(kind: kind).contains(range) else { return nil }
            let sigma = DepthNoiseModel.sigma(kind: kind, range: range,
                                              geoHorizontalAccuracy: horizontalAccuracy,
                                              fitRelativeError: fitError)
            return DepthMeasurement(kind: kind, range: range, sigma: sigma)
        }
        let lidar = measurement(.lidar, center?.lidar)
        let arRaycast = measurement(.arRaycast, center?.arRaycast)
        let streetscape = measurement(.streetscape, center?.streetscape)
        let feature = measurement(.featurePoint, featureRange)
        let smoothedMonoMeasurement = measurement(.monocular, smoothedMono,
                                                  fitError: aligner.current?.relativeRMSE)
        let independentMonoMeasurement = measurement(.monocular, independentMono,
                                                     fitError: independentFit?.relativeRMSE)
        let metric: [DepthMeasurement] = [lidar, arRaycast, streetscape, feature].compactMap { $0 }

        // Glass check: LiDAR / plane raycast (near) against evidence glass cannot
        // fool (far). The monocular vote comes from the independent fit; the smoothed
        // fit is only a fallback while there is none.
        var evidence = metric
        if let mono = independentMonoMeasurement ?? smoothedMonoMeasurement {
            evidence.append(mono)
        }
        let verdict = transparencyDetector.update(measurements: evidence, now: timestamp)

        // Fusion: behind glass, LiDAR / plane hits are dropped and the image depth
        // (independent fit first) takes over; otherwise the smoothed fit is steadier.
        let mono = verdict.isTransparent
            ? (independentMonoMeasurement ?? smoothedMonoMeasurement)
            : (smoothedMonoMeasurement ?? independentMonoMeasurement)
        var fusionInput = metric
        if let mono = mono {
            fusionInput.append(mono)
        }
        if verdict.isTransparent {
            fusionInput.removeAll { TransparencyRule.glassSensitiveKinds.contains($0.kind) }
        }

        snapshot.lidar = lidar?.range
        snapshot.arRaycast = arRaycast?.range
        snapshot.streetscape = streetscape?.range
        snapshot.featurePoint = feature?.range
        snapshot.monocular = mono?.range
        snapshot.transparency = verdict
        snapshot.rejectedGlassAnchors = rejectedGlassAnchors
        snapshot.fused = DepthFusion.fuse(fusionInput)

        let result = snapshot
        DispatchQueue.main.async { [weak self] in
            self?.onSnapshot?(result)
        }
    }
}
