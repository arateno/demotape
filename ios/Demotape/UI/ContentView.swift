import SwiftUI

struct ContentView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var session: ARSessionController

    @Namespace private var glassNamespace
    @FocusState private var inputFocused: Bool
    @State private var showAbout = false

    private let debugSpring = Animation.spring(response: 0.42, dampingFraction: 0.82)

    var body: some View {
        ZStack {
            // Full-bleed camera (also ignores the keyboard so it never resizes).
            ARViewContainer(session: session)
                .ignoresSafeArea()
                .onTapGesture {
                    inputFocused = false
                }

            // Debug: dots where the HIT logic places each loaded comment.
            if model.debugMode != .hidden {
                CommentMarkersView(source: model.markers)
                    .transition(.opacity)
            }

            // Plain white stream text above the camera, below the controls.
            CommentStreamView(presenter: model.stream)
                .ignoresSafeArea()
                .allowsHitTesting(false)

            VStack(spacing: 10) {
                topBar
                if let message = statusMessage {
                    statusCard(message)
                        .transition(.opacity)
                }
                NotificationLogView(log: model.notifications)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if model.debugMode != .hidden {
                    ScrollView(.vertical, showsIndicators: false) {
                        DebugOverlay(model: model, namespace: glassNamespace)
                    }
                    .scrollBounceBehaviorIfAvailable()
                    .transition(.opacity.combined(with: .scale(scale: 0.94, anchor: .topTrailing)))
                } else {
                    Spacer(minLength: 0)
                }

                CommentInputBar(model: model, canPost: session.isLocalized, isFocused: $inputFocused)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 10)
            .animation(.easeInOut(duration: 0.25), value: statusMessage)
        }
        .sheet(isPresented: $showAbout) {
            AboutSheet(isOnline: model.isOnline, monoDepthAvailable: model.monoDepthAvailable)
                .presentationDetents([.medium, .large])
        }
    }

    // MARK: Top bar

    private var topBar: some View {
        HStack(alignment: .top, spacing: 12) {
            statusChip
            Spacer(minLength: 8)
            GlassGroup(spacing: 14) {
                HStack(spacing: 10) {
                    if model.debugMode != .hidden {
                        GlassCircleButton(label: .text("ホ"), accessibilityLabel: "位置を再同期") {
                            model.relocalize()
                        }
                        .glassMorphID("button-relocalize", in: glassNamespace)
                        .transition(.opacity.combined(with: .scale(scale: 0.6)))
                    }
                    GlassCircleButton(label: .text("デ"),
                                      accessibilityLabel: "デバッグ表示を切り替え",
                                      tint: model.debugMode == .hidden ? nil : Color.demotapeAccent) {
                        withAnimation(debugSpring) {
                            model.cycleDebugMode()
                        }
                    }
                    .glassMorphID("button-debug", in: glassNamespace)
                    GlassCircleButton(label: .symbol("info"), accessibilityLabel: "このアプリについて") {
                        inputFocused = false
                        showAbout = true
                    }
                    .glassMorphID("button-info", in: glassNamespace)
                }
            }
        }
    }

    // MARK: Localization status

    private enum ChipState {
        case localized
        case localizing
        case problem
    }

    private var chipState: ChipState {
        switch session.issue {
        case .none:
            return session.isLocalized ? .localized : .localizing
        default:
            return .problem
        }
    }

    private var statusChip: some View {
        let state = chipState
        let color: Color
        let title: String
        switch state {
        case .localized:
            color = .green
            title = "位置特定済み"
        case .localizing:
            color = .orange
            title = "位置を特定中…"
        case .problem:
            color = .red
            title = "利用できません"
        }
        return HStack(spacing: 8) {
            Circle()
                .fill(color)
                .frame(width: 9, height: 9)
                .shadow(color: color.opacity(0.8), radius: 4)
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 44)
        .glassSurface(in: Capsule())
        .animation(.easeInOut(duration: 0.3), value: state)
        .accessibilityElement(children: .combine)
    }

    /// Longer explanation under the chip (errors and the localization hint).
    private var statusMessage: String? {
        switch session.issue {
        case .none:
            if session.isInterrupted { return "ARセッションが中断されています" }
            if !session.isLocalized { return "周囲の建物や看板にカメラを向けて、ゆっくり見回してください" }
            return nil
        case .arUnsupported:
            return "この端末はARに対応していません"
        case .missingAPIKey:
            return "ARCoreのAPIキーが設定されていません（ios/Config/Secrets.xcconfig の ARCORE_API_KEY）"
        case .cameraDenied:
            return "カメラの使用が許可されていません。設定アプリで許可してください"
        case .locationDenied:
            return "位置情報の使用が許可されていません。設定アプリで許可してください"
        case .locationReducedAccuracy:
            return "「正確な位置情報」をオンにしてください（設定 > プライバシー > 位置情報サービス）"
        case .geospatialUnsupported:
            return "この端末はGeospatial APIに対応していません"
        case .garSessionFailed(let detail):
            return "ARCoreの初期化に失敗しました（\(detail)）"
        case .arSessionFailed(let detail):
            return "ARセッションでエラーが発生しました：\(detail)"
        case .earthError(let detail):
            return "Geospatial APIエラー：\(detail)"
        }
    }

    private func statusCard(_ message: String) -> some View {
        Text(message)
            .font(.footnote)
            .foregroundStyle(.primary)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassSurface(in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .allowsHitTesting(false)
    }
}

private extension View {
    /// Only bounce when the content is taller than the viewport (iOS 16.4+).
    @ViewBuilder
    func scrollBounceBehaviorIfAvailable() -> some View {
        if #available(iOS 16.4, *) {
            self.scrollBounceBehavior(.basedOnSize)
        } else {
            self
        }
    }
}

/// "i" sheet: ARCore privacy disclosure (required by Google), data notes, licenses.
private struct AboutSheet: View {
    let isOnline: Bool
    let monoDepthAvailable: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("プライバシー") {
                    Text("このアプリは Google ARCore の Geospatial API を使用します。位置を高精度に特定するため、カメラ映像から抽出した特徴と端末の位置情報が Google に送信されます。")
                        .font(.footnote)
                    Link(destination: AppConfig.arcorePrivacyURL) {
                        Label("Google のサービスを使用するアプリでのデータの取り扱い", systemImage: "arrow.up.right.square")
                            .font(.footnote)
                    }
                    Text("投稿したコメントは、投稿時の位置・向き・距離とともに保存され、近くにいる他の利用者に表示されます。")
                        .font(.footnote)
                }
                Section("状態") {
                    LabeledContent("コメント保存", value: isOnline ? "オンライン（Firestore）" : "オフライン（端末内のみ）")
                    LabeledContent("単眼深度推定", value: monoDepthAvailable ? "有効" : "無効")
                }
                .font(.footnote)
                Section("ライセンス") {
                    Text("ARCore SDK for iOS — Apache License 2.0")
                    Text("Firebase iOS SDK — Apache License 2.0")
                    Text("Depth Anything V2 Small (Core ML) — Apache License 2.0")
                    Text("M PLUS 1 — SIL Open Font License 1.1")
                }
                .font(.footnote)
            }
            .navigationTitle("DEMOTAPE")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("閉じる") {
                        dismiss()
                    }
                }
            }
        }
    }
}
