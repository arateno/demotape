import Foundation

/// A posted comment: the poster's geo pose, view direction and measured distance.
public struct Comment: Identifiable, Equatable, Sendable {
    /// commentId (32 hex, GUID w/o dashes) — NOT the Firestore doc id.
    public var id: String
    public var text: String
    /// Poster camera position.
    public var origin: GeoCoordinate
    public var headingDegrees: Double
    /// Positive = up.
    public var elevationDegrees: Double
    /// Meters along the view ray; nil = unknown.
    public var projectionDistance: Double?
    /// Precision 9 of `origin`.
    public var geohash: String
    public var createdAt: Date?
    public var userId: String
    /// `DepthSourceKind.rawValue` when known.
    public var depthSource: String?
    /// 1 = legacy Unity, 2 = this app.
    public var schemaVersion: Int

    public init(id: String, text: String, origin: GeoCoordinate, headingDegrees: Double,
                elevationDegrees: Double, projectionDistance: Double?, geohash: String,
                createdAt: Date?, userId: String, depthSource: String?, schemaVersion: Int) {
        self.id = id
        self.text = text
        self.origin = origin
        self.headingDegrees = headingDegrees
        self.elevationDegrees = elevationDegrees
        self.projectionDistance = projectionDistance
        self.geohash = geohash
        self.createdAt = createdAt
        self.userId = userId
        self.depthSource = depthSource
        self.schemaVersion = schemaVersion
    }

    /// origin + direction * (projectionDistance ?? fallback).
    /// A non-positive / non-finite stored distance also uses the fallback.
    public func projectionPoint(fallbackDistance: Double) -> GeoCoordinate {
        var d = fallbackDistance
        if let pd = projectionDistance, pd.isFinite, pd > 0 {
            d = pd
        }
        let dir = Geodesy.direction(headingDegrees: headingDegrees, elevationDegrees: elevationDegrees)
        return Geodesy.coordinate(atENU: dir * d, from: origin)
    }
}

public enum CommentSchema {
    public static let collection = "comments"
    public static let currentVersion = 2
    public static let maxTextLength = 120
    public static let maxProjectionDistance = 150.0
    static let geohashPrecision = 9

    /// Trims whitespace/newlines; nil if empty or too long.
    public static func sanitize(text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed.count > maxTextLength {
            return nil
        }
        return trimmed
    }

    /// Build a new comment from the current pose + measured distance.
    /// nil if the text is invalid, `id` is empty or the pose is unusable.
    /// The distance is dropped when <= 0 / non-finite and clamped to `maxProjectionDistance`.
    public static func make(text: String, pose: GeoCameraPose, projectionDistance: Double?,
                            depthSource: String?, userId: String, now: Date, id: String) -> Comment? {
        guard let clean = sanitize(text: text) else {
            return nil
        }
        if id.isEmpty || !pose.coordinate.isValid {
            return nil
        }
        let look = Geodesy.headingElevation(of: pose.forwardENU)
        if !look.heading.isFinite || !look.elevation.isFinite {
            return nil
        }
        return Comment(
            id: id,
            text: clean,
            origin: pose.coordinate,
            headingDegrees: look.heading,
            elevationDegrees: look.elevation,
            projectionDistance: cleanDistance(projectionDistance),
            geohash: Geohash.encode(latitude: pose.coordinate.latitude,
                                    longitude: pose.coordinate.longitude,
                                    precision: geohashPrecision),
            createdAt: now,
            userId: userId,
            depthSource: depthSource,
            schemaVersion: currentVersion
        )
    }

    /// Firestore document → Comment. Accepts legacy v1 docs (pitch positive-down,
    /// projectionDistance <= 0 meaning unknown, numbers as Int/Double/NSNumber,
    /// missing optional fields). `createdAt` is passed separately because the
    /// Firestore Timestamp type lives in the app layer.
    ///
    /// Rejected (nil): missing/empty `commentId`, missing/blank `comment`,
    /// missing or invalid latitude/longitude/altitude, missing `heading`,
    /// neither `elevation` nor `pitch`.
    public static func decode(_ data: [String: Any], createdAt: Date?) -> Comment? {
        guard let id = string(data["commentId"]), !id.isEmpty else {
            return nil
        }
        guard let rawText = string(data["comment"]) else {
            return nil
        }
        var text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty {
            return nil
        }
        if text.count > maxTextLength {
            // Legacy documents had no length limit: truncate instead of dropping them.
            text = String(text.prefix(maxTextLength))
        }
        guard let latitude = number(data["latitude"]),
              let longitude = number(data["longitude"]),
              let altitude = number(data["altitude"]),
              let heading = number(data["heading"]) else {
            return nil
        }
        let origin = GeoCoordinate(latitude: latitude, longitude: longitude, altitude: altitude)
        if !origin.isValid {
            return nil
        }
        let elevation: Double
        if let e = number(data["elevation"]) {
            elevation = cleanElevation(e)
        } else if let pitch = number(data["pitch"]) {
            // Legacy Unity pitch: positive = looking DOWN.
            elevation = 0.0 - cleanElevation(pitch)
        } else {
            return nil
        }
        var geohash = string(data["geohash"]) ?? ""
        if geohash.isEmpty {
            geohash = Geohash.encode(latitude: latitude, longitude: longitude, precision: geohashPrecision)
        }
        var depthSource = string(data["depthSource"])
        if let s = depthSource, s.isEmpty {
            depthSource = nil
        }
        var schemaVersion = 1
        if let v = number(data["schemaVersion"]), abs(v) < 1e9 {
            schemaVersion = Int(v)
        }
        return Comment(
            id: id,
            text: text,
            origin: origin,
            headingDegrees: wrap360(heading),
            elevationDegrees: elevation,
            projectionDistance: cleanDistance(number(data["projectionDistance"])),
            geohash: geohash,
            createdAt: createdAt,
            userId: string(data["userId"]) ?? "",
            depthSource: depthSource,
            schemaVersion: schemaVersion
        )
    }

    /// Comment → Firestore fields (no timestamp; the app adds FieldValue.serverTimestamp()).
    /// Writes both `elevation` (+up) and legacy `pitch` (= -elevation) and `schemaVersion`
    /// (always `currentVersion`). `projectionDistance` is written as -1 when nil
    /// (legacy compatible). `depthSource` is omitted when nil.
    public static func encode(_ c: Comment) -> [String: Any] {
        var distance: Double = -1.0
        if let d = c.projectionDistance {
            distance = d
        }
        var out: [String: Any] = [:]
        out["comment"] = c.text
        out["commentId"] = c.id
        out["userId"] = c.userId
        out["latitude"] = c.origin.latitude
        out["longitude"] = c.origin.longitude
        out["altitude"] = c.origin.altitude
        out["heading"] = c.headingDegrees
        out["pitch"] = 0.0 - c.elevationDegrees
        out["elevation"] = c.elevationDegrees
        out["projectionDistance"] = distance
        out["geohash"] = c.geohash
        out["schemaVersion"] = currentVersion
        if let source = c.depthSource {
            out["depthSource"] = source
        }
        return out
    }

    // MARK: - Helpers

    /// Finite Double from a loosely typed Firestore value. Written as an explicit
    /// switch because on Linux an `Any` holding an `Int` does not bridge via `as? Double`.
    static func number(_ any: Any?) -> Double? {
        guard let value = any else {
            return nil
        }
        let d: Double
        switch value {
        case let v as Double:
            d = v
        case let v as Float:
            d = Double(v)
        case let v as Int:
            d = Double(v)
        case let v as Int64:
            d = Double(v)
        case let v as Int32:
            d = Double(v)
        case let v as UInt:
            d = Double(v)
        case let v as NSNumber:
            d = v.doubleValue
        case let v as String:
            guard let parsed = Double(v.trimmingCharacters(in: .whitespacesAndNewlines)) else {
                return nil
            }
            d = parsed
        default:
            return nil
        }
        return d.isFinite ? d : nil
    }

    static func string(_ any: Any?) -> String? {
        guard let value = any else {
            return nil
        }
        return value as? String
    }

    /// nil for unknown (nil, <= 0, non-finite); otherwise clamped to `maxProjectionDistance`.
    static func cleanDistance(_ d: Double?) -> Double? {
        guard let value = d, value.isFinite, value > 0 else {
            return nil
        }
        return Swift.min(value, maxProjectionDistance)
    }

    static func wrap360(_ degrees: Double) -> Double {
        var h = degrees.truncatingRemainder(dividingBy: 360.0)
        if h < 0 {
            h += 360.0
        }
        if h >= 360.0 {
            h = 0.0
        }
        return h
    }

    /// Wraps to (-180, 180] (Unity eulerAngles report 350 for -10), then clamps to ±90.
    static func cleanElevation(_ degrees: Double) -> Double {
        var e = degrees.truncatingRemainder(dividingBy: 360.0)
        if e > 180.0 {
            e -= 360.0
        } else if e <= -180.0 {
            e += 360.0
        }
        return Swift.min(90.0, Swift.max(-90.0, e))
    }
}
