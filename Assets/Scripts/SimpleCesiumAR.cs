using UnityEngine;
using Google.XR.ARCoreExtensions;
using CesiumForUnity;
using TMPro;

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
    public TMP_Text debugInfoText;

    private bool isAligned = false;

    void Update()
    {
        // ARCore Geospatial APIの状態確認
        if (earthManager == null)
        {
            if (showDebugLog)
            {
                Debug.LogWarning("EarthManager is null");
            }
            UpdateDebugUI(null, EarthState.ErrorInternal);
            return;
        }

        EarthState earthState = EarthState.ErrorInternal;
        try
        {
            earthState = earthManager.EarthState;
        }
        catch (System.Exception e)
        {
            if (showDebugLog)
            {
                Debug.LogWarning($"Error getting EarthState: {e.Message}");
            }
            UpdateDebugUI(null, EarthState.ErrorInternal);
            return;
        }

        if (earthState != EarthState.Enabled)
        {
            if (showDebugLog)
            {
                Debug.LogWarning($"Earth State: {earthState}");
            }
            UpdateDebugUI(null, earthState);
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
            UpdateDebugUI(pose, earthState);
            return;
        }

        // Cesiumに位置を設定
        cesiumGeoreference.latitude = pose.Latitude;
        cesiumGeoreference.longitude = pose.Longitude;
        cesiumGeoreference.height = pose.Altitude;

        // 方位の同期：XR Origin の回転を調整
        // GeospatialPose.EunRotation は East-Up-North 座標系
        // Unity の Y軸回転（Yaw）に適用
        float heading = pose.EunRotation.eulerAngles.y;
        transform.rotation = Quaternion.Euler(0, heading, 0);

        if (!isAligned)
        {
            isAligned = true;
            Debug.Log($"<color=green>✅ AR位置合わせ完了!</color>");
            Debug.Log($"位置: ({pose.Latitude:F6}, {pose.Longitude:F6}, {pose.Altitude:F2}m)");
            Debug.Log($"精度: {pose.HorizontalAccuracy:F2}m");
        }

        UpdateDebugUI(pose, earthState);
    }

    void UpdateDebugUI(GeospatialPose? pose, EarthState earthState)
    {
        if (debugInfoText == null) return;

        string stateText = GetEarthStateText(earthState);

        if (!pose.HasValue)
        {
            debugInfoText.text = $"Geospatial API 状態: {stateText}\n位置情報を取得中...";
            return;
        }

        GeospatialPose p = pose.Value;

        // 方位角（Heading）を取得 - EunRotationのY軸回転
        float heading = p.EunRotation.eulerAngles.y;

        // 仰角（Pitch）をカメラから取得
        float pitch = 0f;
        if (Camera.main != null)
        {
            pitch = Camera.main.transform.eulerAngles.x;
            // 0-360度を-180~180度に変換
            if (pitch > 180f) pitch -= 360f;
        }

        string alignedText = isAligned ? "✓" : "×";

        debugInfoText.text =
            $"Geospatial API 状態: {stateText} {alignedText}\n\n" +
            $"緯度, 経度, 高度: {p.Latitude:F6}, {p.Longitude:F6}, {p.Altitude:F1}m\n" +
            $"方位角, 仰角: {heading:F1}°, {pitch:F1}°\n" +
            $"推定誤差: 水平{p.HorizontalAccuracy:F1}m, 垂直{p.VerticalAccuracy:F1}m, 方位角{p.OrientationYawAccuracy:F1}°";
    }

    string GetEarthStateText(EarthState state)
    {
        switch (state)
        {
            case EarthState.Enabled: return "有効";
            case EarthState.ErrorInternal: return "内部エラー";
            case EarthState.ErrorNotAuthorized: return "権限なし";
            default: return state.ToString();
        }
    }
}
