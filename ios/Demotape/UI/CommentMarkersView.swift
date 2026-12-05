import QuartzCore
import SwiftUI
import UIKit

/// How the HIT logic currently sees a comment's projection point.
enum CommentMarkerStyle: Equatable {
    /// HIT right now (accent #FF4F00, filled).
    case hit
    /// Inside the image and not hidden by nearer geometry (white, dark outline).
    case visible
    /// Depth says something is in front of it (gray ring, no fill).
    case occluded
}

/// One debug dot, already mapped to view coordinates (points).
struct CommentMarker: Equatable {
    var position: CGPoint
    var style: CommentMarkerStyle
    /// "先頭8文字 12.3m"
    var label: String
}

/// Everything the marker overlay draws for one update.
struct CommentMarkerFrame {
    var markers: [CommentMarker] = []
    /// Comments outside the visible image, to the left / right of the camera heading.
    var leftCount = 0
    var rightCount = 0
}

/// Bridge between `AppModel` (computes the markers) and the overlay (draws them).
/// The overlay pulls: its display link asks `provider` for the next frame, so no
/// work happens unless the overlay is on screen.
@MainActor
final class CommentMarkerSource: ObservableObject {
    /// Edge counters; published only when they change.
    @Published private(set) var leftCount = 0
    @Published private(set) var rightCount = 0

    /// Returns the next frame, or nil to keep what is on screen (rate limiting).
    var provider: (@MainActor () -> CommentMarkerFrame?)?

    fileprivate func nextFrame() -> CommentMarkerFrame? {
        guard let provider = provider, let frame = provider() else { return nil }
        if leftCount != frame.leftCount { leftCount = frame.leftCount }
        if rightCount != frame.rightCount { rightCount = frame.rightCount }
        return frame
    }

    /// Reset the counters when the overlay goes away.
    func clear() {
        if leftCount != 0 { leftCount = 0 }
        if rightCount != 0 { rightCount = 0 }
    }
}

/// Debug overlay: a dot (+ short label) where each loaded comment projects, and
/// glass pills at the left / right edge counting the comments outside the view.
struct CommentMarkersView: View {
    @ObservedObject var source: CommentMarkerSource

    var body: some View {
        ZStack {
            // Same full-bleed frame as the AR view: marker positions are in its coordinates.
            CommentMarkerLayerView(source: source)
                .ignoresSafeArea()

            HStack(spacing: 0) {
                if source.leftCount > 0 {
                    edgePill("◀ \(source.leftCount)")
                }
                Spacer(minLength: 0)
                if source.rightCount > 0 {
                    edgePill("\(source.rightCount) ▶")
                }
            }
            .padding(.horizontal, 8)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func edgePill(_ text: String) -> some View {
        Text(text)
            .font(.caption.weight(.semibold).monospacedDigit())
            .foregroundStyle(.primary)
            .lineLimit(1)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .glassSurface(in: Capsule())
    }
}

/// SwiftUI wrapper for the Core Animation marker layer.
private struct CommentMarkerLayerView: UIViewRepresentable {
    let source: CommentMarkerSource

    func makeUIView(context: Context) -> CommentMarkerUIView {
        let view = CommentMarkerUIView()
        view.source = source
        return view
    }

    func updateUIView(_ uiView: CommentMarkerUIView, context: Context) {
        uiView.source = source
    }
}

/// Pooled `CALayer` dots + `CATextLayer` labels, moved without implicit animations.
/// A 30 Hz display link runs only while the view is in a window.
final class CommentMarkerUIView: UIView {
    weak var source: CommentMarkerSource?

    /// One pooled marker: dot, label background box and the text inside it.
    private final class Entry {
        let dot = CALayer()
        let box = CALayer()
        let text = CATextLayer()
        var style: CommentMarkerStyle?
        var label: String?
    }

    private static let maxMarkers = 200
    private static let dotSize: CGFloat = 11
    private static let labelGap: CGFloat = 4
    private static let labelPadding: CGFloat = 4
    private static let maxLabelWidth: CGFloat = 170
    private static let labelFont = UIFont.monospacedDigitSystemFont(ofSize: 10, weight: .semibold)
    private static let accentColor = UIColor(red: 1.0, green: 79.0 / 255.0, blue: 0.0, alpha: 1.0).cgColor
    private static let whiteColor = UIColor.white.cgColor
    private static let outlineColor = UIColor(white: 0.0, alpha: 0.8).cgColor
    private static let ringColor = UIColor(white: 0.72, alpha: 1.0).cgColor
    private static let clearColor = UIColor.clear.cgColor
    private static let boxColor = UIColor(white: 0.0, alpha: 0.5).cgColor

    private var entries: [Entry] = []
    private var shownCount = 0
    private var displayLink: CADisplayLink?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isOpaque = false
        backgroundColor = .clear
        clipsToBounds = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    // MARK: Display link (only while on screen)

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            startDisplayLink()
        } else {
            // The link retains its target; invalidating here also breaks that cycle.
            stopDisplayLink()
            apply(CommentMarkerFrame())
        }
    }

    private func startDisplayLink() {
        guard displayLink == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(step(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 30, preferred: 30)
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
    }

    @objc private func step(_ link: CADisplayLink) {
        guard let frame = source?.nextFrame() else { return }
        apply(frame)
    }

    // MARK: Drawing

    private func apply(_ frame: CommentMarkerFrame) {
        let count = min(frame.markers.count, Self.maxMarkers)
        guard count > 0 || shownCount > 0 else { return }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        while entries.count < count {
            entries.append(makeEntry())
        }
        for index in 0..<count {
            configure(entries[index], with: frame.markers[index])
        }
        if count < shownCount {
            for index in count..<shownCount {
                entries[index].dot.isHidden = true
                entries[index].box.isHidden = true
            }
        }
        shownCount = count
        CATransaction.commit()
    }

    private func makeEntry() -> Entry {
        let entry = Entry()
        let size = Self.dotSize
        entry.dot.bounds = CGRect(x: 0, y: 0, width: size, height: size)
        entry.dot.cornerRadius = size / 2
        entry.dot.isHidden = true

        entry.box.anchorPoint = CGPoint(x: 0, y: 0.5)
        entry.box.backgroundColor = Self.boxColor
        entry.box.cornerRadius = 4
        entry.box.isHidden = true

        let font = Self.labelFont
        entry.text.font = font
        entry.text.fontSize = font.pointSize
        entry.text.foregroundColor = Self.whiteColor
        entry.text.alignmentMode = .left
        entry.text.truncationMode = .end
        entry.text.isWrapped = false
        entry.text.contentsScale = UIScreen.main.scale
        entry.text.anchorPoint = CGPoint(x: 0, y: 0)
        entry.box.addSublayer(entry.text)

        layer.addSublayer(entry.box)
        layer.addSublayer(entry.dot)
        return entry
    }

    private func configure(_ entry: Entry, with marker: CommentMarker) {
        if entry.style != marker.style {
            entry.style = marker.style
            switch marker.style {
            case .hit:
                entry.dot.backgroundColor = Self.accentColor
                entry.dot.borderColor = Self.whiteColor
                entry.dot.borderWidth = 1
            case .visible:
                entry.dot.backgroundColor = Self.whiteColor
                entry.dot.borderColor = Self.outlineColor
                entry.dot.borderWidth = 1.5
            case .occluded:
                entry.dot.backgroundColor = Self.clearColor
                entry.dot.borderColor = Self.ringColor
                entry.dot.borderWidth = 2
            }
        }
        if entry.label != marker.label {
            entry.label = marker.label
            // Re-rasterizing text is the expensive part, so only when it changed.
            let font = Self.labelFont
            let measured = (marker.label as NSString).size(withAttributes: [.font: font])
            let width = min(Self.maxLabelWidth, ceil(measured.width) + 1)
            let height = ceil(font.lineHeight)
            let padding = Self.labelPadding
            entry.text.string = marker.label
            entry.text.bounds = CGRect(x: 0, y: 0, width: width, height: height)
            entry.text.position = CGPoint(x: padding, y: 1)
            entry.box.bounds = CGRect(x: 0, y: 0, width: width + padding * 2, height: height + 2)
        }
        entry.dot.position = marker.position
        entry.box.position = CGPoint(x: marker.position.x + Self.dotSize / 2 + Self.labelGap,
                                     y: marker.position.y)
        if entry.dot.isHidden { entry.dot.isHidden = false }
        if entry.box.isHidden { entry.box.isHidden = false }
    }
}
