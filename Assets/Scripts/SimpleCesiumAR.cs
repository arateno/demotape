using UnityEngine;
using Google.XR.ARCoreExtensions;
using CesiumForUnity;

public class SimpleCesiumAR : MonoBehaviour
{
    [Header("AR Components")]
    public AREarthManager earthManager;

    [Header("Cesium Components")]
    public CesiumGeoreference cesiumGeoreference;

    [Header("Settings")]
    [Tooltip("最小精度（メートル）。この値以下で位置合わせを開始")]
    public float minAccuracy = 10f;

    [Header("Debug")]
    public bool showDebugLog = true;

    private bool isAligned = false;

    void Update()
    {
        // ARCore Geospatial APIの状態確認
        if (earthManager == null || earthManager.EarthState != EarthState.Enabled)
        {
            if (showDebugLog)
            {
                Debug.LogWarning($"Earth State: {(earthManager != null ? earthManager.EarthState.ToString() : "earthManager is null")}");
            }
            return;
        }

        // 現在の位置情報を取得
        GeospatialPose pose = earthManager.CameraGeospatialPose;

        // 精度チェック
        if (pose.HorizontalAccuracy > minAccuracy)
        {
            if (showDebugLog)
            {
                Debug.Log($"Waiting for better accuracy: {pose.HorizontalAccuracy:F2}m");
            }
            return;
        }

        // Cesiumに位置を設定
        cesiumGeoreference.latitude = pose.Latitude;
        cesiumGeoreference.longitude = pose.Longitude;
        cesiumGeoreference.height = pose.Altitude;

        if (!isAligned)
        {
            isAligned = true;
            Debug.Log($"<color=green>✅ AR位置合わせ完了!</color>");
            Debug.Log($"位置: ({pose.Latitude:F6}, {pose.Longitude:F6}, {pose.Altitude:F2}m)");
            Debug.Log($"精度: {pose.HorizontalAccuracy:F2}m");
        }
    }
}
