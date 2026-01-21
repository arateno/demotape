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

    [Header("Data Source")]
    [Tooltip("空間データプロバイダー")]
    public SpatialDataProvider spatialDataProvider;

    [Tooltip("AR-Cesium連携コーディネーター（オプション）")]
    public ARCesiumCoordinator arCesiumCoordinator;

    [Tooltip("Firebase Manager")]
    public FirebaseManager firebaseManager;

    [Tooltip("Comment Loader（投稿後の自動リロード用）")]
    public CommentLoader commentLoader;

    [Header("Settings")]
    [Tooltip("デバッグログを表示")]
    public bool showDebugLog = true;

    // キーボード状態
    private bool isKeyboardOpen = false;

    // コメント投稿時の位置情報スナップショット
    private CommentSnapshot currentSnapshot;

    /// <summary>
    /// キーボードが開いているかどうか（外部から参照可能）
    /// </summary>
    public bool IsKeyboardOpen => isKeyboardOpen;

    /// <summary>
    /// 現在のスナップショット（外部から参照可能）
    /// </summary>
    public CommentSnapshot CurrentSnapshot => currentSnapshot;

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
        isKeyboardOpen = true;

        // 現在の位置情報をスナップショットとして保存
        CaptureSnapshot();

        if (showDebugLog)
        {
            Debug.Log("CommentInputManager: InputField selected, keyboard opened");
            Debug.Log(currentSnapshot.ToString());
        }
    }

    /// <summary>
    /// InputFieldの選択が解除された時
    /// </summary>
    private void OnInputFieldDeselected(string text)
    {
        isKeyboardOpen = false;

        if (showDebugLog)
        {
            Debug.Log("CommentInputManager: InputField deselected, keyboard closed");
        }
    }

    /// <summary>
    /// 入力が確定された時（Enterキーまたはキーボードの完了ボタン）
    /// </summary>
    private void OnInputFieldEndEdit(string text)
    {
        Debug.Log($"<color=magenta>CommentInputManager: OnInputFieldEndEdit called with text: '{text}'</color>");

        // 入力されたテキストを処理
        if (!string.IsNullOrWhiteSpace(text))
        {
            Debug.Log("<color=magenta>Text is not empty, processing comment...</color>");
            ProcessComment(text);
        }
        else
        {
            Debug.LogWarning("<color=orange>Text is empty or whitespace, skipping ProcessComment</color>");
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
    private async void ProcessComment(string comment)
    {
        // スナップショットが無効な場合は処理をスキップ
        if (!currentSnapshot.IsValid)
        {
            Debug.LogWarning("CommentInputManager: スナップショットが無効です。位置情報が取得できていません。");
            ClearInput();
            return;
        }

        // DB送信用のデータオブジェクトを作成
        CommentData commentData = new CommentData(comment, currentSnapshot);

        // JSON形式でログ出力（DB送信時の形式）
        Debug.Log($"<color=cyan>=== [保存時] コメント投稿データ ===</color>");
        Debug.Log($"<color=cyan>コメント内容: \"{comment}\"</color>");
        Debug.Log($"<color=cyan>【保存される座標】</color>");
        Debug.Log($"  緯度: {commentData.latitude:F8}");
        Debug.Log($"  経度: {commentData.longitude:F8}");
        Debug.Log($"  高度: {commentData.altitude:F2}m");
        Debug.Log($"  方位角: {commentData.heading:F2}°");
        Debug.Log($"  仰角: {commentData.pitch:F2}°");
        Debug.Log($"  投射距離: {commentData.projectionDistance:F2}m");
        Debug.Log($"<color=yellow>JSON:</color>\n{commentData.ToJson()}");

        // Firestoreに保存
        if (firebaseManager != null && firebaseManager.IsInitialized)
        {
            Debug.Log("<color=yellow>Firestoreに保存中...</color>");
            bool success = await firebaseManager.SaveCommentAsync(commentData);

            if (success)
            {
                Debug.Log("<color=green>✓ Firestoreに保存完了！</color>");

                // 投稿成功後、すぐにコメントを再読み込み
                if (commentLoader != null)
                {
                    Debug.Log("<color=cyan>投稿後のコメント再読み込みを実行...</color>");
                    commentLoader.ForceReload();
                }
            }
            else
            {
                Debug.LogError("<color=red>✗ Firestore保存失敗</color>");
            }
        }
        else
        {
            Debug.LogWarning("FirebaseManager が設定されていないか、未初期化です。");
        }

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

    /// <summary>
    /// 現在の位置情報をスナップショットとして保存
    /// </summary>
    private void CaptureSnapshot()
    {
        if (spatialDataProvider == null)
        {
            Debug.LogWarning("CommentInputManager: spatialDataProvider is null");
            currentSnapshot = CommentSnapshot.CreateInvalid();
            return;
        }

        SpatialInfo info = spatialDataProvider.CurrentSpatialInfo;

        // Geospatial APIが有効でない場合も警告だけ出して、データがあれば保存
        if (info.EarthState != Google.XR.ARCoreExtensions.EarthState.Enabled)
        {
            Debug.LogWarning($"CommentInputManager: Geospatial API状態: {info.EarthState}（データは保存します）");
        }

        // 緯度経度が0,0の場合は無効とみなす
        if (info.緯度 == 0.0 && info.経度 == 0.0)
        {
            Debug.LogWarning("CommentInputManager: 位置情報が取得できていません（緯度経度が0,0）");
            currentSnapshot = CommentSnapshot.CreateInvalid();
            return;
        }

        // 投射距離の計算: H距離が有効で閾値以下ならH、そうでなければS
        // 最大値は60mに制限
        float projectionDistance = -1f;
        float threshold = spatialDataProvider != null ? spatialDataProvider.hardwareDistanceThreshold : 4f;

        if (info.ハードウェア距離 >= 0 && info.ハードウェア距離 <= threshold)
        {
            projectionDistance = Mathf.Min(info.ハードウェア距離, 60f);
        }
        else if (info.ソフトウェア距離 >= 0)
        {
            projectionDistance = Mathf.Min(info.ソフトウェア距離, 60f);
        }

        // スナップショットを作成
        currentSnapshot = new CommentSnapshot(
            info.緯度,
            info.経度,
            info.高度,
            info.方位角,
            info.仰角,
            projectionDistance
        );

        Debug.Log($"<color=green>スナップショット保存成功: ({info.緯度:F6}, {info.経度:F6})</color>");
    }
}
