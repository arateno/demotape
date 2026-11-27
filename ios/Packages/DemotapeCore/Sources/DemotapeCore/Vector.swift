import Foundation

/// 3-vector of doubles. The frame (ENU, EUS, camera, ECEF) is given by context;
/// see docs/ARCHITECTURE.md §3.
public struct Vec3: Equatable, Codable, Sendable {
    public var x: Double
    public var y: Double
    public var z: Double

    public init(_ x: Double, _ y: Double, _ z: Double) {
        self.x = x
        self.y = y
        self.z = z
    }

    public static let zero = Vec3(0, 0, 0)

    public static func + (a: Vec3, b: Vec3) -> Vec3 {
        return Vec3(a.x + b.x, a.y + b.y, a.z + b.z)
    }

    public static func - (a: Vec3, b: Vec3) -> Vec3 {
        return Vec3(a.x - b.x, a.y - b.y, a.z - b.z)
    }

    public static func * (a: Vec3, s: Double) -> Vec3 {
        return Vec3(a.x * s, a.y * s, a.z * s)
    }

    public static prefix func - (a: Vec3) -> Vec3 {
        return Vec3(-a.x, -a.y, -a.z)
    }

    public func dot(_ o: Vec3) -> Double {
        return x * o.x + y * o.y + z * o.z
    }

    public func cross(_ o: Vec3) -> Vec3 {
        return Vec3(y * o.z - z * o.y, z * o.x - x * o.z, x * o.y - y * o.x)
    }

    public var length: Double {
        return sqrt(x * x + y * y + z * z)
    }

    /// Unit vector; `.zero` for zero-length (or non-finite) input.
    public var normalized: Vec3 {
        let n = length
        if !(n > 0) || !n.isFinite {
            return Vec3.zero
        }
        return Vec3(x / n, y / n, z / n)
    }
}

/// Unit quaternion, Hamilton convention: `(a * b).act(v) == a.act(b.act(v))`.
public struct Quat: Equatable, Codable, Sendable {
    public var x: Double
    public var y: Double
    public var z: Double
    public var w: Double

    public init(x: Double, y: Double, z: Double, w: Double) {
        self.x = x
        self.y = y
        self.z = z
        self.w = w
    }

    public static let identity = Quat(x: 0, y: 0, z: 0, w: 1)

    /// Right-handed rotation of `angleRadians` about `axis` (need not be unit).
    /// A zero-length axis gives the identity.
    public init(axis: Vec3, angleRadians: Double) {
        let n = axis.normalized
        if n == Vec3.zero {
            self.init(x: 0, y: 0, z: 0, w: 1)
        } else {
            let s = sin(angleRadians / 2)
            self.init(x: n.x * s, y: n.y * s, z: n.z * s, w: cos(angleRadians / 2))
        }
    }

    public var conjugate: Quat {
        return Quat(x: -x, y: -y, z: -z, w: w)
    }

    /// Unit-length copy; identity for a zero / non-finite quaternion.
    public var normalized: Quat {
        let n = sqrt(x * x + y * y + z * z + w * w)
        if !(n > 0) || !n.isFinite {
            return Quat.identity
        }
        return Quat(x: x / n, y: y / n, z: z / n, w: w / n)
    }

    public static func * (a: Quat, b: Quat) -> Quat {
        return Quat(
            x: a.w * b.x + a.x * b.w + a.y * b.z - a.z * b.y,
            y: a.w * b.y - a.x * b.z + a.y * b.w + a.z * b.x,
            z: a.w * b.z + a.x * b.y - a.y * b.x + a.z * b.w,
            w: a.w * b.w - a.x * b.x - a.y * b.y - a.z * b.z
        )
    }

    /// Rotate `v` by this (unit) quaternion: `q * (v, 0) * q⁻¹`.
    public func act(_ v: Vec3) -> Vec3 {
        let u = Vec3(x, y, z)
        let t = u.cross(v) * 2.0
        return v + t * w + u.cross(t)
    }
}
