using UnityEngine;
using Google.XR.ARCoreExtensions;

/// <summary>
/// 空間情報データ構造
/// Geospatial pose data, measurements, and accuracy metrics
/// </summary>
public struct SpatialInfo
{
    // 位置情報 (Position Data)
    public double 緯度 { get; }          // Latitude
    public double 経度 { get; }          // Longitude
    public double 高度 { get; }          // Altitude (ellipsoidal height)

    // 姿勢情報 (Orientation Data)
    public float 方位角 { get; }         // Heading (degrees, 0-360)
    public float 仰角 { get; }           // Pitch (degrees, -180 to 180)

    // 推定精度 (Estimated Accuracy)
    public AccuracyInfo 推定精度 { get; }

    // 距離計測 (Distance Measurements)
    public float ハードウェア距離 { get; }  // Hardware distance (AR raycast)
    public float ソフトウェア距離 { get; }  // Software distance (Physics raycast)
    public float 地面からの高度 { get; }    // Ground height (downward raycast)

    // 状態情報 (State Information)
    public bool IsAligned { get; }
    public EarthState EarthState { get; }

    /// <summary>
    /// 精度情報のネスト構造体
    /// Nested struct for accuracy metrics
    /// </summary>
    public struct AccuracyInfo
    {
        public float 水平 { get; }       // Horizontal accuracy (meters)
        public float 垂直 { get; }       // Vertical accuracy (meters)
        public float 方位 { get; }       // Orientation accuracy (degrees)

        public AccuracyInfo(float horizontal, float vertical, float orientation)
        {
            水平 = horizontal;
            垂直 = vertical;
            方位 = orientation;
        }
    }

    /// <summary>
    /// Constructor
    /// </summary>
    public SpatialInfo(
        double latitude,
        double longitude,
        double altitude,
        float heading,
        float pitch,
        AccuracyInfo accuracy,
        float hardwareDistance,
        float softwareDistance,
        float groundHeight,
        bool isAligned,
        EarthState earthState)
    {
        緯度 = latitude;
        経度 = longitude;
        高度 = altitude;
        方位角 = heading;
        仰角 = pitch;
        推定精度 = accuracy;
        ハードウェア距離 = hardwareDistance;
        ソフトウェア距離 = softwareDistance;
        地面からの高度 = groundHeight;
        IsAligned = isAligned;
        EarthState = earthState;
    }

    /// <summary>
    /// Factory method for invalid/unavailable data
    /// </summary>
    public static SpatialInfo CreateUnavailable(EarthState state)
    {
        return new SpatialInfo(
            0.0, 0.0, 0.0,
            0f, 0f,
            new AccuracyInfo(float.MaxValue, float.MaxValue, float.MaxValue),
            -1f, -1f, -1f,
            false,
            state
        );
    }
}
