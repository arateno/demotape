using UnityEngine;

/// <summary>
/// Cesium 3Dモデルを距離で制限（シンプル版）
/// カメラから一定距離以上のレンダラーを無効化
/// </summary>
public class CesiumRangeLimit : MonoBehaviour
{
    [Header("Range Settings")]
    [Tooltip("表示する最大距離（メートル）")]
    [Range(20, 500)]
    public float maxRenderDistance = 80f;

    [Tooltip("チェック頻度（秒）")]
    [Range(0.5f, 5.0f)]
    public float checkInterval = 1.0f;

    [Header("Debug")]
    [Tooltip("デバッグログを表示")]
    public bool showDebugLog = false;

    private Camera mainCamera;
    private float lastCheckTime = 0f;

    void Start()
    {
        mainCamera = Camera.main;
        if (mainCamera == null)
        {
            Debug.LogError("CesiumRangeLimit: Main camera not found");
            enabled = false;
        }
    }

    void Update()
    {
        // 定期的にチェック
        if (Time.time - lastCheckTime >= checkInterval)
        {
            CheckAndCullRenderers();
            lastCheckTime = Time.time;
        }
    }

    /// <summary>
    /// 全てのレンダラーをチェックして距離でカリング
    /// </summary>
    private void CheckAndCullRenderers()
    {
        if (mainCamera == null)
        {
            return;
        }

        Vector3 cameraPos = mainCamera.transform.position;
        Renderer[] allRenderers = GetComponentsInChildren<Renderer>(true);

        int culledCount = 0;
        int visibleCount = 0;

        foreach (Renderer renderer in allRenderers)
        {
            // レンダラーの位置とカメラの距離を計算
            float distance = Vector3.Distance(cameraPos, renderer.transform.position);

            // 距離に応じて有効/無効を切り替え
            bool shouldBeVisible = distance <= maxRenderDistance;

            if (renderer.enabled != shouldBeVisible)
            {
                renderer.enabled = shouldBeVisible;

                if (shouldBeVisible)
                {
                    visibleCount++;
                }
                else
                {
                    culledCount++;
                }
            }
        }

        if (showDebugLog && (culledCount > 0 || visibleCount > 0))
        {
            Debug.Log($"CesiumRangeLimit: Culled={culledCount}, Visible={visibleCount}, Range={maxRenderDistance}m");
        }
    }

    /// <summary>
    /// 表示範囲を設定（外部から呼び出し可能）
    /// </summary>
    public void SetMaxDistance(float distance)
    {
        maxRenderDistance = Mathf.Clamp(distance, 20f, 500f);
        CheckAndCullRenderers();
    }
}
