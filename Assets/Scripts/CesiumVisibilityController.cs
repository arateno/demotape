using UnityEngine;

/// <summary>
/// Cesium 3Dモデルの表示/非表示を制御（Raycast用コライダーは維持）
/// CesiumGeoreference GameObject にアタッチして使用
/// </summary>
public class CesiumVisibilityController : MonoBehaviour
{
    [Header("Settings")]
    [Tooltip("3Dモデルを表示するか（false=Raycast用に非表示）")]
    public bool showModels = true;

    [Header("Debug")]
    [Tooltip("デバッグログを表示")]
    public bool showDebugLog = false;

    private bool previousShowModels = true;

    void Start()
    {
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
    /// 配下の全レンダラーの表示/非表示を切り替え
    /// コライダーは常に有効なまま（Raycast用）
    /// </summary>
    private void ApplyVisibility()
    {
        // このGameObject配下の全レンダラーを取得
        Renderer[] renderers = GetComponentsInChildren<Renderer>(true);

        int count = 0;
        foreach (Renderer renderer in renderers)
        {
            renderer.enabled = showModels;
            count++;
        }

        previousShowModels = showModels;

        if (showDebugLog)
        {
            string status = showModels ? "表示" : "非表示";
            Debug.Log($"CesiumVisibilityController: {count} 個のレンダラーを{status}に設定");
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
