using UnityEngine;
using Google.XR.ARCoreExtensions;

/// <summary>
/// 空間情報データ構造
/// </summary>
public struct SpatialInfo
{
    // 位置情報
    public double 緯度 { get; }          // 緯度（度）
    public double 経度 { get; }          // 経度（度）
    public double 高度 { get; }          // 楕円体高（メートル）

    // 姿勢情報
    public float 方位角 { get; }         // 方位角（度、0-360、0=北）
    public float 仰角 { get; }           // 仰角（度、-180~180）

    // 推定精度
    public AccuracyInfo 推定精度 { get; }

    // 距離計測
    public float ハードウェア距離 { get; }  // H距離: ARレイキャストによる実世界の距離
    public float ソフトウェア距離 { get; }  // S距離: Physics.Raycastによる3Dモデルまでの距離
    public float 地面からの高度 { get; }    // 地面からの高度（下向きレイキャスト）
    public float 実測地上高 { get; }        // 実測地上高: H距離と仰角から計算した地面までの距離

    // Geohash
    public string[] Geohashes { get; }      // クエリに使用するGeohash配列（[0]=現在、[1]=前回）

    // 状態情報
    public bool IsAligned { get; }
    public EarthState EarthState { get; }

    /// <summary>
    /// 精度情報のネスト構造体
    /// </summary>
    public struct AccuracyInfo
    {
        public float 水平 { get; }       // 水平精度（メートル）
        public float 垂直 { get; }       // 垂直精度（メートル）
        public float 方位 { get; }       // 方位精度（度）

        public AccuracyInfo(float horizontal, float vertical, float orientation)
        {
            水平 = horizontal;
            垂直 = vertical;
            方位 = orientation;
        }
    }

    /// <summary>
    /// コンストラクタ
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
        float measuredGroundHeight,
        string[] geohashes,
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
        実測地上高 = measuredGroundHeight;
        Geohashes = geohashes;
        IsAligned = isAligned;
        EarthState = earthState;
    }

    /// <summary>
    /// 無効/利用不可データを作成するファクトリーメソッド
    /// </summary>
    public static SpatialInfo CreateUnavailable(EarthState state)
    {
        return new SpatialInfo(
            0.0, 0.0, 0.0,
            0f, 0f,
            new AccuracyInfo(float.MaxValue, float.MaxValue, float.MaxValue),
            -1f, -1f, -1f, -1f,
            new string[] { "", "" },
            false,
            state
        );
    }
}
