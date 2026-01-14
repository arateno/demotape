using UnityEngine;
using CesiumForUnity;

/// <summary>
/// Cesium3Dタイルの表示範囲を距離で制限
/// </summary>
public class CesiumDistanceCuller : MonoBehaviour
{
    [Header("Culling Settings")]
    [Tooltip("表示する最大距離（メートル）")]
    [Range(10, 500)]
    public float maxRenderDistance = 80f;

    [Tooltip("カリング判定の更新頻度（秒）")]
    [Range(0.1f, 2.0f)]
    public float updateInterval = 0.5f;

    [Header("References")]
    [Tooltip("Cesium3DTileset（自動検索）")]
    public Cesium3DTileset tileset;

    [Header("Debug")]
    [Tooltip("デバッグログを表示")]
    public bool showDebugLog = false;

    private Camera mainCamera;
    private float lastUpdateTime = 0f;

    void Start()
    {
        mainCamera = Camera.main;
        if (mainCamera == null)
        {
            Debug.LogError("CesiumDistanceCuller: Main camera not found");
            enabled = false;
            return;
        }

        // Cesium3DTilesetを自動検索
        if (tileset == null)
        {
            tileset = GetComponentInChildren<Cesium3DTileset>();
            if (tileset == null)
            {
                Debug.LogError("CesiumDistanceCuller: Cesium3DTileset not found");
                enabled = false;
                return;
            }
        }

        // 初回のカリング設定
        ApplyDistanceCulling();
    }

    void Update()
    {
        // 定期的にカリング設定を更新
        if (Time.time - lastUpdateTime >= updateInterval)
        {
            ApplyDistanceCulling();
            lastUpdateTime = Time.time;
        }
    }

    /// <summary>
    /// 距離ベースのカリング設定を適用
    /// </summary>
    private void ApplyDistanceCulling()
    {
        if (tileset == null || mainCamera == null)
        {
            return;
        }

        // Maximum Screen Space Errorを距離に応じて調整
        // 値を大きくすると、遠くのタイルが読み込まれにくくなる
        // 80mの場合: 32に設定することで、遠距離のタイルをカット
        float screenSpaceError = CalculateScreenSpaceError(maxRenderDistance);
        tileset.maximumScreenSpaceError = screenSpaceError;

        // カリングされたタイルの品質を下げる
        tileset.enforceCulledScreenSpaceError = true;
        tileset.culledScreenSpaceError = screenSpaceError * 2f;

        if (showDebugLog && Time.frameCount % 300 == 0)
        {
            Debug.Log($"CesiumDistanceCuller: Max distance={maxRenderDistance}m, ScreenSpaceError={screenSpaceError:F1}");
        }
    }

    /// <summary>
    /// 距離からScreen Space Errorを計算
    /// </summary>
    private float CalculateScreenSpaceError(float distance)
    {
        // 距離が短いほど高品質（小さいエラー値）
        // 80m: 32, 150m: 16, 300m: 8
        if (distance <= 80f)
        {
            return 32f;
        }
        else if (distance <= 150f)
        {
            return 16f;
        }
        else
        {
            return 8f;
        }
    }

    /// <summary>
    /// 最大表示距離を設定（外部から呼び出し可能）
    /// </summary>
    public void SetMaxRenderDistance(float distance)
    {
        maxRenderDistance = Mathf.Clamp(distance, 10f, 500f);
        ApplyDistanceCulling();
    }

    /// <summary>
    /// プリセット: 近距離表示（50m）
    /// </summary>
    public void SetNearRange()
    {
        SetMaxRenderDistance(50f);
    }

    /// <summary>
    /// プリセット: 中距離表示（80m）
    /// </summary>
    public void SetMediumRange()
    {
        SetMaxRenderDistance(80f);
    }

    /// <summary>
    /// プリセット: 遠距離表示（150m）
    /// </summary>
    public void SetFarRange()
    {
        SetMaxRenderDistance(150f);
    }
}
