using UnityEngine;

/// <summary>
/// Cesium座標系の方向を可視化（デバッグ用）
/// 北（赤）、東（緑）、上（青）の矢印を表示
/// </summary>
public class CesiumDirectionIndicator : MonoBehaviour
{
    [Header("Settings")]
    [Tooltip("矢印を表示するか")]
    public bool showIndicators = true;

    [Tooltip("矢印の長さ（メートル）")]
    public float arrowLength = 10f;

    [Tooltip("矢印の太さ")]
    public float arrowWidth = 0.1f;

    [Header("Colors")]
    [Tooltip("北方向の色（赤）")]
    public Color northColor = Color.red;

    [Tooltip("東方向の色（緑）")]
    public Color eastColor = Color.green;

    [Tooltip("上方向の色（青）")]
    public Color upColor = Color.blue;

    private LineRenderer northLine;
    private LineRenderer eastLine;
    private LineRenderer upLine;
    private Material sharedMaterial; // 共有マテリアル（メモリリーク回避）

    void Start()
    {
        // マテリアルを一度だけ作成
        sharedMaterial = new Material(Shader.Find("Sprites/Default"));

        CreateDirectionLines();
    }

    void Update()
    {
        if (northLine != null && eastLine != null && upLine != null)
        {
            northLine.enabled = showIndicators;
            eastLine.enabled = showIndicators;
            upLine.enabled = showIndicators;

            if (showIndicators)
            {
                UpdateDirectionLines();
            }
        }
    }

    void OnDestroy()
    {
        // マテリアルを破棄してメモリリークを防ぐ
        if (sharedMaterial != null)
        {
            Destroy(sharedMaterial);
        }
    }

    /// <summary>
    /// 方向を示すLineRendererを作成
    /// </summary>
    private void CreateDirectionLines()
    {
        // 北方向（ローカルZ軸 = 赤）
        northLine = CreateLine("North", northColor);

        // 東方向（ローカルX軸 = 緑）
        eastLine = CreateLine("East", eastColor);

        // 上方向（ローカルY軸 = 青）
        upLine = CreateLine("Up", upColor);

        UpdateDirectionLines();
    }

    /// <summary>
    /// LineRendererを作成
    /// </summary>
    private LineRenderer CreateLine(string name, Color color)
    {
        GameObject lineObj = new GameObject($"Direction_{name}");
        lineObj.transform.SetParent(transform);
        lineObj.transform.localPosition = Vector3.zero;
        lineObj.transform.localRotation = Quaternion.identity;

        LineRenderer line = lineObj.AddComponent<LineRenderer>();
        line.startWidth = arrowWidth;
        line.endWidth = arrowWidth;
        line.positionCount = 2;
        line.material = sharedMaterial; // 共有マテリアルを使用
        line.startColor = color;
        line.endColor = color;
        line.useWorldSpace = false; // ローカル座標で描画

        return line;
    }

    /// <summary>
    /// 各方向の矢印を更新
    /// </summary>
    private void UpdateDirectionLines()
    {
        // 北方向（ローカル+Z）
        northLine.SetPosition(0, Vector3.zero);
        northLine.SetPosition(1, Vector3.forward * arrowLength);

        // 東方向（ローカル+X）
        eastLine.SetPosition(0, Vector3.zero);
        eastLine.SetPosition(1, Vector3.right * arrowLength);

        // 上方向（ローカル+Y）
        upLine.SetPosition(0, Vector3.zero);
        upLine.SetPosition(1, Vector3.up * arrowLength);
    }

    /// <summary>
    /// 表示/非表示を切り替え（外部から呼び出し可能）
    /// </summary>
    public void ToggleIndicators()
    {
        showIndicators = !showIndicators;
    }
}
