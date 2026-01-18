using UnityEngine;
using UnityEngine.UI;
using UnityEngine.EventSystems;
using TMPro;

/// <summary>
/// 高度補正ボタン「ホ」
/// デバッグ表示がONの時のみ表示される
/// </summary>
public class HeightAdjustButton : MonoBehaviour, IPointerClickHandler
{
    [Header("UI Components")]
    [Tooltip("ボタンの背景画像")]
    public Image buttonImage;

    [Tooltip("「ホ」テキスト")]
    public TMP_Text buttonText;

    [Tooltip("CanvasGroup（表示制御用）")]
    public CanvasGroup canvasGroup;

    [Header("References")]
    [Tooltip("デバッグ切り替えボタン")]
    public DebugToggleButton debugToggleButton;

    [Tooltip("SpatialDebugUI")]
    public SpatialDebugUI spatialDebugUI;

    [Header("Button Color")]
    [Tooltip("ボタンの色")]
    public Color buttonColor = new Color(1f, 0.5f, 0f, 1f); // オレンジ

    [Header("Debug")]
    [Tooltip("デバッグログを表示")]
    public bool showDebugLog = true;

    void Start()
    {
        // CanvasGroupがなければ自動追加
        if (canvasGroup == null)
        {
            canvasGroup = GetComponent<CanvasGroup>();
            if (canvasGroup == null)
            {
                canvasGroup = gameObject.AddComponent<CanvasGroup>();
                Debug.Log("<color=yellow>HeightAdjustButton: CanvasGroupを自動追加しました</color>");
            }
        }

        // ボタンの色を設定
        if (buttonImage != null)
        {
            buttonImage.color = buttonColor;
        }

        // 参照チェック
        ValidateReferences();

        // 初期表示状態を更新
        UpdateVisibility();
    }

    void Update()
    {
        // デバッグトグルの状態に応じて表示/非表示を切り替え
        UpdateVisibility();
    }

    /// <summary>
    /// DebugToggleButtonの状態に応じて表示/非表示を切り替え
    /// </summary>
    private void UpdateVisibility()
    {
        if (debugToggleButton == null || canvasGroup == null)
        {
            return;
        }

        // InfoOnly(緑) または AllVisible(青) の時のみ表示
        DebugToggleButton.DebugState state = debugToggleButton.CurrentState;
        bool shouldBeVisible = (state == DebugToggleButton.DebugState.InfoOnly ||
                                state == DebugToggleButton.DebugState.AllVisible);

        // CanvasGroupで表示/非表示を制御（Update()は動き続ける）
        float targetAlpha = shouldBeVisible ? 1f : 0f;
        bool targetInteractable = shouldBeVisible;

        if (canvasGroup.alpha != targetAlpha || canvasGroup.interactable != targetInteractable)
        {
            canvasGroup.alpha = targetAlpha;
            canvasGroup.interactable = targetInteractable;
            canvasGroup.blocksRaycasts = targetInteractable;

            if (showDebugLog)
            {
                Debug.Log($"<color=yellow>ホボタン表示状態変更: {shouldBeVisible} (state={state}, alpha={targetAlpha})</color>");
            }
        }
    }

    /// <summary>
    /// タップされた時の処理（IPointerClickHandlerインターフェース）
    /// </summary>
    public void OnPointerClick(PointerEventData eventData)
    {
        // 必ずログを出力（タップ検出の確認用）
        Debug.Log($"<color=magenta>★★★ HeightAdjustButton: タップ検出！ ★★★</color>");

        // 高度補正を実行
        ExecuteHeightAdjustment();
    }

    /// <summary>
    /// ボタンがクリックされた時の処理（Button OnClick用）
    /// </summary>
    public void OnButtonClick()
    {
        // OnPointerClick と同じ処理
        OnPointerClick(null);
    }

    /// <summary>
    /// 高度補正を実行
    /// </summary>
    private void ExecuteHeightAdjustment()
    {
        if (spatialDebugUI == null)
        {
            Debug.LogWarning("HeightAdjustButton: spatialDebugUI が設定されていません");
            return;
        }

        // SpatialDebugUI の公開メソッドを呼び出し
        spatialDebugUI.ExecuteHeightAdjustment();

        if (showDebugLog)
        {
            Debug.Log("<color=cyan>HeightAdjustButton: 高度補正を実行しました</color>");
        }
    }

    /// <summary>
    /// 参照が正しく設定されているか確認
    /// </summary>
    private void ValidateReferences()
    {
        bool hasError = false;

        if (buttonImage == null)
        {
            Debug.LogWarning("HeightAdjustButton: buttonImage が設定されていません");
            hasError = true;
        }

        if (buttonText == null)
        {
            Debug.LogWarning("HeightAdjustButton: buttonText が設定されていません");
            hasError = true;
        }

        if (debugToggleButton == null)
        {
            Debug.LogWarning("HeightAdjustButton: debugToggleButton が設定されていません");
            hasError = true;
        }

        if (spatialDebugUI == null)
        {
            Debug.LogWarning("HeightAdjustButton: spatialDebugUI が設定されていません");
            hasError = true;
        }

        if (!hasError && showDebugLog)
        {
            Debug.Log("<color=green>HeightAdjustButton: 全ての参照が正しく設定されています</color>");
        }
    }
}
