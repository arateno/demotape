using UnityEngine;
using System.Collections.Generic;

/// <summary>
/// Cesium 3Dモデルの透明度を制御
/// </summary>
public class CesiumTransparencyController : MonoBehaviour
{
    [Header("Transparency Settings")]
    [Tooltip("透明度（0=完全透明、1=不透明）")]
    [Range(0f, 1f)]
    public float opacity = 0.5f;

    [Tooltip("起動時に自動適用")]
    public bool applyOnStart = true;

    [Tooltip("更新頻度（秒）- 新しく生成されたタイルにも適用")]
    [Range(0.5f, 5.0f)]
    public float updateInterval = 1.0f;

    [Header("Filter")]
    [Tooltip("CesiumDirectionIndicatorを除外")]
    public bool excludeDirectionIndicator = true;

    [Header("Debug")]
    [Tooltip("デバッグログを表示")]
    public bool showDebugLog = false;

    [Tooltip("マテリアル情報を詳細表示")]
    public bool showMaterialDetails = false;

    private HashSet<Renderer> processedRenderers = new HashSet<Renderer>();
    private float previousOpacity = -1f;
    private float lastUpdateTime = 0f;

    void Start()
    {
        if (applyOnStart)
        {
            ApplyTransparency();
        }
    }

    void Update()
    {
        // 定期的に新しいレンダラーをチェック
        if (Time.time - lastUpdateTime >= updateInterval)
        {
            ApplyTransparency();
            lastUpdateTime = Time.time;
        }

        // Inspectorで値が変更された場合は即座に更新
        if (Mathf.Abs(opacity - previousOpacity) > 0.01f)
        {
            processedRenderers.Clear(); // 全て再処理
            ApplyTransparency();
        }
    }

    /// <summary>
    /// 全ての子オブジェクトのマテリアルに透明度を適用
    /// </summary>
    public void ApplyTransparency()
    {
        Renderer[] renderers = GetComponentsInChildren<Renderer>(true);
        int newCount = 0;
        int totalCount = 0;

        foreach (Renderer renderer in renderers)
        {
            // CesiumDirectionIndicatorを除外
            if (excludeDirectionIndicator && renderer.GetComponentInParent<CesiumDirectionIndicator>() != null)
            {
                continue;
            }

            // 新しいレンダラーのみ処理
            bool isNew = !processedRenderers.Contains(renderer);
            if (isNew)
            {
                processedRenderers.Add(renderer);
            }

            foreach (Material mat in renderer.materials)
            {
                if (showMaterialDetails && isNew)
                {
                    Debug.Log($"マテリアル: {mat.name}, シェーダー: {mat.shader.name}");
                    LogMaterialProperties(mat);
                }

                SetMaterialTransparent(mat, opacity);
                totalCount++;
                if (isNew) newCount++;
            }
        }

        previousOpacity = opacity;

        if (showDebugLog && newCount > 0)
        {
            Debug.Log($"CesiumTransparencyController: 新規{newCount}個, 合計{totalCount}個のマテリアルに透明度{opacity:F2}を適用");
        }
    }

    /// <summary>
    /// マテリアルのプロパティをログに出力（デバッグ用）
    /// </summary>
    private void LogMaterialProperties(Material mat)
    {
        string properties = "プロパティ: ";
        if (mat.HasProperty("_Color")) properties += "_Color, ";
        if (mat.HasProperty("_BaseColor")) properties += "_BaseColor, ";
        if (mat.HasProperty("_MainTex")) properties += "_MainTex, ";
        if (mat.HasProperty("_Mode")) properties += "_Mode, ";
        Debug.Log(properties);
    }

    /// <summary>
    /// マテリアルを透明にして透明度を設定
    /// </summary>
    private void SetMaterialTransparent(Material mat, float alpha)
    {
        // Rendering Modeを透明に変更
        mat.SetFloat("_Mode", 3); // 3 = Transparent
        mat.SetInt("_SrcBlend", (int)UnityEngine.Rendering.BlendMode.SrcAlpha);
        mat.SetInt("_DstBlend", (int)UnityEngine.Rendering.BlendMode.OneMinusSrcAlpha);
        mat.SetInt("_ZWrite", 0);
        mat.DisableKeyword("_ALPHATEST_ON");
        mat.EnableKeyword("_ALPHABLEND_ON");
        mat.DisableKeyword("_ALPHAPREMULTIPLY_ON");
        mat.renderQueue = 3000;

        // 色の透明度を設定
        if (mat.HasProperty("_Color"))
        {
            Color color = mat.color;
            color.a = alpha;
            mat.color = color;
        }

        // BaseColorがある場合（URPなど）
        if (mat.HasProperty("_BaseColor"))
        {
            Color color = mat.GetColor("_BaseColor");
            color.a = alpha;
            mat.SetColor("_BaseColor", color);
        }
    }

    /// <summary>
    /// 透明度を設定（外部から呼び出し可能）
    /// </summary>
    public void SetOpacity(float alpha)
    {
        opacity = Mathf.Clamp01(alpha);
        ApplyTransparency();
    }

    /// <summary>
    /// プリセット: 少し透明
    /// </summary>
    public void SetSlightlyTransparent()
    {
        SetOpacity(0.7f);
    }

    /// <summary>
    /// プリセット: 半透明
    /// </summary>
    public void SetHalfTransparent()
    {
        SetOpacity(0.5f);
    }

    /// <summary>
    /// プリセット: かなり透明
    /// </summary>
    public void SetVeryTransparent()
    {
        SetOpacity(0.3f);
    }

    /// <summary>
    /// プリセット: 不透明に戻す
    /// </summary>
    public void SetOpaque()
    {
        SetOpacity(1.0f);
    }
}
