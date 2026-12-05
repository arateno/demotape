import Foundation

/// Static configuration. Tunables that depend on device load live in
/// `PerformancePolicy` (DemotapeCore), not here.
enum AppConfig {
    /// Google Cloud API key for ARCore, injected via `Config/Secrets.xcconfig`
    /// → Info.plist `ARCoreAPIKey`. Empty when not configured.
    static var arcoreAPIKey: String {
        let raw = Bundle.main.object(forInfoDictionaryKey: "ARCoreAPIKey") as? String ?? ""
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // An unexpanded build setting means the key was never provided.
        if key.hasPrefix("$(") { return "" }
        return key
    }

    /// Radius (m) around the user in which comments are loaded.
    static let commentQueryRadius: Double = 60
    /// Max documents per geohash range listener.
    static let commentQueryLimit: Int = 200
    /// Re-evaluate the geohash ranges / radius filter after moving this far (m).
    static let commentRecenterDistance: Double = 5
    /// Firestore offline cache cap.
    static let firestoreCacheBytes: Int64 = 50 * 1024 * 1024

    /// ARCore requires this disclosure to be reachable from the app.
    static let arcorePrivacyURL = URL(string: "https://www.google.com/policies/privacy/partners/")!

    static let depthModelName = "DepthAnythingV2SmallF16"
    /// Bundle subdirectory of the `Resources/Models` folder reference (project.yml).
    static let depthModelSubdirectory = "Models"
    static let maxFeaturePointAnchors = 300
    static let featurePointAnchorWeight: Double = 0.6
    static let streetscapeGridColumns = 5
    static let streetscapeGridRows = 4
    static let lidarGridColumns = 16
    static let lidarGridRows = 12

    /// A relative depth map older than this (s) is not used for metric lookups.
    static let monoMapMaxAge: TimeInterval = 1.5
    /// World-space raycast hits older than this (s) are not used as scale anchors.
    static let anchorHitMaxAge: TimeInterval = 1.5
    /// A LiDAR grid older than this (s) is not used for occlusion lookups.
    static let lidarGridMaxAge: TimeInterval = 0.6

    static let streamColumnCount = 10
    static let streamFontSizeDivisor: Double = 1.5
    static let commentFontPostScriptName = "MPLUS1-Medium"

    static let notificationLifetime: TimeInterval = 10
    static let notificationMaxCount = 3
    static let debugCommentListLimit = 12
    /// Debug comment markers: at most this many comments are evaluated / drawn.
    static let debugMarkerLimit = 200
    /// Characters of the comment text shown next to a debug marker.
    static let debugMarkerLabelLength = 8
}
