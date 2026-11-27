import SwiftUI
import UIKit

// Liquid Glass (iOS 26) wrappers. The rest of the UI never calls glass APIs
// directly: on iOS 26+ these use real Liquid Glass, below that (or when built
// with an SDK that lacks the API) they fall back to system materials.
//
// Both guards are needed: `#if compiler(>=6.2)` keeps older Xcode versions
// compiling, `#available` keeps iOS 16–18 devices running.

extension Color {
    /// Brand accent #FF4F00 (same as the AccentColor asset).
    static let demotapeAccent = Color(red: 1.0, green: 79.0 / 255.0, blue: 0.0)
}

#if compiler(>=6.2)
@available(iOS 26.0, *)
private func makeGlass(tint: Color?, interactive: Bool) -> Glass {
    var glass: Glass = .regular
    if let tint = tint {
        glass = glass.tint(tint)
    }
    if interactive {
        glass = glass.interactive()
    }
    return glass
}
#endif

extension View {
    /// Glass background in `shape` (Liquid Glass on iOS 26+, material otherwise).
    @ViewBuilder
    func glassSurface<S: Shape>(in shape: S, tint: Color? = nil, interactive: Bool = false) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            self.glassEffect(makeGlass(tint: tint, interactive: interactive), in: shape)
        } else {
            self.modifier(MaterialSurface(shape: shape, tint: tint))
        }
        #else
        self.modifier(MaterialSurface(shape: shape, tint: tint))
        #endif
    }

    /// Identity for glass morphing between states (no-op before iOS 26).
    /// Apply after `glassSurface`.
    @ViewBuilder
    func glassMorphID(_ id: String, in namespace: Namespace.ID) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            self.glassEffectID(id, in: namespace)
        } else {
            self
        }
        #else
        self
        #endif
    }

    /// System glass button style (`.glass` / `.glassProminent`) with a capsule
    /// material fallback.
    @ViewBuilder
    func glassButton(prominent: Bool = false, tint: Color? = nil) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            if prominent {
                self.buttonStyle(.glassProminent).tint(tint)
            } else {
                self.buttonStyle(.glass).tint(tint)
            }
        } else {
            self.buttonStyle(MaterialCapsuleButtonStyle(prominent: prominent, tint: tint))
        }
        #else
        self.buttonStyle(MaterialCapsuleButtonStyle(prominent: prominent, tint: tint))
        #endif
    }
}

/// Groups neighbouring glass shapes so they blend and morph into each other
/// (`GlassEffectContainer` on iOS 26+, plain content otherwise).
struct GlassGroup<Content: View>: View {
    private let spacing: CGFloat
    private let content: Content

    init(spacing: CGFloat = 12, @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.content = content()
    }

    var body: some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) {
                content
            }
        } else {
            content
        }
        #else
        content
        #endif
    }
}

// MARK: - Fallbacks (iOS 16–18)

private struct MaterialSurface<S: Shape>: ViewModifier {
    let shape: S
    let tint: Color?

    func body(content: Content) -> some View {
        content
            .background {
                ZStack {
                    shape.fill(.ultraThinMaterial)
                    if let tint = tint {
                        shape.fill(tint.opacity(0.35))
                    }
                    shape.stroke(Color.white.opacity(0.18), lineWidth: 0.5)
                }
            }
    }
}

private struct MaterialCapsuleButtonStyle: ButtonStyle {
    let prominent: Bool
    let tint: Color?

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .foregroundStyle(prominent ? Color.white : Color.primary)
            .background {
                if prominent {
                    Capsule().fill(tint ?? Color.accentColor)
                } else {
                    Capsule().fill(.ultraThinMaterial)
                }
            }
            .opacity(configuration.isPressed ? 0.7 : 1.0)
            .scaleEffect(configuration.isPressed ? 0.96 : 1.0)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

// MARK: - Shared controls

/// Round glass button with a single short label ("デ", "ホ") or an SF Symbol.
struct GlassCircleButton: View {
    enum Label {
        case text(String)
        case symbol(String)
    }

    let label: Label
    let accessibilityLabel: String
    var tint: Color? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                switch label {
                case .text(let text):
                    Text(text)
                case .symbol(let name):
                    Image(systemName: name)
                }
            }
            .font(.headline)
            .foregroundStyle(.primary)
            .frame(width: 44, height: 44)
            .contentShape(Circle())
            .glassSurface(in: Circle(), tint: tint, interactive: true)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(accessibilityLabel))
    }
}
