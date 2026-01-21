using UnityEngine;
using Google.XR.ARCoreExtensions;
using UnityEngine.XR.ARFoundation;
using System.Collections.Generic;

/// <summary>
/// AR位置データと距離計測を管理
/// </summary>
public class SpatialDataProvider : MonoBehaviour
{
    [Header("AR Components")]
    [Tooltip("ARCore Geospatial API manager")]
    public AREarthManager earthManager;

    [Tooltip("AR surface detection manager")]
    public ARRaycastManager raycastManager;

    [Header("Measurement Settings")]
    [Tooltip("Raycast の最大距離（メートル）")]
    public float maxRayDistance = 1000f;

    [Tooltip("最小精度（メートル）。この値以下で位置合わせを開始")]
    public float minAccuracy = 10f;

    [Tooltip("ハードウェア距離の閾値（メートル）。この値以下の場合はH距離を使用、超える場合はS距離を使用")]
    public float hardwareDistanceThreshold = 4f;

    [Header("Debug")]
    [Tooltip("デバッグログを表示")]
    public bool showDebugLog = true;

    // 現在の空間データ
    private SpatialInfo currentSpatialInfo;
    private bool isAligned = false;
    private bool hasNotifiedAlignment = false; // 通知済みフラグ（ARSessionリセット対応）

    // Geohash管理
    private string previousGeohash = ""; // 前回のgeohash

    // キャッシュされた参照
    private Camera mainCamera;

    // ARレイキャスト用のキャッシュリスト（アロケーション回避）
    private List<ARRaycastHit> cachedHits = new List<ARRaycastHit>();

    // 現在のデータにアクセスするための公開プロパティ
    public SpatialInfo CurrentSpatialInfo => currentSpatialInfo;
    public bool IsAligned => isAligned;

    void Start()
    {
        mainCamera = Camera.main;
        if (mainCamera == null)
        {
            Debug.LogError("SpatialDataProvider: Main camera not found");
        }

        // 利用不可状態で初期化
        currentSpatialInfo = SpatialInfo.CreateUnavailable(EarthState.ErrorInternal);

        // オプショナルコンポーネントが見つからない場合は警告
        if (raycastManager == null)
        {
            Debug.LogWarning("SpatialDataProvider: ARRaycastManager not found. H距離 will be unavailable.");
        }
    }

    void Update()
    {
        UpdateSpatialInfo();
    }

    /// <summary>
    /// 全ての空間情報を更新（毎フレーム呼び出される）
    /// </summary>
    private void UpdateSpatialInfo()
    {
        // ARコンポーネントの検証
        if (earthManager == null)
        {
            if (showDebugLog)
            {
                Debug.LogWarning("SpatialDataProvider: EarthManager is null");
            }
            currentSpatialInfo = SpatialInfo.CreateUnavailable(EarthState.ErrorInternal);
            return;
        }

        // Earth状態を取得
        EarthState earthState;
        try
        {
            earthState = earthManager.EarthState;
        }
        catch (System.Exception e)
        {
            if (showDebugLog)
            {
                Debug.LogWarning($"SpatialDataProvider: Error getting EarthState: {e.Message}");
            }
            currentSpatialInfo = SpatialInfo.CreateUnavailable(EarthState.ErrorInternal);
            return;
        }

        // Geospatial APIが有効かチェック
        if (earthState != EarthState.Enabled)
        {
            if (showDebugLog)
            {
                Debug.LogWarning($"SpatialDataProvider: Earth State: {earthState}");
            }
            currentSpatialInfo = SpatialInfo.CreateUnavailable(earthState);

            // EarthStateが無効になった場合、アライメントフラグと通知フラグをリセット
            // （ARSessionリセット時に再度通知を出すため）
            isAligned = false;
            hasNotifiedAlignment = false;

            return;
        }

        // Geospatial Poseを取得
        GeospatialPose pose = earthManager.CameraGeospatialPose;

        // 精度閾値をチェック
        bool meetsAccuracyThreshold = pose.HorizontalAccuracy <= minAccuracy;

        if (!meetsAccuracyThreshold)
        {
            if (showDebugLog && Time.frameCount % 60 == 0) // 60フレームごとにログ
            {
                Debug.Log($"SpatialDataProvider: Waiting for better accuracy: {pose.HorizontalAccuracy:F2}m");
            }

            // 精度が落ちた場合、通知フラグをリセット（再度精度が確立したら通知を出すため）
            if (isAligned)
            {
                hasNotifiedAlignment = false;
            }
        }
        else if (!isAligned)
        {
            // 初回アライメント達成
            isAligned = true;
            hasNotifiedAlignment = true;
            Debug.Log($"<color=green>✅ AR位置合わせ完了!</color>");
            Debug.Log($"位置: ({pose.Latitude:F6}, {pose.Longitude:F6}, {pose.Altitude:F2}m)");
            Debug.Log($"精度: {pose.HorizontalAccuracy:F2}m");

            // 通知ログ：Geospatial API取得完了
            NotificationLog.AddLog($"Geospatial API 取得完了 (精度:{pose.HorizontalAccuracy:F1}m)");
        }
        else if (isAligned && !hasNotifiedAlignment)
        {
            // ARSessionリセット後の再アライメント達成
            hasNotifiedAlignment = true;
            Debug.Log($"<color=green>✅ 再アライメント完了!</color>");
            Debug.Log($"位置: ({pose.Latitude:F6}, {pose.Longitude:F6}, {pose.Altitude:F2}m)");
            Debug.Log($"精度: {pose.HorizontalAccuracy:F2}m");

            // 通知ログ：Geospatial API取得完了（再取得時）
            NotificationLog.AddLog($"Geospatial API 取得完了 (精度:{pose.HorizontalAccuracy:F1}m)");
        }

        // 全ての計測を実行
        float softwareDistance = MeasureSoftwareDistance();
        float hardwareDistance = MeasureHardwareDistance();
        float groundHeight = MeasureGroundHeight();

        // 姿勢データを抽出
        float heading = pose.EunRotation.eulerAngles.y;
        float pitch = GetCameraPitch();

        // 実測地上高を計算（端末が下向き60度以上でH距離が有効な場合）
        float measuredGroundHeight = CalculateMeasuredGroundHeight(pitch, hardwareDistance);

        // 精度情報を構築
        var accuracyInfo = new SpatialInfo.AccuracyInfo(
            (float)pose.HorizontalAccuracy,
            (float)pose.VerticalAccuracy,
            (float)pose.OrientationYawAccuracy
        );

        // Geohashを生成（クエリで使用する精度7を使用）
        string currentGeohash = Geohash.Encode(pose.Latitude, pose.Longitude, 7);

        // Geohash配列を作成
        string[] geohashes;
        if (!string.IsNullOrEmpty(previousGeohash) && currentGeohash != previousGeohash)
        {
            // 現在と前回が異なる場合、両方を配列に入れる
            geohashes = new string[] { currentGeohash, previousGeohash };
        }
        else
        {
            // 同じ場合または前回が空の場合、現在のみを配列に入れる
            geohashes = new string[] { currentGeohash, "" };
        }

        // 前回のgeohashを更新（現在のgeohashが前回と異なる場合のみ）
        if (currentGeohash != previousGeohash)
        {
            previousGeohash = currentGeohash;
        }

        // 空間情報構造体を作成
        currentSpatialInfo = new SpatialInfo(
            pose.Latitude,
            pose.Longitude,
            pose.Altitude,
            heading,
            pitch,
            accuracyInfo,
            hardwareDistance,
            softwareDistance,
            groundHeight,
            measuredGroundHeight,
            geohashes,
            isAligned && meetsAccuracyThreshold,
            earthState
        );
    }

    /// <summary>
    /// S距離: Physics.Raycast で3Dモデルまでの距離を計測
    /// </summary>
    private float MeasureSoftwareDistance()
    {
        if (mainCamera == null)
        {
            return -1f;
        }

        Ray ray = new Ray(mainCamera.transform.position, mainCamera.transform.forward);
        RaycastHit hit;

        if (Physics.Raycast(ray, out hit, maxRayDistance))
        {
            return hit.distance;
        }

        return -1f;
    }

    /// <summary>
    /// H距離: ARRaycast で実世界の表面までの距離を計測
    /// </summary>
    private float MeasureHardwareDistance()
    {
        if (raycastManager == null || mainCamera == null)
        {
            return -1f;
        }

        Vector2 screenCenter = new Vector2(Screen.width / 2f, Screen.height / 2f);
        cachedHits.Clear(); // リストを再利用してアロケーション回避

        if (raycastManager.Raycast(screenCenter, cachedHits, UnityEngine.XR.ARSubsystems.TrackableType.AllTypes))
        {
            ARRaycastHit hit = cachedHits[0];
            float distance = Vector3.Distance(mainCamera.transform.position, hit.pose.position);

            if (showDebugLog && Time.frameCount % 60 == 0)
            {
                Debug.Log($"SpatialDataProvider: AR Raycast hit at distance: {distance:F2}m, Type: {hit.hitType}");
            }

            return distance;
        }

        return -1f;
    }

    /// <summary>
    /// 地面からの高度: 下向きRaycastで地面までの距離を計測
    /// </summary>
    private float MeasureGroundHeight()
    {
        if (mainCamera == null)
        {
            return -1f;
        }

        Ray ray = new Ray(mainCamera.transform.position, Vector3.down);
        RaycastHit hit;

        if (Physics.Raycast(ray, out hit, maxRayDistance))
        {
            return hit.distance;
        }

        return -1f;
    }

    /// <summary>
    /// カメラの仰角を取得
    /// </summary>
    private float GetCameraPitch()
    {
        if (mainCamera == null)
        {
            return 0f;
        }

        float pitch = mainCamera.transform.eulerAngles.x;

        // 0-360度を-180~180度に変換
        if (pitch > 180f)
        {
            pitch -= 360f;
        }

        return pitch;
    }

    /// <summary>
    /// 実測地上高を計算（端末が下向き45度以上の時、H距離から地面までの距離を計算）
    /// </summary>
    private float CalculateMeasuredGroundHeight(float pitch, float hardwareDistance)
    {
        // デバッグログ
        if (showDebugLog && Time.frameCount % 60 == 0)
        {
            Debug.Log($"実測地上高計算: pitch={pitch:F1}°, H距離={hardwareDistance:F2}m");
        }

        // 条件チェック: 端末が下向き45度以上 かつ H距離が有効
        if (pitch >= 45f && hardwareDistance > 0f)
        {
            // 三角関数で垂直距離を計算
            // 垂直距離 = H距離 × sin(仰角)
            float angleRad = pitch * Mathf.Deg2Rad;
            float verticalDistance = hardwareDistance * Mathf.Sin(angleRad);

            if (showDebugLog && Time.frameCount % 60 == 0)
            {
                Debug.Log($"実測地上高計算成功: {verticalDistance:F2}m (角度={pitch:F1}°)");
            }

            return verticalDistance;
        }

        return -1f; // 条件を満たさない場合は無効値
    }
}
