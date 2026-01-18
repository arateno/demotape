using UnityEngine;
using UnityEngine.EventSystems;
using TMPro;
using Google.XR.ARCoreExtensions;

/// <summary>
/// デバッグUIの表示管理
/// </summary>
public class SpatialDebugUI : MonoBehaviour, IPointerClickHandler
{
    [Header("UI Components")]
    [Tooltip("デバッグ情報を表示するテキストコンポーネント")]
    public TMP_Text debugInfoText;

    [Header("Data Source")]
    [Tooltip("空間データプロバイダー")]
    public SpatialDataProvider spatialDataProvider;

    [Tooltip("AR-Cesium連携コーディネーター（オプション）")]
    public ARCesiumCoordinator arCesiumCoordinator;

    [Tooltip("コメント入力マネージャー（キーボード状態の監視用）")]
    public CommentInputManager commentInputManager;

    [Header("Background Settings")]
    [Tooltip("文字背景を有効にする")]
    public bool enableTextBackground = true;

    [Tooltip("背景色（半透明推奨）")]
    public Color backgroundColor = new Color(0, 0, 0, 0.7f);

    [Tooltip("キーボード表示中の背景色")]
    public Color keyboardOpenBackgroundColor = new Color(1f, 0.31f, 0f, 0.7f); // #ff4f00 with alpha

    // 最後に表示したテキスト（キーボード表示中用）
    private string lastDisplayedText = "";

    // タップフィードバックコルーチンの参照
    private Coroutine tapFeedbackCoroutine = null;

    // タップフィードバック実行中フラグ
    private bool isTapFeedbackActive = false;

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

        // タップフィードバック実行中は更新をスキップ
        if (isTapFeedbackActive)
        {
            return;
        }

        // キーボードが開いている場合は、最後のテキストにオレンジ背景を適用
        if (commentInputManager != null && commentInputManager.IsKeyboardOpen)
        {
            if (!string.IsNullOrEmpty(lastDisplayedText) && enableTextBackground)
            {
                // オレンジ色の背景を適用
                string frozenText = ApplyTextBackground(lastDisplayedText, keyboardOpenBackgroundColor);
                debugInfoText.text = frozenText;
            }
            return;
        }

        if (spatialDataProvider == null)
        {
            debugInfoText.text = "SpatialDataProvider が見つかりません";
            return;
        }

        SpatialInfo info = spatialDataProvider.CurrentSpatialInfo;

        // フォーマットして表示
        string formattedText = FormatSpatialInfo(info);

        // 最後のテキストを保存（背景適用前のプレーンテキスト）
        lastDisplayedText = formattedText;

        // 文字背景を適用（通常色）
        if (enableTextBackground)
        {
            formattedText = ApplyTextBackground(formattedText, backgroundColor);
        }

        debugInfoText.text = formattedText;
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
            string message = $"Geospatial API 状態: {stateText}\n位置情報を取得中...";

            // Terrainが読み込まれている場合は表示
            if (arCesiumCoordinator != null)
            {
                float terrainHeight = arCesiumCoordinator.CesiumTerrainHeight;
                float 地上高 = arCesiumCoordinator.地上高;

                if (terrainHeight >= 0)
                {
                    string terrainText = $"{terrainHeight:F1}m";
                    string 地上高Text = 地上高 >= 0 ? $"{地上高:F1}m" : "---";
                    message += $"\n\nCesium地上高: {地上高Text} (Terrain: {terrainText})";
                }
            }

            return message;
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

        // 投射距離のロジック: H距離が有効で5m以下ならH、そうでなければS、どちらも無効なら非表示
        string projectionDistanceInfo = "";
        float projectionDistance = -1f;

        if (info.ハードウェア距離 >= 0 && info.ハードウェア距離 <= 5f)
        {
            // H距離が5m以下の場合
            projectionDistance = info.ハードウェア距離;
        }
        else if (info.ソフトウェア距離 >= 0)
        {
            // それ以外でS距離が有効な場合
            projectionDistance = info.ソフトウェア距離;
        }

        if (projectionDistance >= 0 || info.ハードウェア距離 >= 0 || info.ソフトウェア距離 >= 0)
        {
            string projectionText = projectionDistance >= 0 ? $"{projectionDistance:F1}m" : "---";
            projectionDistanceInfo = $"投射距離: {projectionText} (H: {hDistanceText}, S: {sDistanceText})\n\n";
        }

        // Cesium地上高（Terrain）
        string cesiumGroundHeightInfo = "";
        if (arCesiumCoordinator != null)
        {
            float terrainHeight = arCesiumCoordinator.CesiumTerrainHeight;
            float 地上高 = arCesiumCoordinator.地上高;

            string terrainText = terrainHeight >= 0 ? $"{terrainHeight:F1}m" : "---";
            // 地上高は負の値も表示（高度ズレを可視化）
            string 地上高Text = (地上高 != -1f) ? $"{地上高:F1}m" : "---";

            cesiumGroundHeightInfo = $"Cesium地上高: {地上高Text} (Terrain: {terrainText})\n";
        }

        // 実測地上高
        string 実測地上高Text = info.実測地上高 >= 0 ? $"{info.実測地上高:F1}m" : "---";

        // Cesium位置合わせ状態
        string cesiumAlignedText = info.IsAligned ? "完了" : "未完了";

        // 高度の表示（補正済みかどうかで変える）
        string altitudeInfo = "";
        if (arCesiumCoordinator != null && arCesiumCoordinator.IsHeightAdjusted)
        {
            // 補正済み: 補正済高度を表示
            double correctedAltitude = arCesiumCoordinator.GetCorrectedAltitude(info.高度);
            altitudeInfo = $"高度: {info.高度:F1}m → {correctedAltitude:F1}m (補正済)\n";
        }
        else
        {
            // 補正前: GPS高度のみ
            altitudeInfo = $"高度: {info.高度:F1}m\n";
        }

        // 完全なデバッグ文字列を構築
        return
            $"緯度, 経度: {info.緯度:F6}, {info.経度:F6}\n" +
            altitudeInfo +
            $"方位角, 仰角: {info.方位角:F1}°, {info.仰角:F1}°\n\n" +
            $"Geospatial API状態: {stateText}{alignedText}\n" +
            $"推定誤差: 水平{info.推定精度.水平:F1}m, 垂直{info.推定精度.垂直:F1}m, 方位{info.推定精度.方位:F1}°\n\n" +
            projectionDistanceInfo +
            cesiumGroundHeightInfo +
            $"実測地上高: {実測地上高Text}\n" +
            $"Cesium位置合わせ: {cesiumAlignedText}";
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

    /// <summary>
    /// テキストに文字背景を適用（TextMeshProのmarkタグを使用）
    /// </summary>
    private string ApplyTextBackground(string text, Color color)
    {
        // 背景色を16進数に変換
        string hexColor = ColorUtility.ToHtmlStringRGBA(color);

        // 全テキストをmarkタグで囲む
        return $"<mark=#{hexColor}>{text}</mark>";
    }

    /// <summary>
    /// テキストに文字背景を適用（デフォルト色）
    /// </summary>
    private string ApplyTextBackground(string text)
    {
        return ApplyTextBackground(text, backgroundColor);
    }

    /// <summary>
    /// DebugInfoがタップされた時の処理
    /// </summary>
    public void OnPointerClick(PointerEventData eventData)
    {
        Debug.Log("<color=cyan>DebugInfo タップ検知</color>");
        ExecuteHeightAdjustment();
    }

    /// <summary>
    /// 高度補正を実行（外部から呼び出し可能）
    /// </summary>
    public void ExecuteHeightAdjustment()
    {
        Debug.Log("<color=magenta>★ 高度補正実行開始 ★</color>");

        // 既存のコルーチンを停止してから新しいコルーチンを起動
        if (tapFeedbackCoroutine != null)
        {
            StopCoroutine(tapFeedbackCoroutine);
        }
        tapFeedbackCoroutine = StartCoroutine(TapFeedback());

        // spatialDataProviderのチェック
        if (spatialDataProvider == null)
        {
            Debug.LogWarning("SpatialDataProvider が設定されていません");
            return;
        }

        // arCesiumCoordinatorのチェック
        if (arCesiumCoordinator == null)
        {
            Debug.LogWarning("ARCesiumCoordinator が設定されていません");
            return;
        }

        // 現在の空間情報を取得
        SpatialInfo info = spatialDataProvider.CurrentSpatialInfo;

        // 実測地上高を取得
        float measuredGroundHeight = info.実測地上高;

        Debug.Log($"実測地上高: {measuredGroundHeight:F2}m");

        // 実測地上高が有効な場合のみ補正を実行
        if (measuredGroundHeight >= 0)
        {
            bool success = arCesiumCoordinator.AdjustHeightWithMeasuredGroundHeight(measuredGroundHeight);

            if (success)
            {
                Debug.Log("<color=green>高度補正が完了しました</color>");
            }
            else
            {
                Debug.LogWarning("高度補正に失敗しました");
            }
        }
        else
        {
            Debug.LogWarning("実測地上高が無効です。端末を地面に向けて45度以上傾けてください。");
        }
    }

    /// <summary>
    /// タップ時の視覚的フィードバック（背景色が一瞬青になる）
    /// </summary>
    private System.Collections.IEnumerator TapFeedback()
    {
        Debug.Log("<color=yellow>TapFeedback コルーチン開始</color>");

        if (debugInfoText == null)
        {
            Debug.LogWarning("TapFeedback: debugInfoText が null");
            tapFeedbackCoroutine = null;
            yield break;
        }

        // フィードバック実行中フラグをON
        isTapFeedbackActive = true;

        // 最後に表示したテキストを使用
        string displayText = lastDisplayedText;
        if (string.IsNullOrEmpty(displayText))
        {
            displayText = debugInfoText.text;
        }

        // 透過なしの青色背景
        Color feedbackColor = new Color(0f, 0f, 1f, 1f); // 純粋な青（透過なし）
        Debug.Log($"背景色を青に変更");

        // 青色背景を適用
        string blueBackgroundText = ApplyTextBackground(displayText, feedbackColor);
        debugInfoText.text = blueBackgroundText;

        // 0.2秒待機
        yield return new WaitForSeconds(0.2f);

        // 元の背景色に戻す
        string originalBackgroundText = ApplyTextBackground(displayText, backgroundColor);
        debugInfoText.text = originalBackgroundText;
        Debug.Log($"背景色を元に戻しました");

        // フィードバック実行中フラグをOFF
        isTapFeedbackActive = false;

        // コルーチン終了
        tapFeedbackCoroutine = null;
    }
}
