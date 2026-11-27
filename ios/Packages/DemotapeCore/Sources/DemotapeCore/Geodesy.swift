import Foundation

/// WGS84 geodetic coordinate. `altitude` is the ELLIPSOIDAL height (what ARCore
/// Geospatial returns) — never geoid / MSL.
public struct GeoCoordinate: Equatable, Codable, Sendable {
    public var latitude: Double
    public var longitude: Double
    public var altitude: Double

    public init(latitude: Double, longitude: Double, altitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
        self.altitude = altitude
    }

    /// Finite, |lat| <= 90, |lon| <= 180 and not the (0, 0) "null island" placeholder.
    public var isValid: Bool {
        if !latitude.isFinite || !longitude.isFinite || !altitude.isFinite {
            return false
        }
        if abs(latitude) > 90 || abs(longitude) > 180 {
            return false
        }
        if latitude == 0 && longitude == 0 {
            return false
        }
        return true
    }
}

public enum Geodesy {
    public static let wgs84A: Double = 6378137.0
    public static let wgs84F: Double = 1.0 / 298.257223563

    /// First eccentricity squared.
    static let wgs84E2: Double = (1.0 / 298.257223563) * (2.0 - 1.0 / 298.257223563)
    /// Semi-minor axis.
    static let wgs84B: Double = 6378137.0 * (1.0 - 1.0 / 298.257223563)
    /// Mean sphere radius used by `haversineDistance`.
    static let meanEarthRadius: Double = 6371008.8

    static func radians(_ degrees: Double) -> Double {
        return degrees * Double.pi / 180.0
    }

    static func degrees(_ radians: Double) -> Double {
        return radians * 180.0 / Double.pi
    }

    public static func ecef(_ c: GeoCoordinate) -> Vec3 {
        let lat = radians(c.latitude)
        let lon = radians(c.longitude)
        let h = c.altitude
        let s = sin(lat)
        let co = cos(lat)
        let n = wgs84A / sqrt(1.0 - wgs84E2 * s * s)
        return Vec3(
            (n + h) * co * cos(lon),
            (n + h) * co * sin(lon),
            (n * (1.0 - wgs84E2) + h) * s
        )
    }

    /// Height above the ellipsoid for a latitude estimate (numerically stable at any latitude).
    private static func height(r: Double, z: Double, latitude lat: Double) -> Double {
        let s = sin(lat)
        let co = cos(lat)
        let n = wgs84A / sqrt(1.0 - wgs84E2 * s * s)
        if abs(co) >= abs(s) {
            return r / co - n
        }
        return z / s - n * (1.0 - wgs84E2)
    }

    /// Iterative ECEF → geodetic; converges to well below 1 mm from deep underground to orbit.
    public static func geodetic(fromECEF p: Vec3) -> GeoCoordinate {
        let r = sqrt(p.x * p.x + p.y * p.y)
        if r < 1e-9 {
            // On the polar axis: longitude is undefined (0 by convention).
            return GeoCoordinate(latitude: p.z >= 0 ? 90.0 : -90.0, longitude: 0.0, altitude: abs(p.z) - wgs84B)
        }
        let lon = atan2(p.y, p.x)
        var lat = atan2(p.z, r * (1.0 - wgs84E2))
        for _ in 0..<12 {
            let s = sin(lat)
            let n = wgs84A / sqrt(1.0 - wgs84E2 * s * s)
            let h = height(r: r, z: p.z, latitude: lat)
            let next = atan2(p.z, r * (1.0 - wgs84E2 * n / (n + h)))
            let done = abs(next - lat) < 1e-15
            lat = next
            if done {
                break
            }
        }
        let h = height(r: r, z: p.z, latitude: lat)
        return GeoCoordinate(latitude: degrees(lat), longitude: degrees(lon), altitude: h)
    }

    /// ENU vector of `target` as seen from `origin` (meters).
    public static func enu(of target: GeoCoordinate, from origin: GeoCoordinate) -> Vec3 {
        let d = ecef(target) - ecef(origin)
        let lat = radians(origin.latitude)
        let lon = radians(origin.longitude)
        let sl = sin(lat)
        let cl = cos(lat)
        let so = sin(lon)
        let co = cos(lon)
        let e = -so * d.x + co * d.y
        let n = -sl * co * d.x - sl * so * d.y + cl * d.z
        let u = cl * co * d.x + cl * so * d.y + sl * d.z
        return Vec3(e, n, u)
    }

    /// Inverse of `enu(of:from:)`.
    public static func coordinate(atENU offset: Vec3, from origin: GeoCoordinate) -> GeoCoordinate {
        let lat = radians(origin.latitude)
        let lon = radians(origin.longitude)
        let sl = sin(lat)
        let cl = cos(lat)
        let so = sin(lon)
        let co = cos(lon)
        let e = offset.x
        let n = offset.y
        let u = offset.z
        let dx = -so * e - sl * co * n + cl * co * u
        let dy = co * e - sl * so * n + cl * so * u
        let dz = cl * n + sl * u
        return geodetic(fromECEF: ecef(origin) + Vec3(dx, dy, dz))
    }

    /// Great-circle distance on the mean sphere (R = 6371008.8 m), horizontal only.
    public static func haversineDistance(_ a: GeoCoordinate, _ b: GeoCoordinate) -> Double {
        let la1 = radians(a.latitude)
        let la2 = radians(b.latitude)
        let dLat = la2 - la1
        let dLon = radians(b.longitude - a.longitude)
        let s1 = sin(dLat / 2.0)
        let s2 = sin(dLon / 2.0)
        let h = s1 * s1 + cos(la1) * cos(la2) * s2 * s2
        let clamped = Swift.min(1.0, Swift.max(0.0, h))
        return 2.0 * meanEarthRadius * asin(sqrt(clamped))
    }

    /// Unit ENU direction for heading (0=N, 90=E) and elevation (+up), degrees.
    public static func direction(headingDegrees: Double, elevationDegrees: Double) -> Vec3 {
        let h = radians(headingDegrees)
        let e = radians(elevationDegrees)
        let ce = cos(e)
        return Vec3(ce * sin(h), ce * cos(h), sin(e))
    }

    /// Inverse of `direction`. Heading in [0,360); for |elevation|≈90 heading is 0.
    /// A zero-length input gives (0, 0).
    public static func headingElevation(of enuDirection: Vec3) -> (heading: Double, elevation: Double) {
        let n = enuDirection.normalized
        if n == Vec3.zero {
            return (heading: 0.0, elevation: 0.0)
        }
        let elevation = degrees(asin(Swift.min(1.0, Swift.max(-1.0, n.z))))
        if sqrt(n.x * n.x + n.y * n.y) < 1e-9 {
            return (heading: 0.0, elevation: elevation)
        }
        var heading = degrees(atan2(n.x, n.y))
        if heading < 0 {
            heading += 360.0
        }
        if heading >= 360.0 {
            heading = 0.0
        }
        return (heading: heading, elevation: elevation)
    }

    public static func eusToENU(_ v: Vec3) -> Vec3 {
        return Vec3(v.x, -v.z, v.y)
    }

    public static func enuToEUS(_ v: Vec3) -> Vec3 {
        return Vec3(v.x, v.z, -v.y)
    }
}
