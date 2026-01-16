using UnityEngine;
using UnityEngine.UI;
using UnityEngine.EventSystems;
using TMPro;

/// <summary>
/// デバッグ表示の切り替えボタン
/// 3つの状態をループ: AllHidden(黒) → InfoOnly(緑) → AllVisible(青) → AllHidden...
/// </summary>
public class DebugToggleButton : MonoBehaviour, IPointerClickHandler
{
    /// <summary>
    /// デバッグ表示の状態
    /// </summary>
    public enum DebugState
    {
        AllHidden = 0,      // 黒、全て非表示
        InfoOnly = 1,       // 緑、Info + List 表示
        AllVisible = 2      // 青、全て表示
    }

    [Header("UI Components")]
    [Tooltip("ボタンの背景画像")]
    public Image buttonImage;

    [Tooltip("「デ」テキスト")]
    public TMP_Text buttonText;

    [Header("Target GameObjects")]
    [Tooltip("DebugInfo GameObject")]
    public GameObject debugInfoObject;

    [Tooltip("CommentList GameObject")]
    public GameObject commentListObject;

    [Tooltip("Cesium表示制御")]
    public CesiumVisibilityController cesiumVisibility;

    [Header("State Colors")]
    [Tooltip("状態0の色（全て非表示）")]
    public Color stateColorHidden = Color.black;

    [Tooltip("状態1の色（Info + List 表示）")]
    public Color stateColorInfoOnly = Color.green;

    [Tooltip("状態2の色（全て表示）")]
    public Color stateColorAllVisible = Color.blue;

    [Header("Debug")]
    [Tooltip("デバッグログを表示")]
    public bool showDebugLog = true;

    // 現在の状態
    private DebugState currentState = DebugState.AllHidden;

    void Start()
    {
        // 初期状態を適用（全て非表示）
        ApplyState(DebugState.AllHidden);

        // 参照チェック
        ValidateReferences();
    }

    /// <summary>
    /// タップされた時の処理（IPointerClickHandlerインターフェース）
    /// </summary>
    public void OnPointerClick(PointerEventData eventData)
    {
        // 必ずログを出力（タップ検出の確認用）
        Debug.Log($"<color=magenta>★★★ DebugToggleButton: タップ検出！ ★★★</color>");

        // 状態を進める（0→1→2→0...）
        currentState = (DebugState)(((int)currentState + 1) % 3);
        ApplyState(currentState);

        if (showDebugLog)
        {
            Debug.Log($"<color=cyan>DebugToggleButton: 状態変更 → {currentState}</color>");
        }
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
    /// 指定された状態を適用
    /// </summary>
    private void ApplyState(DebugState state)
    {
        switch (state)
        {
            case DebugState.AllHidden:
                // 黒、全て非表示
                if (buttonImage != null)
                {
                    buttonImage.color = stateColorHidden;
                }

                if (debugInfoObject != null)
                {
                    debugInfoObject.SetActive(false);
                }

                if (commentListObject != null)
                {
                    commentListObject.SetActive(false);
                }

                if (cesiumVisibility != null)
                {
                    cesiumVisibility.SetVisible(false);
                }

                if (showDebugLog)
                {
                    Debug.Log("<color=yellow>デバッグ表示: 全て非表示</color>");
                }
                break;

            case DebugState.InfoOnly:
                // 緑、Info + List 表示
                if (buttonImage != null)
                {
                    buttonImage.color = stateColorInfoOnly;
                }

                if (debugInfoObject != null)
                {
                    debugInfoObject.SetActive(true);
                }

                if (commentListObject != null)
                {
                    commentListObject.SetActive(true);
                }

                if (cesiumVisibility != null)
                {
                    cesiumVisibility.SetVisible(false);
                }

                if (showDebugLog)
                {
                    Debug.Log("<color=yellow>デバッグ表示: Info + List のみ表示</color>");
                }
                break;

            case DebugState.AllVisible:
                // 青、全て表示
                if (buttonImage != null)
                {
                    buttonImage.color = stateColorAllVisible;
                }

                if (debugInfoObject != null)
                {
                    debugInfoObject.SetActive(true);
                }

                if (commentListObject != null)
                {
                    commentListObject.SetActive(true);
                }

                if (cesiumVisibility != null)
                {
                    cesiumVisibility.SetVisible(true);
                }

                if (showDebugLog)
                {
                    Debug.Log("<color=yellow>デバッグ表示: 全て表示</color>");
                }
                break;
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
            Debug.LogWarning("DebugToggleButton: buttonImage が設定されていません");
            hasError = true;
        }

        if (buttonText == null)
        {
            Debug.LogWarning("DebugToggleButton: buttonText が設定されていません");
            hasError = true;
        }

        if (debugInfoObject == null)
        {
            Debug.LogWarning("DebugToggleButton: debugInfoObject が設定されていません");
            hasError = true;
        }

        if (commentListObject == null)
        {
            Debug.LogWarning("DebugToggleButton: commentListObject が設定されていません");
            hasError = true;
        }

        if (cesiumVisibility == null)
        {
            Debug.LogWarning("DebugToggleButton: cesiumVisibility が設定されていません。3Dモデルの表示切り替えはスキップされます。");
            hasError = true;
        }

        if (!hasError && showDebugLog)
        {
            Debug.Log("<color=green>DebugToggleButton: 全ての参照が正しく設定されています</color>");
        }
    }

    /// <summary>
    /// 外部から現在の状態を取得
    /// </summary>
    public DebugState CurrentState => currentState;

    /// <summary>
    /// 外部から状態を直接設定
    /// </summary>
    public void SetState(DebugState state)
    {
        currentState = state;
        ApplyState(currentState);
    }
}
