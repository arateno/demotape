using UnityEngine;

/// <summary>
/// Cesium 3Dモデルの表示/非表示を制御（Raycast用コライダーは維持）
/// カメラのcullingMaskを使用してレイヤー単位で制御
/// CesiumGeoreference GameObject にアタッチして使用
/// </summary>
public class CesiumVisibilityController : MonoBehaviour
{
    [Header("Settings")]
    [Tooltip("3Dモデルを表示するか（false=Raycast用に非表示）")]
    public bool showModels = true;

    [Tooltip("制御するカメラ（nullの場合はCamera.mainを使用）")]
    public Camera targetCamera;

    [Tooltip("Cesium3Dレイヤーの名前")]
    public string cesiumLayerName = "Cesium3D";

    [Header("Debug")]
    [Tooltip("デバッグログを表示")]
    public bool showDebugLog = false;

    private bool previousShowModels = true;
    private int cesiumLayerMask;

    void Start()
    {
        // カメラが設定されていなければCamera.mainを使用
        if (targetCamera == null)
        {
            targetCamera = Camera.main;
        }

        if (targetCamera == null)
        {
            Debug.LogError("CesiumVisibilityController: カメラが見つかりません");
            return;
        }

        // Cesium3Dレイヤーのマスクを計算
        int layerNumber = LayerMask.NameToLayer(cesiumLayerName);
        if (layerNumber == -1)
        {
            Debug.LogError($"CesiumVisibilityController: レイヤー '{cesiumLayerName}' が見つかりません。Project Settings → Tags and Layers で作成してください。");
            return;
        }

        cesiumLayerMask = 1 << layerNumber;

        if (showDebugLog)
        {
            Debug.Log($"CesiumVisibilityController: レイヤー '{cesiumLayerName}' (番号: {layerNumber}) を使用");
        }

        // 初期状態を適用
        ApplyVisibility();
    }

    void Update()
    {
        // Inspectorで値が変更された場合のみ更新
        if (showModels != previousShowModels)
        {
            ApplyVisibility();
        }
    }

    /// <summary>
    /// カメラのcullingMaskを変更してレイヤー全体を表示/非表示
    /// コライダーは影響を受けない（Raycast用）
    /// </summary>
    private void ApplyVisibility()
    {
        if (targetCamera == null || cesiumLayerMask == 0)
        {
            return;
        }

        if (showModels)
        {
            // レイヤーをcullingMaskに含める（表示）
            targetCamera.cullingMask |= cesiumLayerMask;
        }
        else
        {
            // レイヤーをcullingMaskから除外（非表示）
            targetCamera.cullingMask &= ~cesiumLayerMask;
        }

        previousShowModels = showModels;

        if (showDebugLog)
        {
            string status = showModels ? "表示" : "非表示";
            Debug.Log($"<color=cyan>CesiumVisibilityController: Cesium3Dレイヤーを{status}に設定</color>");
        }
    }

    /// <summary>
    /// 表示/非表示を切り替え（外部から呼び出し可能）
    /// </summary>
    public void SetVisible(bool visible)
    {
        showModels = visible;
        ApplyVisibility();
    }

    /// <summary>
    /// 表示/非表示をトグル
    /// </summary>
    public void ToggleVisibility()
    {
        showModels = !showModels;
        ApplyVisibility();
    }
}
