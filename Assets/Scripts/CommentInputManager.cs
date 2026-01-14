using UnityEngine;
using TMPro;

/// <summary>
/// コメント入力の管理
/// </summary>
public class CommentInputManager : MonoBehaviour
{
    [Header("UI Components")]
    [Tooltip("TextMeshPro InputFieldコンポーネント")]
    public TMP_InputField inputField;

    [Header("Settings")]
    [Tooltip("デバッグログを表示")]
    public bool showDebugLog = true;

    void Start()
    {
        if (inputField == null)
        {
            Debug.LogError("CommentInputManager: inputField is null");
            return;
        }

        // InputFieldのイベントリスナーを設定
        inputField.onSelect.AddListener(OnInputFieldSelected);
        inputField.onDeselect.AddListener(OnInputFieldDeselected);
        inputField.onEndEdit.AddListener(OnInputFieldEndEdit);
        inputField.onValueChanged.AddListener(OnInputFieldValueChanged);
    }

    void OnDestroy()
    {
        if (inputField != null)
        {
            // イベントリスナーをクリーンアップ
            inputField.onSelect.RemoveListener(OnInputFieldSelected);
            inputField.onDeselect.RemoveListener(OnInputFieldDeselected);
            inputField.onEndEdit.RemoveListener(OnInputFieldEndEdit);
            inputField.onValueChanged.RemoveListener(OnInputFieldValueChanged);
        }
    }

    /// <summary>
    /// InputFieldが選択された時（タップされた時）
    /// </summary>
    private void OnInputFieldSelected(string text)
    {
        if (showDebugLog)
        {
            Debug.Log("CommentInputManager: InputField selected");
        }

        // モバイル端末では自動的にキーボードが表示される
        // 追加の処理が必要な場合はここに記述
    }

    /// <summary>
    /// InputFieldの選択が解除された時
    /// </summary>
    private void OnInputFieldDeselected(string text)
    {
        if (showDebugLog)
        {
            Debug.Log("CommentInputManager: InputField deselected");
        }
    }

    /// <summary>
    /// 入力が確定された時（Enterキーまたはキーボードの完了ボタン）
    /// </summary>
    private void OnInputFieldEndEdit(string text)
    {
        if (showDebugLog)
        {
            Debug.Log($"CommentInputManager: Input end edit: '{text}'");
        }

        // 入力されたテキストを処理
        if (!string.IsNullOrWhiteSpace(text))
        {
            ProcessComment(text);
        }
    }

    /// <summary>
    /// テキストが変更された時
    /// </summary>
    private void OnInputFieldValueChanged(string text)
    {
        // リアルタイムで入力内容を監視する場合はここに記述
    }

    /// <summary>
    /// コメントを処理する
    /// </summary>
    private void ProcessComment(string comment)
    {
        Debug.Log($"<color=cyan>コメント送信: {comment}</color>");

        // TODO: ここにコメント送信のロジックを実装
        // 例: サーバーに送信、ローカルに保存、など

        // 入力フィールドをクリア
        ClearInput();
    }

    /// <summary>
    /// 入力フィールドをクリア
    /// </summary>
    public void ClearInput()
    {
        if (inputField != null)
        {
            inputField.text = "";
        }
    }

    /// <summary>
    /// プログラムから入力フィールドをフォーカス
    /// </summary>
    public void FocusInput()
    {
        if (inputField != null)
        {
            inputField.ActivateInputField();
        }
    }
}
