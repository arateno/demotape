using UnityEngine;
using TMPro;
using Google.XR.ARCoreExtensions;

/// <summary>
/// デバッグUIの表示管理
/// </summary>
public class SpatialDebugUI : MonoBehaviour
{
    [Header("UI Components")]
    [Tooltip("デバッグ情報を表示するテキストコンポーネント")]
    public TMP_Text debugInfoText;

    [Header("Data Source")]
    [Tooltip("空間データプロバイダー")]
    public SpatialDataProvider spatialDataProvider;

    void Update()
    {
        UpdateDisplay();
    }

    /// <summary>
    /// 現在の空間情報でデバッグUIを更新
    /// </summary>
    private void UpdateDisplay()
    {
        if (debugInfoText == null)
        {
            return;
        }

        if (spatialDataProvider == null)
        {
            debugInfoText.text = "SpatialDataProvider が見つかりません";
            return;
        }

        SpatialInfo info = spatialDataProvider.CurrentSpatialInfo;

        // フォーマットして表示
        debugInfoText.text = FormatSpatialInfo(info);
    }

    /// <summary>
    /// SpatialInfoを日本語デバッグ文字列にフォーマット
    /// </summary>
    private string FormatSpatialInfo(SpatialInfo info)
    {
        string stateText = GetEarthStateText(info.EarthState);

        // 有効でない、または有効なデータがない場合は最小限の情報を表示
        if (info.EarthState != EarthState.Enabled)
        {
            return $"Geospatial API 状態: {stateText}\n位置情報を取得中...";
        }

        // アライメントインジケーター
        string alignedText = info.IsAligned ? "O" : "X";

        // 距離計測のフォーマット
        string sDistanceText = info.ソフトウェア距離 >= 0
            ? $"{info.ソフトウェア距離:F1}m"
            : "---";

        string hDistanceText = info.ハードウェア距離 >= 0
            ? $"{info.ハードウェア距離:F1}m"
            : "---";

        string groundHeightText = info.地面からの高度 >= 0
            ? $"(地上{info.地面からの高度:F1}m)"
            : "";

        // 完全なデバッグ文字列を構築
        return
            $"Geospatial API 状態: {stateText} {alignedText}\n\n" +
            $"緯度, 経度, 高度: {info.緯度:F6}, {info.経度:F6}, {info.高度:F1}m {groundHeightText}\n" +
            $"方位角, 仰角: {info.方位角:F1}°, {info.仰角:F1}°\n" +
            $"推定誤差: 水平{info.推定精度.水平:F1}m, 垂直{info.推定精度.垂直:F1}m, 方位角{info.推定精度.方位:F1}°\n\n" +
            $"H距離: {hDistanceText}\n" +
            $"S距離: {sDistanceText}";
    }

    /// <summary>
    /// EarthState列挙型を日本語テキストに変換
    /// </summary>
    private string GetEarthStateText(EarthState state)
    {
        switch (state)
        {
            case EarthState.Enabled:
                return "有効";
            case EarthState.ErrorInternal:
                return "内部エラー";
            case EarthState.ErrorNotAuthorized:
                return "権限なし";
            default:
                return state.ToString();
        }
    }
}
