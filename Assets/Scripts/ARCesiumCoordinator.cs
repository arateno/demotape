using UnityEngine;
using CesiumForUnity;

/// <summary>
/// ARとCesium間の位置同期を管理（修正版）
/// </summary>
public class ARCesiumCoordinator : MonoBehaviour
{
    // UnityとGL(EUN)座標系の変換行列
    // UnityはZ軸が反転している
    private static readonly Matrix4x4 _unityWorldToGLWorld = Matrix4x4.Scale(new Vector3(1, 1, -1));
    private static readonly Quaternion _unityWorldToGLWorldRotation =
        Quaternion.LookRotation(
            _unityWorldToGLWorld.GetColumn(2),
            _unityWorldToGLWorld.GetColumn(1));
    private static readonly Quaternion _glWorldToUnityWorldRotation =
        Quaternion.Inverse(_unityWorldToGLWorldRotation);

    [Header("Components")]
    [Tooltip("Cesium georeference component")]
    public CesiumGeoreference cesiumGeoreference;

    [Tooltip("Cesium World Terrain tileset (for height sampling)")]
    public Cesium3DTileset worldTerrainTileset;

    [Tooltip("Spatial data provider component")]
    public SpatialDataProvider spatialDataProvider;

    [Header("Settings")]
    [Tooltip("位置同期を有効にするか")]
    public bool enablePositionSync = true;

    [Tooltip("カメラの固定高度オフセット（メートル）")]
    public float fixedHeightOffset = 1.7f;

    [Header("Debug")]
    [Tooltip("同期ログを表示するか")]
    public bool showSyncLog = false;

    [Header("Cesium Terrain Height")]
    [Tooltip("Cesium Terrainから高度を取得する間隔（秒）")]
    public float terrainHeightUpdateInterval = 2.0f;

    private bool hasLoggedFirstSync = false;
    private bool hasSetOrigin = false;
    private Camera mainCamera;
    private float lastTerrainHeightUpdate = 0f;
    private float cachedTerrainHeight = -1f;
    private bool isTerrainHeightLoading = false;

    // 高度補正関連
    private float heightOffset = 0f; // 高度オフセット（GPS楕円体高の誤差）
    private bool isHeightAdjusted = false; // 補正済みフラグ

    // Cesium Terrainの地面高度を取得（外部公開用）
    public float CesiumTerrainHeight => cachedTerrainHeight;

    // 補正済みフラグを外部公開
    public bool IsHeightAdjusted => isHeightAdjusted;

    /// <summary>
    /// 補正済高度を取得（補正前はGPS高度をそのまま返す）
    /// </summary>
    public double GetCorrectedAltitude(double rawAltitude)
    {
        if (isHeightAdjusted)
        {
            return rawAltitude - heightOffset;
        }
        return rawAltitude;
    }

    // 地上高（補正済高度 - Cesium Terrain高度）
    public float 地上高
    {
        get
        {
            if (spatialDataProvider == null || cachedTerrainHeight < 0f)
            {
                return -1f;
            }

            SpatialInfo info = spatialDataProvider.CurrentSpatialInfo;

            // 補正済高度を使用
            double correctedAltitude = GetCorrectedAltitude(info.高度);

            return (float)correctedAltitude - cachedTerrainHeight;
        }
    }

    void Start()
    {
        mainCamera = Camera.main;
        if (mainCamera == null)
        {
            Debug.LogError("ARCesiumCoordinator: Main camera not found");
        }
    }

    void Update()
    {
        if (enablePositionSync)
        {
            SynchronizePosition();
        }

        // 定期的にCesium Terrainから地面高度を取得
        // hasSetOriginの条件を削除: 原点設定前でもTerrain高度を取得できるようにする
        if (!isTerrainHeightLoading &&
            Time.time - lastTerrainHeightUpdate >= terrainHeightUpdateInterval)
        {
            UpdateTerrainHeight();
        }
    }

    /// <summary>
    /// Cesium Terrainから現在位置の地面高度を取得
    /// </summary>
    private async void UpdateTerrainHeight()
    {
        if (spatialDataProvider == null || cesiumGeoreference == null)
        {
            Debug.LogWarning("UpdateTerrainHeight: spatialDataProvider または cesiumGeoreference が null");
            return;
        }

        SpatialInfo info = spatialDataProvider.CurrentSpatialInfo;

        // 緯度経度が0,0の場合はスキップ
        if (info.緯度 == 0.0 && info.経度 == 0.0)
        {
            Debug.LogWarning("UpdateTerrainHeight: 緯度経度が0,0のためスキップ");
            return;
        }

        Debug.Log($"<color=cyan>UpdateTerrainHeight開始: ({info.緯度:F6}, {info.経度:F6})</color>");

        isTerrainHeightLoading = true;
        lastTerrainHeightUpdate = Time.time;

        try
        {
            float terrainHeight = await GetTerrainHeightAsync(info.経度, info.緯度);
            cachedTerrainHeight = terrainHeight;

            if (terrainHeight >= 0)
            {
                Debug.Log($"<color=green>✓ Cesium Terrain高度取得成功: {terrainHeight:F2}m, 地上高: {地上高:F2}m</color>");
            }
            else
            {
                Debug.LogWarning($"Cesium Terrain高度取得失敗: 戻り値 {terrainHeight}");
            }
        }
        catch (System.Exception e)
        {
            Debug.LogWarning($"Cesium Terrain高度取得エラー: {e.Message}");
            cachedTerrainHeight = -1f;
        }
        finally
        {
            isTerrainHeightLoading = false;
        }
    }

    /// <summary>
    /// Cesium World Terrainから指定位置の地面高度を取得（非同期）
    /// </summary>
    private async System.Threading.Tasks.Task<float> GetTerrainHeightAsync(double longitude, double latitude)
    {
        // World Terrain Tilesetが設定されているか確認
        Cesium3DTileset tileset = worldTerrainTileset;

        // 設定されていない場合は自動検索（後方互換性のため）
        if (tileset == null)
        {
            if (cesiumGeoreference == null)
            {
                Debug.LogWarning("GetTerrainHeightAsync: cesiumGeoreference が null");
                return -1f;
            }

            tileset = cesiumGeoreference.GetComponentInChildren<Cesium3DTileset>();
            if (tileset == null)
            {
                Debug.LogWarning("GetTerrainHeightAsync: Cesium3DTileset が見つかりません。InspectorでWorld Terrain Tilesetを設定してください。");
                return -1f;
            }
        }

        Debug.Log($"Cesium3DTileset使用: {tileset.name} (Asset ID確認推奨)");

        // 地面高度をサンプリング（タイムアウト付き）
        Unity.Mathematics.double3 position = new Unity.Mathematics.double3(longitude, latitude, 0);

        Debug.Log($"<color=yellow>SampleHeightMostDetailed呼び出し開始...</color>");

        // タイムアウトを設定（10秒）
        var sampleTask = tileset.SampleHeightMostDetailed(position);
        var timeoutTask = System.Threading.Tasks.Task.Delay(10000);

        var completedTask = await System.Threading.Tasks.Task.WhenAny(sampleTask, timeoutTask);

        if (completedTask == timeoutTask)
        {
            Debug.LogWarning("SampleHeightMostDetailed: タイムアウト（10秒）- Terrainデータのダウンロード中の可能性があります");
            return -1f;
        }

        CesiumSampleHeightResult result = await sampleTask;
        Debug.Log($"<color=yellow>SampleHeightMostDetailed呼び出し完了</color>");

        Debug.Log($"SampleHeightMostDetailed結果: sampleSuccess.Length={result.sampleSuccess?.Length ?? 0}, positions.Length={result.longitudeLatitudeHeightPositions?.Length ?? 0}");

        if (result.sampleSuccess != null && result.sampleSuccess.Length > 0 &&
            result.sampleSuccess[0] && result.longitudeLatitudeHeightPositions.Length > 0)
        {
            double terrainHeight = result.longitudeLatitudeHeightPositions[0].z;
            Debug.Log($"Terrain高度サンプリング成功: {terrainHeight:F2}m");
            return (float)terrainHeight;
        }

        Debug.LogWarning("SampleHeightMostDetailed: サンプリング失敗");
        return -1f;
    }

    /// <summary>
    /// ARのGeospatial PoseとCesium georeferenceを同期
    /// </summary>
    private void SynchronizePosition()
    {
        if (cesiumGeoreference == null)
        {
            Debug.LogError("ARCesiumCoordinator: CesiumGeoreference is null");
            return;
        }

        if (spatialDataProvider == null)
        {
            Debug.LogError("ARCesiumCoordinator: SpatialDataProvider is null");
            return;
        }

        if (mainCamera == null)
        {
            return;
        }

        SpatialInfo info = spatialDataProvider.CurrentSpatialInfo;

        // デバッグ: アライメント状態を常に表示
        if (showSyncLog && Time.frameCount % 60 == 0)
        {
            Debug.Log($"IsAligned: {info.IsAligned}, hasSetOrigin: {hasSetOrigin}");
            Debug.Log($"SpatialInfo 緯度経度高度: ({info.緯度:F6}, {info.経度:F6}, {info.高度:F2}m)");
        }

        // アライメント済みで精度が十分な場合のみ同期
        // 一度原点を設定したら（hasSetOrigin == true）、再設定は行わない
        // ※AR空間を歩き回る場合、Georeferenceを毎フレーム動かすと位置ズレの原因になるため
        if (!info.IsAligned || hasSetOrigin)
        {
            if (!hasSetOrigin && showSyncLog && Time.frameCount % 60 == 0)
            {
                Debug.LogWarning("アライメント未完了のため同期をスキップ");
            }
            return;
        }

        // --- 初回同期処理 ---

        // 緯度経度が有効な値かチェック（0,0 は無効）
        if (info.緯度 == 0.0 && info.経度 == 0.0)
        {
            if (showSyncLog && Time.frameCount % 60 == 0)
            {
                Debug.LogWarning("緯度経度がまだ取得できていません。次のフレームで再試行...");
            }
            return; // 原点設定をスキップ、次のフレームで再試行
        }

        Debug.Log($"<color=magenta>=== 原点設定開始 ===</color>");
        Debug.Log($"設定する緯度経度高度: ({info.緯度:F6}, {info.経度:F6}, {info.高度:F2}m)");

        // 高度を計算
        double finalHeight;
        if (info.地面からの高度 >= 0)
        {
            float terrainElevation = (float)info.高度 - info.地面からの高度;
            finalHeight = terrainElevation + fixedHeightOffset;

            if (showSyncLog)
            {
                Debug.Log($"地面補正あり: GPS高度={info.高度:F2}m, 地面からの高度={info.地面からの高度:F2}m");
                Debug.Log($"地形標高={terrainElevation:F2}m, 最終高度={finalHeight:F2}m");
            }
        }
        else
        {
            finalHeight = info.高度;

            if (showSyncLog)
            {
                Debug.LogWarning($"地面補正なし: GPS高度={info.高度:F2}m を使用");
            }
        }

        // 1. 位置の設定: CesiumGeoreference の原点を現在地に設定
        // これにより、Unityの原点(0,0,0)が地球上のこの緯度経度になります
        cesiumGeoreference.SetOriginLongitudeLatitudeHeight(info.経度, info.緯度, finalHeight);

        Debug.Log($"SetOrigin実行後の値: ({cesiumGeoreference.latitude:F6}, {cesiumGeoreference.longitude:F6}, {cesiumGeoreference.height:F2}m)");

        // 2. 方位の補正: カメラの回転と現実の方位の「差分」を適用する
        // ARカメラがUnity空間で向いている方向(Virtual)と、現実の北(True)とのズレを解消します。

        // A. 現実の方位（真北基準 0-360度）
        float trueHeading = info.方位角;

        // B. Unity空間でのカメラの見かけの方位（Y軸回転）
        // カメラのForwardベクトルを水平面に投影して計算
        Vector3 cameraForwardFlat = mainCamera.transform.forward;
        cameraForwardFlat.y = 0;
        if (cameraForwardFlat.sqrMagnitude < 0.001f) cameraForwardFlat = Vector3.forward; // 真上/真下対策
        float virtualHeading = Quaternion.LookRotation(cameraForwardFlat, Vector3.up).eulerAngles.y;

        // C. 補正角度の計算: -(現実の方位 - Unityでの見かけの方位)
        // これにより「Unityの北(Z軸)」が「現実の北」と一致するように世界を回転させます
        float headingCorrection = -(trueHeading - virtualHeading);

        cesiumGeoreference.transform.rotation = Quaternion.Euler(0, headingCorrection, 0);

        Debug.Log($"Georeference回転を設定: 補正角 {headingCorrection:F2}度 (True:{trueHeading:F2} - Virtual:{virtualHeading:F2})");

        hasSetOrigin = true;

        if (showSyncLog)
        {
            Debug.Log($"原点位置: ({info.緯度:F6}, {info.経度:F6}, {cesiumGeoreference.height:F2}m)");
        }

        // 初回同期成功をログ
        if (!hasLoggedFirstSync && showSyncLog)
        {
            hasLoggedFirstSync = true;
            Debug.Log($"<color=cyan>ARCesiumCoordinator: 同期完了</color>");
        }

        // ※注意: 以前のコードにあった「毎フレーム Georeference をカメラ位置に追従させる処理」は削除しました。
        // 原点を固定しないと、自分が歩いても景色がついてきてしまう(Treadmill効果)ためです。
        // SetOriginLongitudeLatitudeHeight を行った時点で、Unityの原点は地球上の正しい位置に固定されています。
    }

    /// <summary>
    /// 位置同期を手動でトリガー（外部使用向け）
    /// </summary>
    public void ForceSync()
    {
        hasSetOrigin = false; // 強制再同期のためにフラグをリセット
        SynchronizePosition();
    }

    /// <summary>
    /// 現在の同期状態を取得
    /// </summary>
    public bool IsSynced()
    {
        if (spatialDataProvider == null)
        {
            return false;
        }

        return spatialDataProvider.IsAligned && hasSetOrigin;
    }

    /// <summary>
    /// 実測地上高を使って高度を補正
    /// </summary>
    /// <param name="measuredGroundHeight">実測地上高（メートル）</param>
    /// <returns>補正が成功したかどうか</returns>
    public bool AdjustHeightWithMeasuredGroundHeight(float measuredGroundHeight)
    {
        // 有効性チェック: 原点が未設定
        if (!hasSetOrigin)
        {
            Debug.LogWarning("高度補正失敗: 原点が未設定です");
            return false;
        }

        // 有効性チェック: cesiumGeoreferenceがnull
        if (cesiumGeoreference == null)
        {
            Debug.LogWarning("高度補正失敗: CesiumGeoreferenceが見つかりません");
            return false;
        }

        // 有効性チェック: Cesium Terrain高度が未取得
        if (cachedTerrainHeight < 0)
        {
            Debug.LogWarning("高度補正失敗: Cesium Terrain高度が未取得です");
            return false;
        }

        // 有効性チェック: 実測地上高が無効
        if (measuredGroundHeight < 0)
        {
            Debug.LogWarning("高度補正失敗: 実測地上高が無効です");
            return false;
        }

        // 新しい高度を計算
        double newHeight = cachedTerrainHeight + measuredGroundHeight;

        // 補正前の高度を保存（ログ用）
        double oldHeight = cesiumGeoreference.height;

        // 高度オフセット（誤差）を計算
        if (spatialDataProvider != null)
        {
            SpatialInfo info = spatialDataProvider.CurrentSpatialInfo;
            heightOffset = (float)(info.高度 - newHeight);
            isHeightAdjusted = true;

            Debug.Log($"<color=yellow>高度オフセット計算: GPS楕円体高={info.高度:F2}m - 正しい高度={newHeight:F2}m = {heightOffset:F2}m</color>");
        }

        // 高度のみを更新（緯度経度は現在の値を使用）
        cesiumGeoreference.SetOriginLongitudeLatitudeHeight(
            cesiumGeoreference.longitude,
            cesiumGeoreference.latitude,
            newHeight
        );

        // 成功ログ
        Debug.Log($"<color=green>高度補正実行成功!</color>");
        Debug.Log($"  Cesium Terrain: {cachedTerrainHeight:F2}m");
        Debug.Log($"  実測地上高: {measuredGroundHeight:F2}m");
        Debug.Log($"  補正前の高度: {oldHeight:F2}m → 補正後の高度: {newHeight:F2}m");
        Debug.Log($"  以降、GPS高度から{heightOffset:F2}mを引いた値を使用します");

        return true;
    }
}
