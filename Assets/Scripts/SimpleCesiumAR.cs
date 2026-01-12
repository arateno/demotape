using UnityEngine;
using Google.XR.ARCoreExtensions;
using CesiumForUnity;
using TMPro;
using UnityEngine.XR.ARFoundation;
using System.Collections.Generic;

public class SimpleCesiumAR : MonoBehaviour
{
    [Header("AR Components")]
    public AREarthManager earthManager;
    public ARRaycastManager raycastManager;

    [Header("Cesium Components")]
    public CesiumGeoreference cesiumGeoreference;

    [Header("Settings")]
    [Tooltip("最小精度（メートル）。この値以下で位置合わせを開始")]
    public float minAccuracy = 10f;

    [Header("Debug")]
    public bool showDebugLog = true;
    public TMP_Text debugInfoText;

    [Header("Distance Measurement")]
    [Tooltip("Raycast の最大距離")]
    public float maxRayDistance = 1000f;

    private bool isAligned = false;
    private float softwareDistance = -1f;
    private float hardwareDistance = -1f;
    private float groundHeight = -1f;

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

        // 方位はARKitが自動的に管理するので、XR Originの回転は不要

        if (!isAligned)
        {
            isAligned = true;
            Debug.Log($"<color=green>AR位置合わせ完了!</color>");
            Debug.Log($"位置: ({pose.Latitude:F6}, {pose.Longitude:F6}, {pose.Altitude:F2}m)");
            Debug.Log($"精度: {pose.HorizontalAccuracy:F2}m");
        }

        // S距離（Software distance）を計測
        MeasureSoftwareDistance();

        // H距離（Hardware distance）を計測
        MeasureHardwareDistance();

        // 地面からの高度を計測
        MeasureGroundHeight();

        UpdateDebugUI(pose, earthState);
    }

    void MeasureSoftwareDistance()
    {
        Camera cam = Camera.main;
        if (cam == null)
        {
            softwareDistance = -1f;
            return;
        }

        // カメラの前方にRayを飛ばす
        Ray ray = new Ray(cam.transform.position, cam.transform.forward);
        RaycastHit hit;

        if (Physics.Raycast(ray, out hit, maxRayDistance))
        {
            // 3Dモデルにヒット
            softwareDistance = hit.distance;
        }
        else
        {
            // ヒットしない場合
            softwareDistance = -1f;
        }
    }

    void MeasureHardwareDistance()
    {
        if (raycastManager == null)
        {
            hardwareDistance = -1f;
            return;
        }

        Camera cam = Camera.main;
        if (cam == null)
        {
            hardwareDistance = -1f;
            return;
        }

        // 画面中央からRaycast
        Vector2 screenCenter = new Vector2(Screen.width / 2f, Screen.height / 2f);
        List<ARRaycastHit> hits = new List<ARRaycastHit>();

        // AR空間でRaycastを実行（実世界の平面・特徴点を検出）
        if (raycastManager.Raycast(screenCenter, hits, UnityEngine.XR.ARSubsystems.TrackableType.All))
        {
            // 最初のヒット（最も近い）を使用
            ARRaycastHit hit = hits[0];

            // カメラからヒット位置までの距離を計算
            float distance = Vector3.Distance(cam.transform.position, hit.pose.position);
            hardwareDistance = distance;

            if (showDebugLog && Time.frameCount % 60 == 0)
            {
                Debug.Log($"AR Raycast hit at distance: {distance:F2}m, TrackableType: {hit.hitType}");
            }
        }
        else
        {
            hardwareDistance = -1f;
        }
    }

    void MeasureGroundHeight()
    {
        Camera cam = Camera.main;
        if (cam == null)
        {
            groundHeight = -1f;
            return;
        }

        // カメラの位置から真下にRayを飛ばす
        Ray ray = new Ray(cam.transform.position, Vector3.down);
        RaycastHit hit;

        if (Physics.Raycast(ray, out hit, maxRayDistance))
        {
            // 地面までの距離 = 地上からの高度
            groundHeight = hit.distance;
        }
        else
        {
            groundHeight = -1f;
        }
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

        string alignedText = isAligned ? "O" : "X";
        string sDistanceText = softwareDistance >= 0 ? $"{softwareDistance:F1}m" : "---";
        string hDistanceText = hardwareDistance >= 0 ? $"{hardwareDistance:F1}m" : "---";
        string groundHeightText = groundHeight >= 0 ? $"(地上{groundHeight:F1}m)" : "";

        debugInfoText.text =
            $"Geospatial API 状態: {stateText} {alignedText}\n\n" +
            $"緯度, 経度, 高度: {p.Latitude:F6}, {p.Longitude:F6}, {p.Altitude:F1}m {groundHeightText}\n" +
            $"方位角, 仰角: {heading:F1}°, {pitch:F1}°\n" +
            $"推定誤差: 水平{p.HorizontalAccuracy:F1}m, 垂直{p.VerticalAccuracy:F1}m, 方位角{p.OrientationYawAccuracy:F1}°\n\n" +
            $"H距離: {hDistanceText}\n" +
            $"S距離: {sDistanceText}";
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
