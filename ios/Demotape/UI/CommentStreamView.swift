import QuartzCore
import SwiftUI
import UIKit
import DemotapeCore

/// Entry point used by `AppModel` to start streaming a comment.
@MainActor
final class CommentStreamPresenter {
    fileprivate weak var view: CommentStreamUIView?

    func show(_ comment: Comment) {
        view?.show(id: comment.id, text: comment.text)
    }
}

/// SwiftUI wrapper for the vertical comment stream.
struct CommentStreamView: UIViewRepresentable {
    let presenter: CommentStreamPresenter

    func makeUIView(context: Context) -> CommentStreamUIView {
        let view = CommentStreamUIView()
        presenter.view = view
        return view
    }

    func updateUIView(_ uiView: CommentStreamUIView, context: Context) {
        presenter.view = uiView
    }
}

/// Niconico-style vertical stream: each showing is rendered once into a bitmap
/// and moved bottom → top by Core Animation. No per-frame Swift work, no glass.
final class CommentStreamUIView: UIView {
    private var engine: StreamLayoutEngine?
    private var pool: [UIImageView] = []
    private let maxPoolSize = 12
    private let maxGlyphs = 120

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

    // MARK: Showing

    func show(id: String, text: String) {
        let size = bounds.size
        guard window != nil, size.width > 1, size.height > 1 else { return }

        let columnCount = AppConfig.streamColumnCount
        let columnWidth = size.width / CGFloat(columnCount)
        let fontSize = columnWidth / CGFloat(AppConfig.streamFontSizeDivisor)
        guard let image = Self.render(text: text, columnWidth: columnWidth, fontSize: fontSize,
                                      maxGlyphs: maxGlyphs, scale: traitCollection.displayScale) else {
            return
        }

        let now = CACurrentMediaTime()
        let layout = layoutEngine(screenHeight: Double(size.height))
        layout.prune(now: now)
        let height = image.size.height
        let placement = layout.place(key: "\(id)@\(now)", height: Double(height), at: now)
        let duration = placement.duration
        guard duration > 0 else { return }

        // Lane 0 is the right-most column.
        let lane = min(max(placement.lane, 0), columnCount - 1)
        let centerX = size.width - (CGFloat(lane) + 0.5) * columnWidth
        let fromY = size.height + height / 2      // top edge at the bottom of the screen
        let toY = -height / 2                     // bottom edge at the top of the screen
        let delay = max(0, placement.startTime - now)

        let item = dequeueItem()
        item.image = image
        item.bounds = CGRect(x: 0, y: 0, width: columnWidth, height: height)
        item.center = CGPoint(x: centerX, y: toY)   // model value = final position
        addSubview(item)

        let animation = CABasicAnimation(keyPath: "position.y")
        animation.fromValue = fromY
        animation.toValue = toY
        animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(name: .linear)
        animation.beginTime = item.layer.convertTime(CACurrentMediaTime(), from: nil) + delay
        animation.fillMode = .backwards

        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self, weak item] in
            // Core Animation runs completion blocks on the main thread; the block
            // type itself is not main-actor isolated.
            MainActor.assumeIsolated {
                guard let item = item else { return }
                self?.recycle(item)
            }
        }
        item.layer.add(animation, forKey: "stream")
        CATransaction.commit()
    }

    private func layoutEngine(screenHeight: Double) -> StreamLayoutEngine {
        if let engine = engine {
            if engine.config.screenHeight != screenHeight {
                engine.config.screenHeight = screenHeight
            }
            return engine
        }
        var config = StreamLayoutConfig(screenHeight: screenHeight)
        config.columnCount = AppConfig.streamColumnCount
        let created = StreamLayoutEngine(config: config)
        engine = created
        return created
    }

    // MARK: Pool

    private func dequeueItem() -> UIImageView {
        if let item = pool.popLast() {
            return item
        }
        let item = UIImageView()
        item.isUserInteractionEnabled = false
        item.contentMode = .scaleToFill
        return item
    }

    private func recycle(_ item: UIImageView) {
        item.layer.removeAllAnimations()
        item.removeFromSuperview()
        item.image = nil
        if pool.count < maxPoolSize {
            pool.append(item)
        }
    }

    // MARK: Rendering

    private static func font(size: CGFloat) -> UIFont {
        if let font = UIFont(name: AppConfig.commentFontPostScriptName, size: size) {
            return font
        }
        return UIFont.systemFont(ofSize: size, weight: .bold)
    }

    /// Renders the text as one vertical column: glyphs stacked top → bottom,
    /// flagged ones (long vowel mark, brackets, …) rotated 90° clockwise.
    private static func render(text: String, columnWidth: CGFloat, fontSize: CGFloat,
                               maxGlyphs: Int, scale: CGFloat) -> UIImage? {
        var glyphs = VerticalText.glyphs(text)
        if glyphs.count > maxGlyphs {
            glyphs.removeSubrange(maxGlyphs...)
        }
        guard !glyphs.isEmpty, columnWidth > 0, fontSize > 0 else { return nil }

        let attributes: [NSAttributedString.Key: Any] = [
            .font: font(size: fontSize),
            .foregroundColor: UIColor.white,
            .strokeColor: UIColor(white: 0.35, alpha: 0.6),
            // Negative = stroke and fill (percent of the font size).
            .strokeWidth: -5.0,
        ]
        let cellHeight = (fontSize * 1.08).rounded(.up)
        let padding = (fontSize * 0.12).rounded(.up)
        let imageSize = CGSize(width: columnWidth,
                               height: cellHeight * CGFloat(glyphs.count) + padding * 2)

        let format = UIGraphicsImageRendererFormat()
        format.opaque = false
        format.scale = scale > 0 ? scale : 2
        let renderer = UIGraphicsImageRenderer(size: imageSize, format: format)
        return renderer.image { context in
            let cg = context.cgContext
            for (index, entry) in glyphs.enumerated() {
                let string = NSAttributedString(string: entry.glyph, attributes: attributes)
                let glyphSize = string.size()
                let cellCenter = CGPoint(x: columnWidth / 2,
                                         y: padding + cellHeight * (CGFloat(index) + 0.5))
                if entry.rotate {
                    cg.saveGState()
                    cg.translateBy(x: cellCenter.x, y: cellCenter.y)
                    cg.rotate(by: .pi / 2)
                    string.draw(at: CGPoint(x: -glyphSize.width / 2, y: -glyphSize.height / 2))
                    cg.restoreGState()
                } else {
                    string.draw(at: CGPoint(x: cellCenter.x - glyphSize.width / 2,
                                            y: cellCenter.y - glyphSize.height / 2))
                }
            }
        }
    }
}
