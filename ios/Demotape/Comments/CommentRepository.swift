import Combine
import Foundation
import os
import FirebaseAuth
import FirebaseCore
import FirebaseFirestore
import DemotapeCore

/// Firestore-backed comment store.
///
/// * Listens on every `Geohash.queryBounds` range around the user (the Unity app
///   queried a single cell and missed comments across cell borders).
/// * Re-subscribes only when the set of ranges changes; ranges that stay keep
///   their listener and cache.
/// * Without `GoogleService-Info.plist` the app runs in offline mode: comments
///   are kept in memory only, so the rest of the pipeline can still be tried.
@MainActor
final class CommentRepository: ObservableObject {
    private static let log = Logger(subsystem: "net.uebit.arateno.demotape", category: "comments")

    /// Comments within `AppConfig.commentQueryRadius` of the last center, newest first.
    @Published private(set) var comments: [Comment] = []
    /// False when Firebase is not configured (offline mode).
    let isOnline: Bool
    private(set) var userId = "anonymous"
    /// User-facing notices (Japanese), delivered on the main thread.
    var onNotice: ((String) -> Void)?

    private let database: Firestore?
    /// Only touched on the main actor, plus once from `deinit` (nonisolated, but
    /// nothing else can reference the object by then).
    nonisolated(unsafe) private var listeners: [String: ListenerRegistration] = [:]
    private var rangeDocuments: [String: [String: Comment]] = [:]
    private var localComments: [String: Comment] = [:]
    private var center: GeoCoordinate?
    private var filterCenter: GeoCoordinate?
    private var suspended = false
    private var reportedListenError = false

    init() {
        let hasConfiguration = Bundle.main.path(forResource: "GoogleService-Info", ofType: "plist") != nil
        if hasConfiguration {
            if FirebaseApp.app() == nil {
                FirebaseApp.configure()
            }
            // Settings must be applied before the first use of the instance.
            // VERIFY: `PersistentCacheSettings(sizeBytes: NSNumber)` (Firebase 10.9+ / 12.x).
            let settings = FirestoreSettings()
            settings.cacheSettings = PersistentCacheSettings(
                sizeBytes: NSNumber(value: AppConfig.firestoreCacheBytes))
            let firestore = Firestore.firestore()
            firestore.settings = settings
            database = firestore
            isOnline = true
        } else {
            database = nil
            isOnline = false
        }
    }

    deinit {
        for registration in listeners.values {
            registration.remove()
        }
    }

    // MARK: Auth

    /// Best-effort anonymous sign-in; posting still works as "anonymous" when the
    /// security rules allow it.
    func signIn() {
        guard isOnline else { return }
        if let user = Auth.auth().currentUser {
            userId = user.uid
            return
        }
        Auth.auth().signInAnonymously { [weak self] result, error in
            let uid = result?.user.uid
            let message = error?.localizedDescription
            Task { @MainActor [weak self] in
                self?.applySignIn(uid: uid, errorMessage: message)
            }
        }
    }

    private func applySignIn(uid: String?, errorMessage: String?) {
        if let uid = uid {
            userId = uid
        } else if let errorMessage = errorMessage {
            Self.log.debug("anonymous sign-in failed: \(errorMessage, privacy: .public)")
        }
    }

    // MARK: Listening

    /// Moves the query center. Cheap to call often: listeners are only touched
    /// when the geohash ranges change, and the radius filter is only re-applied
    /// after moving `AppConfig.commentRecenterDistance`.
    func updateCenter(_ coordinate: GeoCoordinate) {
        guard coordinate.isValid else { return }
        center = coordinate
        guard !suspended else { return }
        subscribeIfNeeded(around: coordinate)

        if let previous = filterCenter,
           Geodesy.haversineDistance(previous, coordinate) < AppConfig.commentRecenterDistance {
            return
        }
        rebuild()
    }

    /// Removes all listeners (app in background).
    func suspend() {
        suspended = true
        removeAllListeners()
    }

    /// Re-attaches listeners on the next `updateCenter` / immediately if a center is known.
    func resume() {
        guard suspended else { return }
        suspended = false
        if let center = center {
            subscribeIfNeeded(around: center)
        }
    }

    private func removeAllListeners() {
        for registration in listeners.values {
            registration.remove()
        }
        listeners.removeAll()
    }

    private func subscribeIfNeeded(around coordinate: GeoCoordinate) {
        guard let database = database else { return }
        let bounds = Geohash.queryBounds(latitude: coordinate.latitude,
                                         longitude: coordinate.longitude,
                                         radiusMeters: AppConfig.commentQueryRadius)
        var wanted: [String: (start: String, end: String)] = [:]
        for bound in bounds {
            wanted[bound.start + "|" + bound.end] = bound
        }
        if Set(wanted.keys) == Set(listeners.keys) { return }

        // Drop ranges that are no longer needed.
        for key in Array(listeners.keys) where wanted[key] == nil {
            listeners[key]?.remove()
            listeners[key] = nil
            rangeDocuments[key] = nil
        }

        // Add the new ones.
        for (key, bound) in wanted where listeners[key] == nil {
            let query = database.collection(CommentSchema.collection)
                .whereField("geohash", isGreaterThanOrEqualTo: bound.start)
                .whereField("geohash", isLessThan: bound.end)
                .order(by: "geohash")
                .limit(to: AppConfig.commentQueryLimit)
            listeners[key] = query.addSnapshotListener { [weak self] snapshot, error in
                if let error = error {
                    let message = error.localizedDescription
                    Task { @MainActor [weak self] in
                        self?.handleListenError(message)
                    }
                    return
                }
                guard let snapshot = snapshot else { return }
                // Decode here (pure work), then hand the values to the main actor.
                var decoded: [String: Comment] = [:]
                for document in snapshot.documents {
                    // VERIFY: `data(with: ServerTimestampBehavior)`; `.estimate` gives our own
                    // just-posted comment a local timestamp until the server confirms it.
                    let data = document.data(with: .estimate)
                    let createdAt = (data["timestamp"] as? Timestamp)?.dateValue()
                    if let comment = CommentSchema.decode(data, createdAt: createdAt) {
                        decoded[comment.id] = comment
                    }
                }
                let result = decoded
                Task { @MainActor [weak self] in
                    self?.applyRange(key: key, documents: result)
                }
            }
        }
        rebuild()
    }

    private func handleListenError(_ message: String) {
        Self.log.error("snapshot listener failed: \(message, privacy: .public)")
        if !reportedListenError {
            reportedListenError = true
            onNotice?("コメントの取得に失敗しました")
        }
    }

    private func applyRange(key: String, documents: [String: Comment]) {
        // The listener may have been removed while this update was in flight.
        guard listeners[key] != nil else { return }
        reportedListenError = false
        rangeDocuments[key] = documents
        rebuild()
    }

    /// Merge all ranges, dedupe by commentId, filter by true distance, newest first.
    private func rebuild() {
        guard let center = center else { return }
        filterCenter = center
        var merged: [String: Comment] = localComments
        for documents in rangeDocuments.values {
            for (id, comment) in documents {
                merged[id] = comment
            }
        }
        let radius = AppConfig.commentQueryRadius
        var result = merged.values.filter { comment in
            Geodesy.haversineDistance(comment.origin, center) <= radius
        }
        result.sort { a, b in
            let ta = a.createdAt ?? Date.distantFuture   // pending server timestamp = newest
            let tb = b.createdAt ?? Date.distantFuture
            if ta != tb { return ta > tb }
            return a.id < b.id
        }
        if result != comments {
            comments = result
        }
    }

    // MARK: Posting

    /// Writes a comment. `completion` is called on the main thread.
    func post(_ comment: Comment, completion: @escaping (Bool) -> Void) {
        guard let database = database else {
            // Offline mode: keep it in memory so it can still HIT and stream.
            localComments[comment.id] = comment
            if center == nil { center = comment.origin }
            rebuild()
            completion(true)
            return
        }
        var data = CommentSchema.encode(comment)
        data["timestamp"] = FieldValue.serverTimestamp()
        database.collection(CommentSchema.collection).addDocument(data: data) { error in
            let message = error?.localizedDescription
            Task { @MainActor in
                if let message = message {
                    CommentRepository.log.error("post failed: \(message, privacy: .public)")
                }
                completion(message == nil)
            }
        }
    }
}
