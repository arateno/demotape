import Combine
import Foundation
import SwiftUI
import UIKit
import DemotapeCore

/// Debug overlay state, cycled by the "デ" button.
enum DebugMode: Equatable {
    case hidden
    case info
    case depth

    var next: DebugMode {
        switch self {
        case .hidden: return .info
        case .info: return .depth
        case .depth: return .hidden
        }
    }
}

/// One line of the debug comment list.
struct CommentRow: Identifiable, Equatable {
    var id: String
    var text: String
    var isHit: Bool
    var distance: Double?
    var lastShown: Date?
}

/// Wires the AR session, depth engine, comment repository, HIT loop and UI state.
@MainActor
final class AppModel: ObservableObject {
    // MARK: Components

    let session: ARSessionController
    let repository: CommentRepository
    let notifications = NotificationLog()
    let stream = CommentStreamPresenter()
    /// Debug comment markers (dots where the HIT logic places each comment).
    let markers = CommentMarkerSource()
    private let depthEngine: DepthEngine
    private let hitLoop = CommentHitLoop()

    // MARK: UI state

    @Published private(set) var debugMode: DebugMode = .hidden
    @Published private(set) var debugText = ""
    @Published private(set) var commentRows: [CommentRow] = []
    @Published private(set) var commentCount = 0
    @Published private(set) var heatmap: UIImage?
    @Published private(set) var monoDepthAvailable = false

    var isOnline: Bool { repository.isOnline }

    // MARK: Private state

    private struct Draft {
        var pose: GeoCameraPose
        var range: Double?
        var source: String?
    }

    private var draft: Draft?
    private var depth: DepthSnapshot?
    private var tier: PerformanceTier = .full
    private var started = false
    private var cancellables = Set<AnyCancellable>()
    private var tickCancellable: AnyCancellable?
    private var hitGate = RateGate()
    private var debugGate = RateGate()
    private var housekeepingGate = RateGate()
    private var markerGate = RateGate()
    private var lastHeatmapTime: TimeInterval?

    // MARK: Init

    init() {
        let engine = DepthEngine()
        depthEngine = engine
        session = ARSessionController(depthEngine: engine)
        repository = CommentRepository()

        engine.onSnapshot = { [weak self] snapshot in
            self?.depth = snapshot
        }
        engine.onModelState = { [weak self] state in
            self?.handleModelState(state)
        }
        repository.onNotice = { [weak self] message in
            self?.notifications.add(message)
        }
        markers.provider = { [weak self] in
            self?.makeCommentMarkerFrame()
        }

        session.$isLocalized
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] localized in
                self?.localizationChanged(localized)
            }
            .store(in: &cancellables)

        session.$vpsUnavailable
            .removeDuplicates()
            .filter { $0 }
            .sink { [weak self] _ in
                self?.notifications.add("この場所は高精度測位（VPS）の対象外かもしれません")
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: ProcessInfo.thermalStateDidChangeNotification)
            .merge(with: NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange))
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.updateTier(announce: true)
            }
            .store(in: &cancellables)
    }

    // MARK: Lifecycle

    func start() {
        guard !started else { return }
        started = true
        UIApplication.shared.isIdleTimerDisabled = true
        updateTier(announce: false)
        depthEngine.start()
        repository.signIn()
        if !repository.isOnline {
            notifications.add("オフラインモード：Firebase未設定のためコメントは端末内のみです")
        }
        session.start()
        startTicking()
    }

    func handleScenePhase(_ phase: ScenePhase) {
        guard started else { return }
        switch phase {
        case .active:
            session.resume()
            repository.resume()
            startTicking()
        case .background:
            stopTicking()
            session.pause()
            repository.suspend()
            hitLoop.clearResults()
        default:
            break
        }
    }

    private func startTicking() {
        guard tickCancellable == nil else { return }
        // One light 20 Hz heartbeat; the actual jobs are rate-gated per thermal tier.
        tickCancellable = Timer.publish(every: 0.05, tolerance: 0.01, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                self?.tick()
            }
    }

    private func stopTicking() {
        tickCancellable?.cancel()
        tickCancellable = nil
    }

    // MARK: Heartbeat

    private func tick() {
        let now = ProcessInfo.processInfo.systemUptime
        if hitGate.shouldRun(now: now, interval: PerformancePolicy.interval(.hitTest, tier: tier)) {
            runHitTest()
        }
        if debugMode != .hidden,
           debugGate.shouldRun(now: now, interval: PerformancePolicy.interval(.debugText, tier: tier)) {
            refreshDebug()
        }
        if housekeepingGate.shouldRun(now: now, interval: 1.0) {
            housekeeping()
        }
    }

    private func runHitTest() {
        guard session.isLocalized, let sample = session.latest, sample.isLocalized,
              let pose = sample.geoPose else {
            hitLoop.clearResults()
            return
        }
        let toShow = hitLoop.evaluate(comments: repository.comments, sample: sample, pose: pose,
                                      depth: depth, lidarGrid: session.lidarGrid, now: Date())
        for comment in toShow {
            stream.show(comment)
        }
    }

    private func housekeeping() {
        if let sample = session.latest, sample.isLocalized, let pose = sample.geoPose {
            repository.updateCenter(pose.coordinate)
        }
        // At the minimal tier monocular depth only runs when something depends on it:
        // nearby comments (occlusion test) or no better center source.
        let fused = depth?.fused
        session.monocularDepthNeeded = !repository.comments.isEmpty
            || fused == nil
            || fused?.primary == .monocular
            || depth?.transparency?.isTransparent == true
        if commentCount != repository.comments.count {
            commentCount = repository.comments.count
        }
    }

    // MARK: Events

    private func localizationChanged(_ localized: Bool) {
        if localized {
            notifications.add("位置を特定しました")
        } else {
            notifications.add("位置を見失いました。周囲の建物にカメラを向けてください")
            hitLoop.clearResults()
        }
    }

    private func handleModelState(_ state: DepthEngine.ModelState) {
        monoDepthAvailable = (state == .ready)
        if state == .unavailable {
            notifications.add("深度推定モデルが未導入のため、単眼深度は無効です")
        }
    }

    private func updateTier(announce: Bool) {
        let info = ProcessInfo.processInfo
        let newTier = PerformancePolicy.tier(thermalStateRaw: info.thermalState.rawValue,
                                             lowPowerMode: info.isLowPowerModeEnabled)
        guard newTier != tier else { return }
        let previous = tier
        tier = newTier
        session.tier = newTier
        if announce, newTier > previous {
            notifications.add(newTier == .minimal
                              ? "端末が高温のため処理を最小限にしています"
                              : "端末の負荷を下げるため処理を間引いています")
        }
    }

    // MARK: Debug overlay

    func cycleDebugMode() {
        debugMode = debugMode.next
        session.showStreetscapeMeshes = (debugMode == .depth)
        session.depthVisualizationActive = (debugMode == .depth)
        session.commentMarkersActive = (debugMode != .hidden)
        if debugMode == .hidden {
            markers.clear()
            debugText = ""
            commentRows = []
            heatmap = nil
            lastHeatmapTime = nil
        } else {
            if debugMode != .depth {
                heatmap = nil
                lastHeatmapTime = nil
            }
            refreshDebug()
        }
    }

    /// "ホ": restart tracking and localize again.
    func relocalize() {
        session.relocalize()
        hitLoop.clearResults()
        notifications.add("位置を再同期しています…")
    }

    private func refreshDebug() {
        let text = makeDebugText()
        if text != debugText { debugText = text }
        let rows = makeCommentRows()
        if rows != commentRows { commentRows = rows }

        if debugMode == .depth, let depth = depth, let map = depth.relativeMap,
           depth.mapTimestamp != lastHeatmapTime {
            lastHeatmapTime = depth.mapTimestamp
            heatmap = DepthHeatmap.image(from: map)
        }
    }

    private func makeDebugText() -> String {
        var lines: [String] = []
        lines.reserveCapacity(12)
        let sample = session.latest

        if let pose = sample?.geoPose {
            lines.append(String(format: "緯度, 経度: %.6f, %.6f",
                                pose.coordinate.latitude, pose.coordinate.longitude))
            lines.append(String(format: "高度: %.1f m（楕円体高）", pose.coordinate.altitude))
            lines.append(String(format: "方位, 仰角: %.1f°, %.1f°",
                                pose.headingDegrees, pose.elevationDegrees))
            lines.append(String(format: "推定誤差: 水平 %.1f m / 垂直 %.1f m / 方位 %.1f°",
                                pose.horizontalAccuracy, pose.verticalAccuracy,
                                pose.yawAccuracyDegrees))
        } else {
            lines.append("緯度, 経度: ---")
            lines.append("位置情報を取得中…")
        }

        let earth = sample?.earthState ?? "---"
        let localized = (sample?.isLocalized ?? false) ? "済" : "未"
        lines.append("Earth: \(earth) / 位置特定: \(localized)")
        let arKit = (sample?.arTrackingNormal ?? false) ? "正常" : "制限中"
        lines.append("ARKit: \(arKit) / Streetscape: \(session.streetscapeGeometryCount) メッシュ")

        if let fused = depth?.fused {
            lines.append(String(format: "距離（中心）: %.1f m ± %.1f [%@]",
                                fused.range, fused.sigma, Self.label(fused.primary)))
        } else {
            lines.append("距離（中心）: ---")
        }
        var parts: [String] = []
        for kind in DepthSourceKind.allCases {
            let value = depth?.range(of: kind)
            parts.append(Self.label(kind) + " " + (value.map { String(format: "%.1f", $0) } ?? "--"))
        }
        lines.append(parts.joined(separator: " / "))

        var glassLine: String
        if let verdict = depth?.transparency, verdict.isTransparent {
            let near = verdict.nearRange.map { String(format: "%.1fm", $0) } ?? "--"
            let far = verdict.farEstimate.map { String(format: "%.1fm", $0) } ?? "--"
            glassLine = "ガラス検知: \(near) → \(far)（画像深度を使用）"
        } else {
            glassLine = "ガラス検知: なし"
        }
        if let rejected = depth?.rejectedGlassAnchors, rejected > 0 {
            glassLine += " / 除外アンカー \(rejected)点"
        }
        lines.append(glassLine)

        if let fit = depth?.scaleFit {
            var line = String(format: "スケール: %@ RMSE %.0f%% (n=%ld)",
                              fit.model.rawValue, fit.relativeRMSE * 100, fit.inlierCount)
            if let ms = depth?.lastInferenceMilliseconds {
                line += String(format: " / 推論 %.0f ms", ms)
            }
            lines.append(line)
        } else {
            lines.append(monoDepthAvailable ? "スケール: 調整中" : "スケール: 単眼深度なし")
        }

        let network = repository.isOnline ? "オンライン" : "オフライン"
        lines.append("コメント: \(repository.comments.count) 件 / 負荷: \(Self.label(tier)) / \(network)")
        return lines.joined(separator: "\n")
    }

    private func makeCommentRows() -> [CommentRow] {
        var rows: [CommentRow] = []
        rows.reserveCapacity(repository.comments.count)
        for comment in repository.comments {
            let result = hitLoop.lastResults[comment.id]
            rows.append(CommentRow(id: comment.id,
                                   text: comment.text,
                                   isHit: result?.isHit ?? false,
                                   distance: result?.distance,
                                   lastShown: hitLoop.lastShown(comment.id)))
        }
        // HIT first, then most recently shown (same order as the Unity list).
        rows.sort { a, b in
            if a.isHit != b.isHit { return a.isHit }
            switch (a.lastShown, b.lastShown) {
            case let (x?, y?):
                if x != y { return x > y }
                return a.id < b.id
            case (.some, .none):
                return true
            case (.none, .some):
                return false
            case (.none, .none):
                return a.id < b.id
            }
        }
        if rows.count > AppConfig.debugCommentListLimit {
            rows.removeSubrange(AppConfig.debugCommentListLimit...)
        }
        return rows
    }

    // MARK: Debug comment markers

    /// Called by the marker overlay's display link (so only while it is on screen).
    /// Runs the same HIT evaluation as `runHitTest` on the latest frame and maps each
    /// projection point to view coordinates. nil = keep the previous frame.
    private func makeCommentMarkerFrame() -> CommentMarkerFrame? {
        guard debugMode != .hidden else { return nil }
        let now = ProcessInfo.processInfo.systemUptime
        guard markerGate.shouldRun(now: now, interval: Self.markerInterval(tier)) else { return nil }

        guard session.isLocalized, let sample = session.latest, sample.isLocalized,
              let pose = sample.geoPose, let transform = sample.displayTransform,
              let viewport = sample.viewportSize else {
            return CommentMarkerFrame()
        }
        var comments = repository.comments
        if comments.count > AppConfig.debugMarkerLimit {
            comments = Array(comments.prefix(AppConfig.debugMarkerLimit))
        }
        guard !comments.isEmpty else { return CommentMarkerFrame() }

        let results = hitLoop.detect(comments: comments, sample: sample, pose: pose,
                                     depth: depth, lidarGrid: session.lidarGrid)
        var frame = CommentMarkerFrame()
        frame.markers.reserveCapacity(results.count)
        for (index, result) in results.enumerated() {
            if index < comments.count, let point = result.imagePoint, point.isInsideImage {
                // Normalized sensor image → normalized view → points.
                let normalized = CGPoint(x: point.u, y: point.v).applying(transform)
                let position = CGPoint(x: normalized.x * viewport.width,
                                       y: normalized.y * viewport.height)
                // The portrait view crops the sensor image, so a point can be inside
                // the image and still off screen.
                if position.x >= 0, position.x <= viewport.width,
                   position.y >= 0, position.y <= viewport.height {
                    let style: CommentMarkerStyle
                    if result.isHit {
                        style = .hit
                    } else if result.occluded {
                        style = .occluded
                    } else {
                        style = .visible
                    }
                    frame.markers.append(CommentMarker(
                        position: position, style: style,
                        label: Self.markerLabel(text: comments[index].text, distance: result.distance)))
                    continue
                }
            }
            // Out of view (also behind the camera): count on the side it lies.
            if result.relativeBearingDegrees < 0 {
                frame.leftCount += 1
            } else {
                frame.rightCount += 1
            }
        }
        return frame
    }

    /// ≤ 30 Hz (the overlay's display link runs at 30 Hz), less when the device is hot.
    private static func markerInterval(_ tier: PerformanceTier) -> TimeInterval {
        switch tier {
        case .full: return 0.03
        case .reduced: return 0.066
        case .minimal: return 0.2
        }
    }

    /// "先頭8文字 12.3m"
    private static func markerLabel(text: String, distance: Double) -> String {
        var head = ""
        var count = 0
        for character in text {
            if character.isNewline { continue }
            head.append(character)
            count += 1
            if count >= AppConfig.debugMarkerLabelLength { break }
        }
        return head + String(format: " %.1fm", distance)
    }

    private static func label(_ kind: DepthSourceKind) -> String {
        switch kind {
        case .lidar: return "LiDAR"
        case .arRaycast: return "ARKit"
        case .streetscape: return "Streetscape"
        case .monocular: return "Mono"
        case .featurePoint: return "特徴点"
        }
    }

    private static func label(_ tier: PerformanceTier) -> String {
        switch tier {
        case .full: return "通常"
        case .reduced: return "軽減"
        case .minimal: return "最小"
        }
    }

    // MARK: Posting

    /// Captures pose + measured distance at the moment the text field gains focus
    /// (the user is still looking at the target then; while typing they look at
    /// the keyboard). Same behaviour as the Unity app.
    func beginDraft() {
        guard let sample = session.latest, sample.isLocalized, let pose = sample.geoPose,
              pose.coordinate.isValid else {
            draft = nil
            return
        }
        var range: Double?
        var source: String?
        if let depth = depth, abs(sample.timestamp - depth.timestamp) <= 1.0,
           let fused = depth.fused {
            range = min(fused.range, CommentSchema.maxProjectionDistance)
            source = fused.primary.rawValue
        }
        draft = Draft(pose: pose, range: range, source: source)
    }

    /// Posts the text with the captured snapshot. Returns true when the input
    /// should be cleared.
    func submitDraft(text: String) -> Bool {
        guard CommentSchema.sanitize(text: text) != nil else {
            notifications.add("コメントは1〜\(CommentSchema.maxTextLength)文字で入力してください")
            return false
        }
        if draft == nil { beginDraft() }
        guard let snapshot = draft else {
            notifications.add("位置を特定できていないため投稿できません")
            return false
        }
        let id = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        guard let comment = CommentSchema.make(text: text, pose: snapshot.pose,
                                               projectionDistance: snapshot.range,
                                               depthSource: snapshot.source,
                                               userId: repository.userId,
                                               now: Date(), id: id) else {
            notifications.add("コメントを作成できませんでした")
            return false
        }
        draft = nil
        repository.post(comment) { [weak self] succeeded in
            self?.notifications.add(succeeded ? "コメントを投稿しました" : "コメントの投稿に失敗しました")
        }
        return true
    }
}
