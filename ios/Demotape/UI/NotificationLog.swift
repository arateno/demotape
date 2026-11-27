import Foundation
import SwiftUI

/// Short-lived user notices: keeps the last few messages and drops each one
/// after `AppConfig.notificationLifetime` seconds (port of the Unity NotificationLog,
/// without its per-frame polling).
@MainActor
final class NotificationLog: ObservableObject {
    struct Entry: Identifiable, Equatable {
        let id: Int
        let time: String
        let message: String
        let createdAt: Date
    }

    @Published private(set) var entries: [Entry] = []

    private var nextID = 0
    private let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    func add(_ message: String) {
        let now = Date()
        // Collapse immediate repeats of the same message.
        if let last = entries.last, last.message == message,
           now.timeIntervalSince(last.createdAt) < 2 {
            return
        }
        nextID += 1
        var updated = entries
        updated.append(Entry(id: nextID, time: formatter.string(from: now),
                             message: message, createdAt: now))
        if updated.count > AppConfig.notificationMaxCount {
            updated.removeFirst(updated.count - AppConfig.notificationMaxCount)
        }
        entries = updated

        let lifetime = AppConfig.notificationLifetime
        DispatchQueue.main.asyncAfter(deadline: .now() + lifetime + 0.05) { [weak self] in
            self?.prune()
        }
    }

    private func prune() {
        let now = Date()
        let lifetime = AppConfig.notificationLifetime
        let kept = entries.filter { now.timeIntervalSince($0.createdAt) < lifetime }
        if kept.count != entries.count {
            entries = kept
        }
    }
}

/// The notices as small glass pills that fade in and out.
struct NotificationLogView: View {
    @ObservedObject var log: NotificationLog

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(log.entries) { entry in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(entry.time)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Text(entry.message)
                        .font(.footnote)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .glassSurface(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .animation(.easeInOut(duration: 0.35), value: log.entries)
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
    }
}
