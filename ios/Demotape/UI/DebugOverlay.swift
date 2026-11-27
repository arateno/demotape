import CoreGraphics
import SwiftUI
import UIKit
import DemotapeCore

/// Debug panels shown below the top bar: spatial / depth info and the nearby
/// comment list, as glass cards. Content is refreshed by `AppModel` at the
/// `debugText` rate — never per frame.
struct DebugOverlay: View {
    @ObservedObject var model: AppModel
    let namespace: Namespace.ID

    private let cardShape = RoundedRectangle(cornerRadius: 20, style: .continuous)

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            infoCard
            commentCard
        }
    }

    private var infoCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("空間情報")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(model.debugText.isEmpty ? "取得中…" : model.debugText)
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)

            if model.debugMode == .depth {
                depthSection
                    .transition(.opacity)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface(in: cardShape)
        .glassMorphID("debug-info", in: namespace)
    }

    @ViewBuilder
    private var depthSection: some View {
        HStack(alignment: .top, spacing: 12) {
            if let heatmap = model.heatmap {
                Image(uiImage: heatmap)
                    .resizable()
                    .interpolation(.low)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 84)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .accessibilityLabel(Text("深度マップ"))
            } else {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.primary.opacity(0.08))
                    .frame(width: 84, height: 112)
                    .overlay {
                        Image(systemName: "square.stack.3d.down.right")
                            .foregroundStyle(.secondary)
                    }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("深度の可視化")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(depthDescription)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var depthDescription: String {
        model.monoDepthAvailable
            ? "相対深度マップ（赤＝近い／青＝遠い）と、Streetscape Geometry のメッシュを表示しています。"
            : "単眼深度モデルが未導入です。Streetscape Geometry のメッシュのみ表示しています。"
    }

    private var commentCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("周囲のコメント（\(model.commentCount)件）")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            if model.commentRows.isEmpty {
                Text("周囲にコメントはありません")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(model.commentRows) { row in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("HIT")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(Color.demotapeAccent)
                            .opacity(row.isHit ? 1 : 0)
                            .accessibilityHidden(!row.isHit)
                        Text(row.text)
                            .font(.footnote)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Spacer(minLength: 8)
                        Text(row.distance.map { String(format: "%.1f m", $0) } ?? "--.- m")
                            .font(.footnote.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                if model.commentCount > model.commentRows.count {
                    Text("…他 \(model.commentCount - model.commentRows.count)件")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface(in: cardShape)
        .glassMorphID("debug-comments", in: namespace)
    }
}

/// Small false-color thumbnail of a relative depth map.
enum DepthHeatmap {
    /// The map is in sensor (landscape-right) orientation; the returned image is
    /// tagged `.right` so it displays upright in the portrait UI.
    static func image(from map: RelativeDepthMap, maxWidth: Int = 96) -> UIImage? {
        guard map.width > 0, map.height > 0, map.values.count >= map.width * map.height else {
            return nil
        }
        let step = max(1, Int((Double(map.width) / Double(maxWidth)).rounded(.up)))
        let width = map.width / step
        let height = map.height / step
        guard width > 0, height > 0 else { return nil }

        // Value range over the sampled pixels.
        var low = Float.greatestFiniteMagnitude
        var high = -Float.greatestFiniteMagnitude
        for y in 0..<height {
            let rowStart = y * step * map.width
            for x in 0..<width {
                let value = map.values[rowStart + x * step]
                if value.isFinite {
                    if value < low { low = value }
                    if value > high { high = value }
                }
            }
        }
        guard high > low else { return nil }
        let scale = 1 / (high - low)

        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            let rowStart = y * step * map.width
            for x in 0..<width {
                let value = map.values[rowStart + x * step]
                let offset = (y * width + x) * 4
                guard value.isFinite else {
                    pixels[offset] = 0
                    pixels[offset + 1] = 0
                    pixels[offset + 2] = 0
                    continue
                }
                // Depth Anything outputs larger values for nearer surfaces → warm colors.
                let t = (value - low) * scale
                pixels[offset] = channel(1.5 - abs(4 * t - 3))
                pixels[offset + 1] = channel(1.5 - abs(4 * t - 2))
                pixels[offset + 2] = channel(1.5 - abs(4 * t - 1))
            }
        }

        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let cgImage = CGImage(width: width, height: height,
                                    bitsPerComponent: 8, bitsPerPixel: 32,
                                    bytesPerRow: width * 4,
                                    space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                                    provider: provider, decode: nil,
                                    shouldInterpolate: true, intent: .defaultIntent) else {
            return nil
        }
        return UIImage(cgImage: cgImage, scale: 1, orientation: .right)
    }

    private static func channel(_ value: Float) -> UInt8 {
        UInt8(max(0, min(1, value)) * 255)
    }
}
