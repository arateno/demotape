import ARCore
import ARKit
import Combine
import CoreLocation
import Foundation
import RealityKit
import UIKit
import os
import simd
import DemotapeCore

/// Why the AR / geospatial pipeline cannot work right now.
enum SessionIssue: Equatable {
    case none
    case arUnsupported
    case missingAPIKey
    case cameraDenied
    case locationDenied
    case locationReducedAccuracy
    case geospatialUnsupported
    case garSessionFailed(String)
    case arSessionFailed(String)
    case earthError(String)
}

/// Owns the `ARView`, the ARKit session and the ARCore `GARSession`.
///
/// Everything here runs on the main thread (ARKit delivers delegate callbacks
/// on the main queue when no delegate queue is set; `GARSession` is not
/// thread-safe). Per frame it only: updates ARCore, refreshes a value snapshot
/// and — rate-limited by `PerformancePolicy` — performs raycasts / sampling and
/// hands work to `DepthEngine`. `ARFrame`s are never retained.
///
/// The delegate conformances are `@preconcurrency`: ARKit (no `delegateQueue`)
/// and CLLocationManager (created on the main thread) call back on the main
/// thread, which the runtime then checks instead of the compiler rejecting the
/// main-actor-isolated witnesses.
@MainActor
final class ARSessionController: NSObject, ObservableObject,
                                 @preconcurrency ARSessionDelegate,
                                 @preconcurrency CLLocationManagerDelegate {
    private static let log = Logger(subsystem: "net.uebit.arateno.demotape", category: "ar-session")

    // MARK: Published (coarse state only — never per frame)

    @Published private(set) var issue: SessionIssue = .none
    @Published private(set) var isLocalized = false
    @Published private(set) var isInterrupted = false
    @Published private(set) var vpsUnavailable = false

    // MARK: Polled state (updated every frame, not published)

    /// Latest frame snapshot; nil while the session is paused.
    private(set) var latest: FrameSample?
    /// Latest coarse LiDAR grid (nil on devices without LiDAR).
    private(set) var lidarGrid: LiDARGrid?
    /// Number of Streetscape Geometry meshes ARCore currently reports.
    private(set) var streetscapeGeometryCount = 0

    // MARK: Controls

    let arView: ARView
    /// Thermal / power tier; drives every rate gate.
    var tier: PerformanceTier = .full
    /// Debug: render Streetscape Geometry meshes.
    var showStreetscapeMeshes = false {
        didSet {
            if !showStreetscapeMeshes { streetscapeRenderer.removeAll() }
        }
    }
    /// Debug: the depth visualization is on screen (keeps monocular depth running).
    var depthVisualizationActive = false
    /// At the `.minimal` tier monocular depth only runs while this is true.
    var monocularDepthNeeded = true
    /// Debug: the comment markers are on screen. While true the image → view mapping
    /// (`ARFrame.displayTransform`) is captured into `latest` (≤ 30 Hz).
    var commentMarkersActive = false {
        didSet {
            if !commentMarkersActive {
                markerDisplayTransform = nil
                markerViewportSize = nil
            }
        }
    }

    // MARK: Private

    private let depthEngine: DepthEngine
    private let streetscapeRenderer: StreetscapeRenderer
    private var locationManager: CLLocationManager?
    private var garSession: GARSession?
    private var gate = LocalizationGate()
    private var started = false
    private var running = false
    private var lastFailureRestart: TimeInterval = 0
    private var lastEarthState = ""

    private var centerGate = RateGate()
    private var gridGate = RateGate()
    private var lidarGate = RateGate()
    private var monoGate = RateGate()
    private var markerGate = RateGate()
    private var markerDisplayTransform: CGAffineTransform?
    private var markerViewportSize: CGSize?

    /// World-space hit points kept as scale anchors (re-projected into the frame
    /// that is sent to the depth network, so camera motion in between is harmless).
    private var streetscapeHits: [simd_float3] = []
    private var streetscapeHitsTime: TimeInterval = 0
    private var arRaycastHit: simd_float3?
    private var arRaycastHitTime: TimeInterval = 0
    private let hasSceneDepth: Bool

    // MARK: Init

    init(depthEngine: DepthEngine) {
        self.depthEngine = depthEngine
        let view = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)
        view.renderOptions = [
            .disableMotionBlur,
            .disableDepthOfField,
            .disableHDR,
            .disableCameraGrain,
            .disableGroundingShadows,
            .disableAREnvironmentLighting,
            .disablePersonOcclusion,
        ]
        view.environment.sceneUnderstanding.options = []
        self.arView = view
        self.streetscapeRenderer = StreetscapeRenderer(arView: view)
        self.hasSceneDepth = ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth)
        super.init()
        view.session.delegate = self
    }

    // MARK: Lifecycle

    /// Starts ARKit and the location-permission flow (idempotent).
    func start() {
        guard !started else {
            resume()
            return
        }
        guard ARWorldTrackingConfiguration.isSupported else {
            issue = .arUnsupported
            return
        }
        started = true
        runSession(options: [])

        // Assigning the delegate makes `locationManagerDidChangeAuthorization(_:)`
        // fire asynchronously on the main thread; the GARSession is created once
        // location permission (full accuracy) is granted.
        let manager = CLLocationManager()
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.delegate = self
        locationManager = manager
    }

    func pause() {
        guard started, running else { return }
        running = false
        arView.session.pause()
        latest = nil
        lidarGrid = nil
        clearAnchorHits()
        gate.reset()
        setLocalized(false)
    }

    func resume() {
        guard started, !running else { return }
        runSession(options: [])
    }

    /// Manual re-localization ("ホ"): restart world tracking from scratch.
    func relocalize() {
        guard started else { return }
        gate.reset()
        setLocalized(false)
        clearAnchorHits()
        lidarGrid = nil
        streetscapeRenderer.removeAll()
        depthEngine.reset()
        runSession(options: [.resetTracking, .removeExistingAnchors])
    }

    private func makeConfiguration() -> ARWorldTrackingConfiguration {
        let configuration = ARWorldTrackingConfiguration()
        configuration.worldAlignment = .gravity
        configuration.planeDetection = [.horizontal, .vertical]
        configuration.environmentTexturing = .none
        var semantics: ARConfiguration.FrameSemantics = []
        if ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) {
            semantics.insert(.sceneDepth)
        }
        if ARWorldTrackingConfiguration.supportsFrameSemantics(.smoothedSceneDepth) {
            semantics.insert(.smoothedSceneDepth)
        }
        configuration.frameSemantics = semantics
        return configuration
    }

    private func runSession(options: ARSession.RunOptions) {
        running = true
        isInterrupted = false
        if case .arSessionFailed = issue { issue = .none }
        arView.session.run(makeConfiguration(), options: options)
    }

    private func clearAnchorHits() {
        streetscapeHits.removeAll(keepingCapacity: true)
        streetscapeHitsTime = 0
        arRaycastHit = nil
        arRaycastHitTime = 0
    }

    private func setLocalized(_ value: Bool) {
        if isLocalized != value { isLocalized = value }
    }

    private func setIssue(_ value: SessionIssue) {
        if issue != value { issue = value }
    }

    // MARK: Location permission (ARCore does not prompt by itself)

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        switch manager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse:
            if manager.accuracyAuthorization != .fullAccuracy {
                setIssue(.locationReducedAccuracy)
                return
            }
            if issue == .locationDenied || issue == .locationReducedAccuracy {
                setIssue(.none)
            }
            setupGARSession()
            // One device location fix, only to check VPS availability.
            manager.requestLocation()
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        default:
            setIssue(.locationDenied)
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last, let garSession = garSession else { return }
        garSession.checkVPSAvailability(coordinate: location.coordinate) { [weak self] availability in
            let unavailable = (availability != .available)
            DispatchQueue.main.async { [weak self] in
                self?.applyVPSAvailability(unavailable: unavailable)
            }
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Self.log.debug("location manager failed: \(error.localizedDescription, privacy: .public)")
    }

    private func applyVPSAvailability(unavailable: Bool) {
        if vpsUnavailable != unavailable { vpsUnavailable = unavailable }
    }

    private func setupGARSession() {
        guard garSession == nil else { return }
        let apiKey = AppConfig.arcoreAPIKey
        guard !apiKey.isEmpty else {
            setIssue(.missingAPIKey)
            return
        }

        let session: GARSession
        do {
            session = try GARSession(apiKey: apiKey, bundleIdentifier: nil)
        } catch let error as NSError {
            setIssue(.garSessionFailed("code \(error.code)"))
            return
        }

        if !session.isGeospatialModeSupported(.enabled) {
            setIssue(.geospatialUnsupported)
            return
        }

        let configuration = GARSessionConfiguration()
        configuration.geospatialMode = .enabled
        configuration.streetscapeGeometryMode = .enabled
        var error: NSError?
        session.setConfiguration(configuration, error: &error)
        if let error = error {
            setIssue(.garSessionFailed("code \(error.code)"))
            return
        }
        garSession = session
    }

    // MARK: ARSessionDelegate

    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        guard running else { return }
        let now = frame.timestamp
        let camera = frame.camera
        let cameraTransform = camera.transform

        // 1. ARCore (must see every frame). All GARSession calls below stay on this
        //    (main) thread, the one that called `update(_:)`.
        let gar = garSession
        var garFrame: GARFrame?
        if let gar = gar {
            garFrame = try? gar.update(frame)
        }

        // 2. Geospatial pose + localization gate.
        var pose: GeoCameraPose?
        var earthTracking = false
        var earthState = gar == nil ? "未初期化" : "---"
        if let earth = garFrame?.earth {
            earthState = Self.describe(earth.earthState)
            if earth.earthState != .enabled {
                setIssue(.earthError(earthState))
            } else if case .earthError = issue {
                setIssue(.none)
            }
            if earth.trackingState == .tracking, let cameraGeo = earth.cameraGeospatialTransform {
                earthTracking = true
                // Position + orientation come from converting ARKit's *own* camera
                // transform (sensor landscape-right camera frame: +X right, +Y up,
                // +Z back — the frame `CameraIntrinsics` and contract §3 use), so the
                // resulting `eastUpSouthQTarget` provably maps that frame to EUS. The
                // camera axes behind `cameraGeospatialTransform` (sensor vs display
                // orientation) are not documented, and a 90° roll error there would
                // break `CameraIntrinsics.project` and every occlusion lookup.
                // Accuracies are taken from `cameraGeospatialTransform`; it is also
                // the fallback if the conversion throws.
                let converted = try? gar?.geospatialTransform(transform: cameraTransform)
                let source = converted ?? cameraGeo
                let q = source.eastUpSouthQTarget   // simd_quatf: imag = (x, y, z), real = w
                pose = GeoCameraPose(
                    coordinate: GeoCoordinate(latitude: source.coordinate.latitude,
                                              longitude: source.coordinate.longitude,
                                              altitude: source.altitude),
                    eastUpSouthFromCamera: Quat(x: Double(q.imag.x), y: Double(q.imag.y),
                                                z: Double(q.imag.z), w: Double(q.real)),
                    horizontalAccuracy: cameraGeo.horizontalAccuracy,
                    verticalAccuracy: cameraGeo.verticalAccuracy,
                    yawAccuracyDegrees: cameraGeo.orientationYawAccuracy)
            }
        }
        let localized = gate.update(
            horizontalAccuracy: pose?.horizontalAccuracy ?? Double.greatestFiniteMagnitude,
            yawAccuracyDegrees: pose?.yawAccuracyDegrees ?? Double.greatestFiniteMagnitude,
            tracking: earthTracking)
        setLocalized(localized)

        // 3. Value snapshot.
        let resolution = camera.imageResolution
        let k = camera.intrinsics
        let intrinsics = CameraIntrinsics(fx: Double(k[0][0]), fy: Double(k[1][1]),
                                          cx: Double(k[2][0]), cy: Double(k[2][1]),
                                          width: Double(resolution.width),
                                          height: Double(resolution.height))
        var arTrackingNormal = false
        if case .normal = camera.trackingState { arTrackingNormal = true }
        if commentMarkersActive {
            // The mapping only changes with the viewport, so refreshing it at ≤ 30 Hz
            // and carrying the last value in between is exact.
            if markerGate.shouldRun(now: now, interval: 0.03) || markerDisplayTransform == nil {
                let viewport = arView.bounds.size
                if viewport.width > 1, viewport.height > 1 {
                    markerDisplayTransform = frame.displayTransform(for: .portrait,
                                                                    viewportSize: viewport)
                    markerViewportSize = viewport
                } else {
                    markerDisplayTransform = nil
                    markerViewportSize = nil
                }
            }
        }
        latest = FrameSample(timestamp: now,
                             cameraTransform: cameraTransform,
                             intrinsics: intrinsics,
                             arTrackingNormal: arTrackingNormal,
                             earthTracking: earthTracking,
                             earthState: earthState,
                             geoPose: pose,
                             isLocalized: localized,
                             displayTransform: markerDisplayTransform,
                             viewportSize: markerViewportSize)

        // 4. Rate-limited jobs.
        let tier = self.tier
        let depthData: ARDepthData? = hasSceneDepth ? (frame.smoothedSceneDepth ?? frame.sceneDepth) : nil

        if let depthData = depthData,
           lidarGate.shouldRun(now: now, interval: PerformancePolicy.interval(.lidarSample, tier: tier)) {
            lidarGrid = LiDARSampler.sampleGrid(depthData,
                                                columns: AppConfig.lidarGridColumns,
                                                rows: AppConfig.lidarGridRows,
                                                timestamp: now)
        }

        if arTrackingNormal,
           centerGate.shouldRun(now: now, interval: PerformancePolicy.interval(.centerDepth, tier: tier)) {
            measureCenter(session: session, depthData: depthData, cameraTransform: cameraTransform,
                          intrinsics: intrinsics, pose: pose, earthTracking: earthTracking, now: now)
        }

        if gridGate.shouldRun(now: now, interval: PerformancePolicy.interval(.streetscapeGrid, tier: tier)) {
            let geometries = garFrame?.streetscapeGeometries
            streetscapeGeometryCount = geometries?.count ?? 0
            if earthTracking, arTrackingNormal, streetscapeGeometryCount > 0 {
                raycastStreetscapeGrid(cameraTransform: cameraTransform, intrinsics: intrinsics, now: now)
            }
            if showStreetscapeMeshes {
                streetscapeRenderer.update(localized ? geometries : nil)
            }
        }

        // Monocular depth: only when it is useful (localized, or the debug view is
        // open), only when the engine is idle, and throttled by the thermal tier.
        let monoWanted = (localized || depthVisualizationActive)
            && (tier != .minimal || monocularDepthNeeded || depthVisualizationActive)
        if monoWanted, arTrackingNormal, depthEngine.canAcceptMonoFrame,
           monoGate.shouldRun(now: now, interval: PerformancePolicy.interval(.monocularDepth, tier: tier)) {
            let anchors = buildAnchors(frame: frame, depthData: depthData, intrinsics: intrinsics,
                                       pose: pose, now: now)
            let job = MonoJob(timestamp: now, intrinsics: intrinsics, anchors: anchors)
            // Only the pixel buffer crosses to the depth queue — never the ARFrame.
            depthEngine.submitMono(pixelBuffer: frame.capturedImage, job: job)
        }
    }

    func session(_ session: ARSession, didFailWithError error: Error) {
        let nsError = error as NSError
        Self.log.error("ARSession failed: \(nsError.localizedDescription, privacy: .public)")
        if nsError.domain == ARErrorDomain, nsError.code == ARError.Code.cameraUnauthorized.rawValue {
            running = false
            setIssue(.cameraDenied)
            return
        }
        setIssue(.arSessionFailed(nsError.localizedDescription))
        running = false
        latest = nil
        gate.reset()
        setLocalized(false)

        // Try to recover once in a while (sensor hiccups, world tracking failure).
        let uptime = ProcessInfo.processInfo.systemUptime
        guard uptime - lastFailureRestart > 5 else { return }
        lastFailureRestart = uptime
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.restartAfterFailure()
        }
    }

    private func restartAfterFailure() {
        guard started, !running else { return }
        if UIApplication.shared.applicationState == .background { return }
        runSession(options: [.resetTracking, .removeExistingAnchors])
    }

    func sessionWasInterrupted(_ session: ARSession) {
        isInterrupted = true
        gate.reset()
        setLocalized(false)
        clearAnchorHits()
    }

    func sessionInterruptionEnded(_ session: ARSession) {
        isInterrupted = false
    }

    // MARK: Center measurements

    /// World-space unit direction of the ray through a normalized sensor-image point.
    private func worldDirection(through point: DemotapeCore.NormalizedPoint, intrinsics: CameraIntrinsics,
                                cameraTransform: simd_float4x4) -> simd_float3 {
        let d = intrinsics.rayDirection(through: point)
        let world = cameraTransform * simd_float4(Float(d.x), Float(d.y), Float(d.z), 0)
        return simd_normalize(simd_float3(world.x, world.y, world.z))
    }

    private func measureCenter(session: ARSession, depthData: ARDepthData?,
                               cameraTransform: simd_float4x4, intrinsics: CameraIntrinsics,
                               pose: GeoCameraPose?, earthTracking: Bool, now: TimeInterval) {
        let origin = simd_float3(cameraTransform.columns.3.x, cameraTransform.columns.3.y,
                                 cameraTransform.columns.3.z)
        let direction = worldDirection(through: .center, intrinsics: intrinsics,
                                       cameraTransform: cameraTransform)
        let centerRangePerDepth = intrinsics.rangePerDepth(at: .center)

        var measurements = CenterMeasurements(timestamp: now, intrinsics: intrinsics)
        measurements.geoHorizontalAccuracy = pose?.horizontalAccuracy

        // LiDAR (z-depth → range).
        if let depthData = depthData, let z = LiDARSampler.centerDepth(depthData) {
            measurements.lidar = z * centerRangePerDepth
        }

        // ARKit raycast against estimated planes.
        let query = ARRaycastQuery(origin: origin, direction: direction,
                                   allowing: .estimatedPlane, alignment: .any)
        if let hit = session.raycast(query).first {
            let p = hit.worldTransform.columns.3
            let point = simd_float3(p.x, p.y, p.z)
            let range = Double(simd_distance(origin, point))
            if range.isFinite, range > 0 {
                measurements.arRaycast = range
                arRaycastHit = point
                arRaycastHitTime = now
            }
        }

        // ARCore Streetscape Geometry (buildings / terrain from VPS).
        if earthTracking, let range = streetscapeRange(origin: origin, direction: direction)?.range {
            measurements.streetscape = range
        }

        depthEngine.submitCenter(measurements)
    }

    /// Nearest Streetscape Geometry hit along a ray (main thread only).
    private func streetscapeRange(origin: simd_float3, direction: simd_float3)
        -> (range: Double, point: simd_float3)? {
        guard let garSession = garSession else { return nil }
        guard let results = try? garSession.raycastStreetscapeGeometry(origin: origin,
                                                                       direction: direction) else {
            return nil
        }
        var best: (range: Double, point: simd_float3)?
        for result in results {
            let p = result.worldTransform.columns.3
            let point = simd_float3(p.x, p.y, p.z)
            let range = Double(simd_distance(origin, point))
            guard range.isFinite, range > 0 else { continue }
            if let current = best, current.range <= range { continue }
            best = (range: range, point: point)
        }
        return best
    }

    private func raycastStreetscapeGrid(cameraTransform: simd_float4x4, intrinsics: CameraIntrinsics,
                                        now: TimeInterval) {
        let origin = simd_float3(cameraTransform.columns.3.x, cameraTransform.columns.3.y,
                                 cameraTransform.columns.3.z)
        let columns = AppConfig.streetscapeGridColumns
        let rows = AppConfig.streetscapeGridRows
        streetscapeHits.removeAll(keepingCapacity: true)
        for row in 0..<rows {
            for column in 0..<columns {
                let point = DemotapeCore.NormalizedPoint(u: (Double(column) + 0.5) / Double(columns),
                                            v: (Double(row) + 0.5) / Double(rows))
                let direction = worldDirection(through: point, intrinsics: intrinsics,
                                               cameraTransform: cameraTransform)
                if let hit = streetscapeRange(origin: origin, direction: direction) {
                    streetscapeHits.append(hit.point)
                }
            }
        }
        streetscapeHitsTime = now
    }

    // MARK: Scale anchors for the monocular network

    /// Metric anchors expressed in the frame that is about to be sent to the
    /// depth network: (normalized image point, z-depth, weight).
    private func buildAnchors(frame: ARFrame, depthData: ARDepthData?, intrinsics: CameraIntrinsics,
                              pose: GeoCameraPose?, now: TimeInterval) -> [DepthAnchor] {
        var anchors: [DepthAnchor] = []
        anchors.reserveCapacity(AppConfig.maxFeaturePointAnchors + 256)
        let camera = frame.camera
        let viewMatrix = camera.transform.inverse   // world → camera
        let resolution = camera.imageResolution

        // LiDAR grid from this very frame.
        if let depthData = depthData,
           let grid = LiDARSampler.sampleGrid(depthData,
                                              columns: AppConfig.lidarGridColumns,
                                              rows: AppConfig.lidarGridRows,
                                              timestamp: now) {
            for row in 0..<grid.rows {
                for column in 0..<grid.columns {
                    let index = row * grid.columns + column
                    let z = grid.depths[index]
                    guard z.isFinite, z > 0 else { continue }
                    let weight = grid.confidences[index] >= 2 ? 1.0 : 0.5
                    anchors.append(DepthAnchor(point: grid.point(column: column, row: row),
                                               metricDepth: Double(z), weight: weight, kind: .lidar))
                }
            }
        }

        // ARKit raw feature points (VIO triangulation; sparse but long range). Tagged
        // `.featurePoint`: unlike plane raycasts / LiDAR they see the textured scene
        // *behind* clean glass, so they count as glass-independent evidence (§4.9).
        if let points = frame.rawFeaturePoints?.points, !points.isEmpty,
           resolution.width > 0, resolution.height > 0 {
            let limit = AppConfig.maxFeaturePointAnchors
            let step = max(1, (points.count + limit - 1) / limit)
            let valid = DepthNoiseModel.validRange(kind: .featurePoint)
            var index = 0
            while index < points.count {
                let p = points[index]
                index += step
                let pc = viewMatrix * simd_float4(p.x, p.y, p.z, 1)
                let z = Double(-pc.z)
                guard z.isFinite, valid.contains(z) else { continue }
                let projected = camera.projectPoint(p, orientation: .landscapeRight,
                                                    viewportSize: resolution)
                let point = DemotapeCore.NormalizedPoint(u: Double(projected.x / resolution.width),
                                            v: Double(projected.y / resolution.height))
                guard point.isInsideImage else { continue }
                anchors.append(DepthAnchor(point: point, metricDepth: z,
                                           weight: AppConfig.featurePointAnchorWeight,
                                           kind: .featurePoint))
            }
        }

        // Streetscape grid hits (world points re-projected into this frame).
        if now - streetscapeHitsTime <= AppConfig.anchorHitMaxAge {
            for hit in streetscapeHits {
                if let anchor = Self.anchor(worldPoint: hit, viewMatrix: viewMatrix,
                                            intrinsics: intrinsics, kind: .streetscape,
                                            geoHorizontalAccuracy: pose?.horizontalAccuracy) {
                    anchors.append(anchor)
                }
            }
        }

        // ARKit center raycast hit (estimated plane — glass-sensitive, stays `.arRaycast`).
        if let hit = arRaycastHit, now - arRaycastHitTime <= AppConfig.anchorHitMaxAge,
           let anchor = Self.anchor(worldPoint: hit, viewMatrix: viewMatrix, intrinsics: intrinsics,
                                    kind: .arRaycast, geoHorizontalAccuracy: nil) {
            anchors.append(anchor)
        }

        return anchors
    }

    /// World point → anchor in the current camera image; weight derived from the
    /// source's noise model (relative error → confidence).
    private static func anchor(worldPoint: simd_float3, viewMatrix: simd_float4x4,
                               intrinsics: CameraIntrinsics, kind: DepthSourceKind,
                               geoHorizontalAccuracy: Double?) -> DepthAnchor? {
        let pc = viewMatrix * simd_float4(worldPoint.x, worldPoint.y, worldPoint.z, 1)
        let cameraPoint = Vec3(Double(pc.x), Double(pc.y), Double(pc.z))
        let z = -cameraPoint.z
        guard z.isFinite, z > 0.1,
              let point = intrinsics.project(cameraPoint), point.isInsideImage else { return nil }
        let range = cameraPoint.length
        guard DepthNoiseModel.validRange(kind: kind).contains(range) else { return nil }
        let sigma = DepthNoiseModel.sigma(kind: kind, range: range,
                                          geoHorizontalAccuracy: geoHorizontalAccuracy,
                                          fitRelativeError: nil)
        let relativeError = sigma / max(range, 0.1)
        let weight = min(0.9, max(0.1, 1.0 - 2.0 * relativeError))
        return DepthAnchor(point: point, metricDepth: z, weight: weight, kind: kind)
    }

    // MARK: Helpers

    private static func describe(_ state: GAREarthState) -> String {
        switch state {
        case .enabled:
            return "ENABLED"
        case .errorInternal:
            return "ERROR_INTERNAL"
        case .errorNotAuthorized:
            return "ERROR_NOT_AUTHORIZED"
        case .errorResourceExhausted:
            return "ERROR_RESOURCE_EXHAUSTED"
        default:
            return "ERROR"
        }
    }
}
