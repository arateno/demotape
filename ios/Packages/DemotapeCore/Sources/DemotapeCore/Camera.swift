import Foundation

/// Point in the SENSOR image (landscape-right, like `ARFrame.capturedImage`),
/// normalized to [0,1], origin top-left, `v` grows downward.
public struct NormalizedPoint: Equatable, Codable, Sendable {
    public var u: Double
    public var v: Double

    public init(u: Double, v: Double) {
        self.u = u
        self.v = v
    }

    public static let center = NormalizedPoint(u: 0.5, v: 0.5)

    public var isInsideImage: Bool {
        return u >= 0 && u <= 1 && v >= 0 && v <= 1
    }
}

/// Pinhole intrinsics in pixels of the sensor image (ARCamera.intrinsics + imageResolution).
public struct CameraIntrinsics: Equatable, Codable, Sendable {
    public var fx: Double
    public var fy: Double
    public var cx: Double
    public var cy: Double
    public var width: Double
    public var height: Double

    public init(fx: Double, fy: Double, cx: Double, cy: Double, width: Double, height: Double) {
        self.fx = fx
        self.fy = fy
        self.cx = cx
        self.cy = cy
        self.width = width
        self.height = height
    }

    /// Camera-frame point (+X right, +Y up, +Z back) → normalized image point; nil if behind camera (z >= 0).
    public func project(_ p: Vec3) -> NormalizedPoint? {
        if !(p.z < 0) {
            return nil
        }
        let d = -p.z
        let u = (cx + fx * (p.x / d)) / width
        let v = (cy - fy * (p.y / d)) / height
        if !u.isFinite || !v.isFinite {
            return nil
        }
        return NormalizedPoint(u: u, v: v)
    }

    /// Normalized camera-plane coordinates (x right, y DOWN in the image) of an image point.
    private func planeCoordinates(_ n: NormalizedPoint) -> (xn: Double, yn: Double) {
        let xn = (n.u * width - cx) / fx
        let yn = (n.v * height - cy) / fy
        return (xn: xn, yn: yn)
    }

    /// Unit ray direction in camera frame through a normalized image point (z < 0).
    public func rayDirection(through n: NormalizedPoint) -> Vec3 {
        let c = planeCoordinates(n)
        return Vec3(c.xn, -c.yn, -1.0).normalized
    }

    /// Multiplier k so that range = z * k for that pixel.
    public func rangePerDepth(at n: NormalizedPoint) -> Double {
        let c = planeCoordinates(n)
        return sqrt(1.0 + c.xn * c.xn + c.yn * c.yn)
    }

    /// Horizontal field of view in degrees (along the sensor image width).
    public var horizontalFOVDegrees: Double {
        return 2.0 * atan(width / (2.0 * fx)) * 180.0 / Double.pi
    }

    /// Vertical field of view in degrees (along the sensor image height).
    public var verticalFOVDegrees: Double {
        return 2.0 * atan(height / (2.0 * fy)) * 180.0 / Double.pi
    }
}

/// Camera pose in the world from ARCore Geospatial.
public struct GeoCameraPose: Equatable, Codable, Sendable {
    public var coordinate: GeoCoordinate
    /// `GARGeospatialTransform.eastUpSouthQTarget`: camera frame → EUS.
    public var eastUpSouthFromCamera: Quat
    public var horizontalAccuracy: Double
    public var verticalAccuracy: Double
    public var yawAccuracyDegrees: Double

    public init(coordinate: GeoCoordinate, eastUpSouthFromCamera: Quat,
                horizontalAccuracy: Double, verticalAccuracy: Double, yawAccuracyDegrees: Double) {
        self.coordinate = coordinate
        self.eastUpSouthFromCamera = eastUpSouthFromCamera
        self.horizontalAccuracy = horizontalAccuracy
        self.verticalAccuracy = verticalAccuracy
        self.yawAccuracyDegrees = yawAccuracyDegrees
    }

    /// Camera -Z (viewing direction) in ENU, unit.
    public var forwardENU: Vec3 {
        return enuVector(fromCamera: Vec3(0, 0, -1)).normalized
    }

    /// Camera +Y in ENU, unit.
    public var upENU: Vec3 {
        return enuVector(fromCamera: Vec3(0, 1, 0)).normalized
    }

    /// 0 = North, 90 = East; from the forward vector, not Euler angles.
    public var headingDegrees: Double {
        return Geodesy.headingElevation(of: forwardENU).heading
    }

    /// Positive = looking up.
    public var elevationDegrees: Double {
        return Geodesy.headingElevation(of: forwardENU).elevation
    }

    /// ENU offset from the camera → camera-frame vector.
    public func cameraVector(fromENU v: Vec3) -> Vec3 {
        return eastUpSouthFromCamera.normalized.conjugate.act(Geodesy.enuToEUS(v))
    }

    /// Camera-frame vector → ENU offset from the camera.
    public func enuVector(fromCamera v: Vec3) -> Vec3 {
        return Geodesy.eusToENU(eastUpSouthFromCamera.normalized.act(v))
    }
}
