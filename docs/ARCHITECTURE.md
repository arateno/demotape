# DEMOTAPE — Architecture (native iOS)

This document is the **contract** between the modules. `DemotapeCore` implements
exactly the public API listed in §4; the iOS app (`ios/Demotape`) codes against
it. If you need to change a signature, change it here first.

## 1. What the app does

1. Localize the phone with **ARCore Geospatial (VPS)** → camera latitude /
   longitude / ellipsoidal altitude / orientation, with accuracies.
2. Estimate **how far the user is looking** (depth at the screen center and,
   when available, a dense depth map).
3. Users post short comments. A comment stores the poster's geo pose, view
   direction and the measured depth ("projection distance"). Its 3D
   *projection point* = poster position + view direction × distance.
4. Other users nearby: when a comment's projection point is inside their view
   and not hidden behind nearer geometry, it "HITs" and flows on screen as a
   vertical, Niconico-style stream (bottom → top, right-most column first).

## 2. Module layout

```
ios/
  project.yml                      XcodeGen spec (generate Demotape.xcodeproj)
  Config/                          xcconfig (Secrets.xcconfig is git-ignored)
  Demotape/                        app target (UIKit/SwiftUI/ARKit/ARCore/Firebase/CoreML)
  Packages/DemotapeCore/           pure-Swift package: Foundation only, no simd/ARKit
    Sources/DemotapeCore/
    Tests/DemotapeCoreTests/
tools/reference/                   Python reference implementations + tests (CI-able
                                   on Linux; mirror the Swift algorithms 1:1)
firebase/                          firestore.rules, firestore.indexes.json, firebase.json
scripts/                           fetch_depth_model.sh, bootstrap.sh
```

`DemotapeCore` must compile on Linux (`swift test`) and on iOS. **Only
`import Foundation`.** No `simd`, no `CoreGraphics`, no `CGFloat`, no
`os.log`. Swift tools 5.9, Swift 5 language mode (no strict-concurrency errors).
All public types are value types unless noted; no global mutable state.

## 3. Conventions (read carefully — the Unity version had sign bugs here)

| Thing | Convention |
|---|---|
| Geodetic | WGS84. `altitude` = **ellipsoidal** height (what ARCore returns). Never mix in geoid/MSL. |
| Local frame | **ENU**: `x = East, y = North, z = Up`, meters, right-handed. Computed via ECEF (not flat-earth). |
| ARCore orientation | `GARGeospatialTransform.eastUpSouthQTarget`: rotates vectors from the **camera frame** to **EUS** (`x=East, y=Up, z=South`). The app derives the camera pose with `garSession.geospatialTransform(transform: frame.camera.transform)` so the target frame is *by construction* ARKit's sensor camera frame (the axes behind `cameraGeospatialTransform` are not documented as sensor vs display). Accuracies come from `cameraGeospatialTransform`. |
| Camera frame | ARKit/ARCore camera: `+X right, +Y up, +Z backward` in the **sensor (landscape-right) image orientation**. Forward = `-Z`. |
| EUS ↔ ENU | `enu = (eus.x, -eus.z, eus.y)`; `eus = (enu.x, enu.z, -enu.y)` |
| Heading | degrees `[0, 360)`, 0 = North, 90 = East (clockwise from north). Derived from the camera forward vector, **not** Euler angles. |
| Elevation | degrees `[-90, 90]`, **positive = looking up**. |
| Legacy `pitch` (Firestore, Unity data) | Unity camera `eulerAngles.x` → **positive = looking down**. `elevation = -pitch`. |
| Image coords | `NormalizedPoint(u, v)` in `[0,1]`, origin top-left of the **sensor image** (landscape-right, same as `ARFrame.capturedImage`), `v` grows downward. |
| Depth | `range` = Euclidean distance from camera center along the ray (m). `z` = depth along the optical axis (m). `range = z * sqrt(1 + x_n^2 + y_n^2)` where `(x_n, y_n)` are normalized camera-plane coords. |

## 4. DemotapeCore public API (contract)

### 4.1 Math & geodesy (`Geodesy.swift`, `Vector.swift`)

```swift
public struct Vec3: Equatable, Codable {
    public var x: Double; public var y: Double; public var z: Double
    public init(_ x: Double, _ y: Double, _ z: Double)
    public static let zero: Vec3
    public static func + (a: Vec3, b: Vec3) -> Vec3
    public static func - (a: Vec3, b: Vec3) -> Vec3
    public static func * (a: Vec3, s: Double) -> Vec3
    public static prefix func - (a: Vec3) -> Vec3
    public func dot(_ o: Vec3) -> Double
    public func cross(_ o: Vec3) -> Vec3
    public var length: Double { get }
    public var normalized: Vec3 { get }          // returns .zero for zero-length input
}

public struct Quat: Equatable, Codable {         // unit quaternion, Hamilton convention
    public var x: Double; public var y: Double; public var z: Double; public var w: Double
    public init(x: Double, y: Double, z: Double, w: Double)
    public static let identity: Quat
    public init(axis: Vec3, angleRadians: Double)
    public var conjugate: Quat { get }
    public var normalized: Quat { get }
    public static func * (a: Quat, b: Quat) -> Quat
    public func act(_ v: Vec3) -> Vec3            // rotate v by self
}

public struct GeoCoordinate: Equatable, Codable {
    public var latitude: Double                   // degrees
    public var longitude: Double                  // degrees
    public var altitude: Double                   // WGS84 ellipsoidal meters
    public init(latitude: Double, longitude: Double, altitude: Double)
    public var isValid: Bool { get }              // finite, |lat|<=90, |lon|<=180, not (0,0)
}

public enum Geodesy {
    public static let wgs84A: Double              // 6378137.0
    public static let wgs84F: Double              // 1/298.257223563
    public static func ecef(_ c: GeoCoordinate) -> Vec3
    public static func geodetic(fromECEF p: Vec3) -> GeoCoordinate
    /// ENU vector of `target` as seen from `origin` (meters).
    public static func enu(of target: GeoCoordinate, from origin: GeoCoordinate) -> Vec3
    /// Inverse of `enu(of:from:)`.
    public static func coordinate(atENU offset: Vec3, from origin: GeoCoordinate) -> GeoCoordinate
    /// Great-circle distance on the mean sphere (R = 6371008.8 m), horizontal only.
    public static func haversineDistance(_ a: GeoCoordinate, _ b: GeoCoordinate) -> Double
    /// Unit ENU direction for heading (0=N, 90=E) and elevation (+up), degrees.
    public static func direction(headingDegrees: Double, elevationDegrees: Double) -> Vec3
    /// Inverse of `direction`. Heading in [0,360); for |elevation|≈90 heading is 0.
    public static func headingElevation(of enuDirection: Vec3) -> (heading: Double, elevation: Double)
    public static func eusToENU(_ v: Vec3) -> Vec3
    public static func enuToEUS(_ v: Vec3) -> Vec3
}
```

### 4.2 Camera (`Camera.swift`)

```swift
public struct NormalizedPoint: Equatable, Codable {
    public var u: Double; public var v: Double
    public init(u: Double, v: Double)
    public static let center: NormalizedPoint      // (0.5, 0.5)
    public var isInsideImage: Bool { get }         // 0...1 both
}

/// Pinhole intrinsics in pixels of the sensor image (ARCamera.intrinsics + imageResolution).
public struct CameraIntrinsics: Equatable, Codable {
    public var fx: Double; public var fy: Double; public var cx: Double; public var cy: Double
    public var width: Double; public var height: Double
    public init(fx: Double, fy: Double, cx: Double, cy: Double, width: Double, height: Double)
    /// Camera-frame point (+X right, +Y up, +Z back) → normalized image point; nil if behind camera (z >= 0).
    public func project(_ p: Vec3) -> NormalizedPoint?
    /// Unit ray direction in camera frame through a normalized image point (z < 0).
    public func rayDirection(through n: NormalizedPoint) -> Vec3
    /// Multiplier k so that range = z * k for that pixel.
    public func rangePerDepth(at n: NormalizedPoint) -> Double
    /// Horizontal / vertical field of view in degrees.
    public var horizontalFOVDegrees: Double { get }
    public var verticalFOVDegrees: Double { get }
}

/// Camera pose in the world from ARCore Geospatial.
public struct GeoCameraPose: Equatable, Codable {
    public var coordinate: GeoCoordinate
    public var eastUpSouthFromCamera: Quat        // GARGeospatialTransform.eastUpSouthQTarget
    public var horizontalAccuracy: Double         // meters (68% radius)
    public var verticalAccuracy: Double           // meters
    public var yawAccuracyDegrees: Double         // degrees
    public init(coordinate: GeoCoordinate, eastUpSouthFromCamera: Quat,
                horizontalAccuracy: Double, verticalAccuracy: Double, yawAccuracyDegrees: Double)
    public var forwardENU: Vec3 { get }           // camera -Z in ENU, unit
    public var upENU: Vec3 { get }                // camera +Y in ENU, unit
    public var headingDegrees: Double { get }
    public var elevationDegrees: Double { get }
    /// ENU offset from the camera → camera-frame vector.
    public func cameraVector(fromENU v: Vec3) -> Vec3
    /// Camera-frame vector → ENU offset from the camera.
    public func enuVector(fromCamera v: Vec3) -> Vec3
}
```

### 4.3 Geohash (`Geohash.swift`)

```swift
public enum Geohash {
    public static func encode(latitude: Double, longitude: Double, precision: Int) -> String
    public static func bounds(of hash: String) -> (minLat: Double, maxLat: Double, minLon: Double, maxLon: Double)?
    /// The 8 neighbours (N, NE, E, SE, S, SW, W, NW). Handles longitude wrap.
    public static func neighbors(of hash: String) -> [String]
    /// Firestore range queries (start inclusive, end exclusive) whose union covers
    /// a circle of `radiusMeters` around the center (geofire-common semantics:
    /// pick the precision whose cell is >= radius, query that cell + 8 neighbours,
    /// dedupe). `end` = start + "~".
    public static func queryBounds(latitude: Double, longitude: Double, radiusMeters: Double) -> [(start: String, end: String)]
}
```

### 4.4 Comments (`Comment.swift`)

```swift
public struct Comment: Identifiable, Equatable {
    public var id: String                         // commentId (32 hex, GUID w/o dashes) — NOT the Firestore doc id
    public var text: String
    public var origin: GeoCoordinate              // poster camera position
    public var headingDegrees: Double
    public var elevationDegrees: Double           // + up
    public var projectionDistance: Double?        // meters along view ray; nil = unknown
    public var geohash: String                    // precision 9 of origin
    public var createdAt: Date?
    public var userId: String
    public var depthSource: String?               // DepthSourceKind.rawValue when known
    public var schemaVersion: Int                 // 1 = legacy Unity, 2 = this app
    public init(...)                              // memberwise, all fields
    /// origin + direction * (projectionDistance ?? fallback)
    public func projectionPoint(fallbackDistance: Double) -> GeoCoordinate
}

public enum CommentSchema {
    public static let collection = "comments"
    public static let currentVersion = 2
    public static let maxTextLength = 120          // characters after trimming
    public static let maxProjectionDistance = 150.0
    /// Trims whitespace/newlines; nil if empty or too long.
    public static func sanitize(text: String) -> String?
    /// Build a new comment from the current pose + measured distance.
    public static func make(text: String, pose: GeoCameraPose, projectionDistance: Double?,
                            depthSource: String?, userId: String, now: Date, id: String) -> Comment?
    /// Firestore document → Comment. Accepts legacy v1 docs (pitch positive-down,
    /// projectionDistance <= 0 meaning unknown, numbers as Int/Double/NSNumber,
    /// missing fields). `createdAt` is passed separately because the
    /// Firestore Timestamp type lives in the app layer.
    public static func decode(_ data: [String: Any], createdAt: Date?) -> Comment?
    /// Comment → Firestore fields (no timestamp; the app adds FieldValue.serverTimestamp()).
    /// Writes both `elevation` (+up) and legacy `pitch` (= -elevation) and `schemaVersion`.
    /// `projectionDistance` is written as -1 when nil (legacy compatible).
    public static func encode(_ c: Comment) -> [String: Any]
}
```

Firestore document fields (v2): `comment, commentId, userId, latitude, longitude,
altitude, heading, pitch, elevation, projectionDistance, depthSource, geohash,
schemaVersion, timestamp (server)`.

### 4.5 HIT detection (`HitDetection.swift`)

```swift
public struct HitConfig: Equatable {
    public var halfFOVDegrees: Double = 30        // cone around camera forward
    public var maxViewDistance: Double = 120
    public var fallbackProjectionDistance: Double = 20
    public var occlusionRatio: Double = 1.2       // visible if dist <= sceneDepth * ratio + margin
    public var occlusionMargin: Double = 1.5
    public var rehitInterval: TimeInterval = 10
    public init()
}

public struct HitResult: Equatable {
    public var commentID: String
    public var isHit: Bool
    public var distance: Double                   // camera → projection point, meters
    public var angleDegrees: Double               // from camera forward
    public var imagePoint: NormalizedPoint?       // where it projects (if intrinsics given)
    public var occluded: Bool                     // true when depth says something is in front
}

public struct HitDetector {
    public var config: HitConfig
    public init(config: HitConfig = HitConfig())
    /// `sceneRange(n)` returns metric range at a normalized image point or nil.
    /// Rules: dist <= maxViewDistance AND angle <= halfFOV AND
    ///        (no depth available at its image point OR dist <= range*ratio + margin).
    /// When `intrinsics` is nil, uses `centerRange` for the occlusion test.
    public func evaluate(comments: [Comment], camera: GeoCameraPose,
                         intrinsics: CameraIntrinsics?, centerRange: Double?,
                         sceneRange: (NormalizedPoint) -> Double?) -> [HitResult]
}

/// Turns per-frame hits into "show now" events with a re-hit cooldown.
public struct HitScheduler {
    public var rehitInterval: TimeInterval
    public init(rehitInterval: TimeInterval)
    /// Returns ids that should start streaming now. Forget ids not in `knownIDs`.
    public mutating func update(results: [HitResult], knownIDs: Set<String>, now: Date) -> [String]
    public func lastShown(_ id: String) -> Date?
}
```

### 4.6 Depth (`Depth*.swift`)

```swift
public enum DepthSourceKind: String, Codable, CaseIterable {
    case lidar, arRaycast, streetscape, monocular, featurePoint   // featurePoint added 2026-12 (§4.9)
}

public struct DepthMeasurement: Equatable {
    public var kind: DepthSourceKind
    public var range: Double                       // meters along the ray
    public var sigma: Double                       // 1-sigma meters
    public init(kind: DepthSourceKind, range: Double, sigma: Double)
}

public enum DepthNoiseModel {
    /// Default 1-sigma for a source at a range. `geoHorizontalAccuracy` matters for streetscape.
    public static func sigma(kind: DepthSourceKind, range: Double, geoHorizontalAccuracy: Double?,
                             fitRelativeError: Double?) -> Double
    /// Valid working ranges (meters) per source; measurements outside are dropped.
    public static func validRange(kind: DepthSourceKind) -> ClosedRange<Double>
}

public struct FusedDepth: Equatable {
    public var range: Double
    public var sigma: Double
    public var primary: DepthSourceKind            // largest weight
    public var contributors: [DepthSourceKind]
}

public enum DepthFusion {
    /// Robust inverse-variance fusion: drop invalid/out-of-range, weighted median,
    /// reject > 3 sigma (combined) from median, then inverse-variance mean.
    public static func fuse(_ ms: [DepthMeasurement]) -> FusedDepth?
}

/// Relative depth map from the monocular network (sensor orientation, row-major).
public struct RelativeDepthMap {
    public let width: Int; public let height: Int
    public let values: [Float]
    public init(width: Int, height: Int, values: [Float])
    public func sample(_ n: NormalizedPoint) -> Float?   // bilinear, nil outside / non-finite
}

/// Metric anchor for scale alignment: network value at a pixel + known metric z-depth.
public struct DepthAnchor: Equatable {
    public var point: NormalizedPoint
    public var metricDepth: Double                 // z (optical axis), meters
    public var weight: Double                      // 0...1 confidence
    public var kind: DepthSourceKind
    public init(point: NormalizedPoint, metricDepth: Double, weight: Double, kind: DepthSourceKind)
}

public enum RelativeDepthModel: String, Codable { case inverseDepth, depth }

public struct ScaleFit: Equatable {
    public var model: RelativeDepthModel           // inverseDepth: 1/z = a*r + b ; depth: z = a*r + b
    public var a: Double; public var b: Double
    public var relativeRMSE: Double                // RMS of (z_pred - z)/z over inliers
    public var inlierCount: Int
    public func metricDepth(relative r: Double) -> Double?   // nil if non-positive / non-finite
}

/// Robust (IRLS + Huber) affine alignment of the network output to metric anchors,
/// trying both models and keeping the one with lower error; temporally smoothed.
public final class MonocularScaleAligner {
    public var minAnchors: Int = 8
    public var smoothing: Double = 0.3             // EMA weight of the new fit
    public var maxAcceptableRelativeRMSE: Double = 0.35
    public init()
    public private(set) var current: ScaleFit?
    /// Fit from anchors sampled on `map`; updates `current` if acceptable. Returns the raw fit.
    @discardableResult
    public func update(map: RelativeDepthMap, anchors: [DepthAnchor]) -> ScaleFit?
    public func reset()
    /// Metric z-depth at a point using `current`.
    public func metricDepth(map: RelativeDepthMap, at n: NormalizedPoint) -> Double?
}
```

### 4.7 Localization gate & rate control (`Localization.swift`, `RateControl.swift`)

```swift
public struct LocalizationThresholds: Equatable {
    public var enterHorizontal: Double = 10, exitHorizontal: Double = 20      // meters
    public var enterYaw: Double = 15, exitYaw: Double = 25                    // degrees
    public init()
}
/// Hysteresis like Google's sample: becomes localized when both accuracies are
/// below the enter thresholds; loses it when either exceeds the exit thresholds.
public struct LocalizationGate {
    public var thresholds: LocalizationThresholds
    public private(set) var isLocalized: Bool
    public init(thresholds: LocalizationThresholds = LocalizationThresholds())
    public mutating func update(horizontalAccuracy: Double, yawAccuracyDegrees: Double, tracking: Bool) -> Bool
    public mutating func reset()
}

public enum PerformanceTier: Int, Comparable { case full = 0, reduced = 1, minimal = 2 }
/// Maps ProcessInfo.ThermalState.rawValue (0 nominal … 3 critical) + low-power flag to a tier.
public enum PerformancePolicy {
    public static func tier(thermalStateRaw: Int, lowPowerMode: Bool) -> PerformanceTier
    /// Minimum seconds between runs of each job at a tier.
    public static func interval(_ job: PeriodicJob, tier: PerformanceTier) -> TimeInterval
}
public enum PeriodicJob: CaseIterable { case monocularDepth, streetscapeGrid, centerDepth, hitTest, debugText, lidarSample }
public struct RateGate {
    public init()
    /// true (and records `now`) if at least `interval` passed since the last true.
    public mutating func shouldRun(now: TimeInterval, interval: TimeInterval) -> Bool
}
```

### 4.8 Comment stream layout (`StreamLayout.swift`)

```swift
public struct StreamLayoutConfig: Equatable {
    public var columnCount: Int = 10
    public var duration: TimeInterval = 5          // seconds to cross the screen
    public var gap: Double = 12                    // points between consecutive comments in a lane
    public var screenHeight: Double
    public init(screenHeight: Double)
}
public struct StreamPlacement: Equatable {
    public var key: String                         // unique per showing: "\(commentID)@\(startTime)"
    public var lane: Int                           // 0 = right-most column
    public var startTime: TimeInterval
    public var height: Double                      // text block height (points)
    public var speed: Double                       // points / second = (screenHeight + height) / duration
    public var endTime: TimeInterval { get }       // startTime + duration
    /// Top edge (distance from screen bottom, points); starts at 0 (just below), ends at screenHeight + height.
    public func topEdge(at t: TimeInterval) -> Double
}
/// Lane allocator. A new item may use a lane only if, for the whole time both are
/// on screen, its top edge stays at least `gap` below the previous item's bottom
/// edge (linear motion → check t=start and t=prev.endTime). If no lane is free,
/// use the lane whose last item frees up earliest. Never re-places a key twice.
public final class StreamLayoutEngine {
    public init(config: StreamLayoutConfig)
    public var config: StreamLayoutConfig
    public func place(key: String, height: Double, at time: TimeInterval) -> StreamPlacement
    public func prune(now: TimeInterval)           // drop finished items
    public var active: [StreamPlacement] { get }
}
public enum VerticalText {
    public static let defaultRotated: Set<Character>   // ー − ‐ 〜 ～ ＜ ＞ （ ） ( ) < > - ~ 「 」 『 』 … ‥ ＝ =
    /// Split into display glyphs (grapheme clusters) with a rotate flag.
    public static func glyphs(_ s: String, rotated: Set<Character> = defaultRotated) -> [(glyph: String, rotate: Bool)]
}
```

### 4.9 Transparent surfaces / glass (`Transparency.swift`) — added 2026-12

Problem seen on device: with glass in front of the camera, LiDAR and ARKit plane
raycasts return the **glass** distance. `DepthFusion` then picks that precise near
hit and rejects the (correct) far evidence, and glass anchors also skew the
monocular scale fit. Fix: compare glass-sensitive sources against *independent*
evidence that glass does not fool, and fall back to the image depth.

* Glass-sensitive kinds: `.lidar`, `.arRaycast` (ARKit plane / estimated-plane hits).
* Independent kinds: `.featurePoint` (ARKit raw feature points — VIO triangulates the
  textured scene *behind* clean glass), `.streetscape`, and the monocular range
  computed from a fit that used **only independent anchors**.

```swift
// DepthSourceKind gains a case (appended, so existing raw values/order stay):
//   case lidar, arRaycast, streetscape, monocular, featurePoint
// DepthNoiseModel: featurePoint sigma = 0.05 + 0.03*r + 0.002*r*r, validRange 0.2...80.
// Feature-point anchors MUST be tagged .featurePoint (they were .arRaycast).

public struct TransparencyConfig: Equatable {
    public var ratio: Double = 1.6            // far must exceed near * ratio ...
    public var minGap: Double = 1.0           // ... and near + minGap (meters)
    public var holdSeconds: TimeInterval = 1.5
    public var centerRadius: Double = 0.12    // normalized radius around the image center
    public var minCenterFeaturePoints: Int = 3
    public init()
}

public enum TransparencyRule {
    public static let glassSensitiveKinds: Set<DepthSourceKind>   // [.lidar, .arRaycast]
    public static let independentKinds: Set<DepthSourceKind>      // [.featurePoint, .streetscape]
    /// near (glass-sensitive) vs far (independent) ranges — same quantity (both range or both z).
    public static func isTransparentHit(near: Double, far: Double, config: TransparencyConfig) -> Bool
        // far > near * ratio && far - near > minGap, all finite and > 0
    /// Median range of `.featurePoint` anchors within `centerRadius` of the image center
    /// (z converted to range with `intrinsics.rangePerDepth`); nil if fewer than minCenterFeaturePoints.
    public static func centerFeatureRange(anchors: [DepthAnchor], intrinsics: CameraIntrinsics,
                                          config: TransparencyConfig) -> Double?
    /// Drops glass-sensitive anchors that `independentFit` says are transparent hits at their pixel
    /// (anchor.metricDepth vs independentFit.metricDepth(relative: map.sample(point))).
    /// Keeps everything when `independentFit` is nil.
    public static func filterAnchors(_ anchors: [DepthAnchor], map: RelativeDepthMap,
                                     independentFit: ScaleFit?, config: TransparencyConfig)
        -> (kept: [DepthAnchor], rejected: Int)
}

public struct TransparencyVerdict: Equatable {
    public var isTransparent: Bool            // includes the hold period
    public var nearRange: Double?             // min of the glass-sensitive center ranges
    public var farEstimate: Double?           // median of the independent center ranges
    public var evidence: [DepthSourceKind]    // kinds that formed farEstimate
}

public struct TransparencyDetector {
    public var config: TransparencyConfig
    public init(config: TransparencyConfig = TransparencyConfig())
    public private(set) var isTransparent: Bool
    /// `measurements`: center measurements of any kinds (lidar/arRaycast/streetscape/featurePoint/monocular).
    /// The monocular one must come from the independent fit. Transparent when isTransparentHit(near:min, far:median);
    /// stays transparent for `holdSeconds` after the last positive frame. Non-finite `now` → no state change.
    public mutating func update(measurements: [DepthMeasurement], now: TimeInterval) -> TransparencyVerdict
    public mutating func reset()
}

// MonocularScaleAligner gains a non-mutating fit (same algorithm as update, no EMA, no state):
//     public func fit(map: RelativeDepthMap, anchors: [DepthAnchor]) -> ScaleFit?
// HitResult gains `relativeBearingDegrees: Double` (−180...180, + = right/clockwise of the camera
// heading; from forwardENU and the ENU offset, independent of device roll). Init param added last
// with default 0 so existing call sites compile.
```

App wiring (DepthEngine, per mono job): independent anchors = kinds in `independentKinds`;
`indep = aligner.fit(map, independentAnchors)`; `filterAnchors(all, map, indep)` → `aligner.update(map, kept)`.
Center: detector gets lidar, arRaycast, streetscape, featurePoint (`centerFeatureRange`) and the monocular
range from `indep` (fallback: `aligner.current`). If `verdict.isTransparent`, fusion excludes
`glassSensitiveKinds`. HIT per-pixel lookup: if the snapshot is transparent, skip LiDAR; otherwise if LiDAR
and mono both exist and `isTransparentHit(near: lidar, far: mono)`, use mono.

### 4.10 Debug comment markers (app only)

In the debug states, every loaded comment's projection point is drawn as a dot where the
HIT logic thinks it is (same math as `HitDetector`): orange = HIT, white = in view and
visible, gray ring = occluded; label = first characters + distance. Comments outside the
image get edge counters on the left/right (from `relativeBearingDegrees`). Image → view
mapping uses `ARFrame.displayTransform(for: .portrait, viewportSize:)` captured per frame
while markers are shown. Updated ≤ 30 Hz, only while visible.

## 5. iOS app (ios/Demotape)

* **ARSessionController** — owns `ARView` (RealityKit, `automaticallyConfigureSession = false`,
  expensive render options off), runs `ARWorldTrackingConfiguration`
  (`worldAlignment = .gravity`, horizontal+vertical planes, `.sceneDepth` +
  `.smoothedSceneDepth` when supported), creates the `GARSession`
  (geospatial + streetscape geometry enabled), feeds every `ARFrame` to
  `garSession.update(_:)`. Never retains `ARFrame`s. Handles interruption,
  app background/foreground, and a manual "relocalize" (`run(.resetTracking)`).
* **DepthEngine** — on a serial background queue, rate-limited by
  `PerformancePolicy`: LiDAR sampler, ARKit raycast (center), Streetscape raycasts
  (center + 5×4 grid), CoreML Depth Anything V2 (one inference in flight),
  scale alignment from anchors (LiDAR, ARKit raw feature points, Streetscape hits,
  ARKit raycasts), center fusion → publishes `DepthSnapshot` (fused center range,
  per-source values, scale fit, current relative map) to the main thread.
* **CommentRepository** — Firestore. Snapshot listeners on `Geohash.queryBounds`
  ranges (re-subscribe only when the center cell / bounds change), dedupe,
  radius filter, anonymous auth (optional), offline cache size cap.
* **CommentStore / HitLoop** — 10 Hz HIT evaluation → `HitScheduler` → stream view.
* **UI** — SwiftUI shell; comment stream is a UIKit view using Core Animation
  (one `CATextLayer`-backed view per showing, removed on completion; pooled).
  Debug overlay cycles: hidden → info+list → info+list+depth visualization
  (Streetscape meshes + depth heatmap thumbnail).

## 6. Why this fixes the reported problems

| Problem | Unity cause | Native fix |
|---|---|---|
| Crashes / heavy | 2 Cesium tilesets × 512 MB cache + physics meshes; one tileset mis-configured (ion asset 0); TMP objects re-created & destroyed every frame for every finished comment; per-frame `Debug.Log`, string building, TMP mesh rebuilds; `SampleHeightMostDetailed` every 2 s | No Cesium/Unity runtime; Core Animation stream; rate-limited & thermal-aware jobs; one CoreML inference in flight |
| Model drifts from reality | Georeference set **once** at ≤10 m horizontal accuracy (yaw accuracy ignored) and never updated; VIO drift accumulates | ARCore Streetscape Geometry lives in the tracked AR world and is re-posed by ARCore as VPS refines; no app-side frozen alignment |
| Cesium logo | Required by Cesium ion terms | Cesium not used |
| 2D depth | — | Depth Anything V2 (CoreML) + metric scale alignment from VIO/LiDAR/Streetscape anchors |
