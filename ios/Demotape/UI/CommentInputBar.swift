import SwiftUI
import DemotapeCore

/// Bottom comment field: a capsule glass text field and a prominent send button.
/// The pose / distance snapshot is captured when the field gains focus.
struct CommentInputBar: View {
    @ObservedObject var model: AppModel
    let canPost: Bool
    var isFocused: FocusState<Bool>.Binding

    @State private var text = ""

    private var trimmedIsEmpty: Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var remaining: Int {
        CommentSchema.maxTextLength - text.count
    }

    private var placeholder: LocalizedStringKey {
        canPost ? "コメントを入力" : "位置を特定するとコメントできます"
    }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            HStack(spacing: 8) {
                TextField(placeholder, text: $text)
                    .font(.body)
                    .foregroundStyle(.primary)
                    .submitLabel(.send)
                    .focused(isFocused)
                    .disabled(!canPost)
                    .onSubmit(send)
                    .onChange(of: text) { newValue in
                        if newValue.count > CommentSchema.maxTextLength {
                            text = String(newValue.prefix(CommentSchema.maxTextLength))
                        }
                    }
                    .accessibilityLabel(Text("コメント"))

                if remaining <= 20 {
                    Text("\(remaining)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(remaining <= 0 ? Color.demotapeAccent : Color.secondary)
                        .accessibilityLabel(Text("残り\(remaining)文字"))
                }
            }
            .padding(.horizontal, 18)
            .frame(minHeight: 48)
            .glassSurface(in: Capsule(), interactive: true)

            Button(action: send) {
                Image(systemName: "arrow.up")
                    .font(.headline.weight(.bold))
                    .frame(width: 24, height: 28)
            }
            .glassButton(prominent: true, tint: Color.demotapeAccent)
            .disabled(!canPost || trimmedIsEmpty)
            .accessibilityLabel(Text("コメントを送信"))
        }
        .onChange(of: isFocused.wrappedValue) { focused in
            if focused {
                model.beginDraft()
            }
        }
        .onChange(of: canPost) { allowed in
            if !allowed, text.isEmpty {
                isFocused.wrappedValue = false
            }
        }
    }

    private func send() {
        guard canPost, !trimmedIsEmpty else { return }
        if model.submitDraft(text: text) {
            text = ""
            isFocused.wrappedValue = false
        }
    }
}
