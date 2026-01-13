using UnityEngine;

/// <summary>
/// CesiumGeoreference配下の全レンダラーの透明度を制御
/// </summary>
public class CesiumGeoreferenceTransparency : MonoBehaviour
{
    [Header("Settings")]
    [Tooltip("透明度（0=完全透明、1=完全不透明）")]
    [Range(0f, 1f)]
    public float opacity = 0.5f;

    [Header("Target")]
    [Tooltip("透明度を適用するCesiumGeoreference")]
    public GameObject cesiumGeoreference;

    private float previousOpacity = -1f;

    void Start()
    {
        ApplyOpacityToAllRenderers();
    }

    void Update()
    {
        // Inspectorで値が変更された場合のみ更新
        if (Mathf.Abs(opacity - previousOpacity) > 0.001f)
        {
            ApplyOpacityToAllRenderers();
        }
    }

    /// <summary>
    /// CesiumGeoreference配下の全レンダラーに透明度を適用
    /// </summary>
    private void ApplyOpacityToAllRenderers()
    {
        if (cesiumGeoreference == null)
        {
            Debug.LogWarning("CesiumGeoreferenceTransparency: CesiumGeoreference is null");
            return;
        }

        // CesiumGeoreference配下の全レンダラーを取得
        Renderer[] renderers = cesiumGeoreference.GetComponentsInChildren<Renderer>(true);

        int modifiedCount = 0;

        foreach (Renderer renderer in renderers)
        {
            // 各レンダラーのマテリアルを透明化
            foreach (Material mat in renderer.materials)
            {
                // マテリアルを透明モードに設定
                SetMaterialTransparent(mat);

                // Alpha値を設定
                Color color = mat.color;
                color.a = opacity;
                mat.color = color;

                modifiedCount++;
            }
        }

        previousOpacity = opacity;

        Debug.Log($"CesiumGeoreferenceTransparency: {modifiedCount} マテリアルの透明度を {opacity:F2} に設定");
    }

    /// <summary>
    /// マテリアルを透明モードに設定（URP）
    /// </summary>
    private void SetMaterialTransparent(Material material)
    {
        // URPのTransparentモード設定
        material.SetFloat("_Surface", 1); // 1 = Transparent
        material.SetFloat("_Blend", 0); // 0 = Alpha blending

        // レンダーキューを透明に設定
        material.renderQueue = 3000;

        // 必要なキーワードを有効化
        material.EnableKeyword("_SURFACE_TYPE_TRANSPARENT");
        material.EnableKeyword("_ALPHAPREMULTIPLY_ON");

        // ZWriteを無効化（透明オブジェクトの標準）
        material.SetInt("_ZWrite", 0);

        // ソースブレンドとデスティネーションブレンドを設定
        material.SetInt("_SrcBlend", (int)UnityEngine.Rendering.BlendMode.SrcAlpha);
        material.SetInt("_DstBlend", (int)UnityEngine.Rendering.BlendMode.OneMinusSrcAlpha);
    }

    /// <summary>
    /// 透明度を設定（外部から呼び出し可能）
    /// </summary>
    public void SetOpacity(float newOpacity)
    {
        opacity = Mathf.Clamp01(newOpacity);
        ApplyOpacityToAllRenderers();
    }
}
