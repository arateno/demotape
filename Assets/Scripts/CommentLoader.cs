using UnityEngine;
using System.Collections.Generic;

/// <summary>
/// Firestoreから周囲のコメントを読み込む
/// </summary>
public class CommentLoader : MonoBehaviour
{
    [Header("Components")]
    [Tooltip("Firebase Manager")]
    public FirebaseManager firebaseManager;

    [Tooltip("空間データプロバイダー")]
    public SpatialDataProvider spatialDataProvider;

    [Header("Settings")]
    [Tooltip("コメント読み込み半径（メートル）")]
    public float loadRadius = 20f;

    [Tooltip("最大読み込み件数")]
    public int maxComments = 100;

    [Tooltip("コメント更新間隔（秒）")]
    public float updateInterval = 5f;

    [Tooltip("デバッグログを表示")]
    public bool showDebugLog = true;

    // 読み込んだコメントのリスト
    private List<CommentData> loadedComments = new List<CommentData>();

    // 最後に更新した時刻
    private float lastUpdateTime = 0f;

    // ロード中フラグ
    private bool isLoading = false;

    /// <summary>
    /// 読み込み済みコメントリスト（外部から参照可能）
    /// </summary>
    public List<CommentData> LoadedComments => loadedComments;

    void Start()
    {
        // 初回読み込みは3秒後から開始
        lastUpdateTime = Time.time - updateInterval + 3f;
    }

    void Update()
    {
        // 定期的にコメントを更新
        if (!isLoading && Time.time - lastUpdateTime >= updateInterval)
        {
            LoadNearbyComments();
        }
    }

    /// <summary>
    /// 周囲のコメントを読み込み
    /// </summary>
    public async void LoadNearbyComments()
    {
        if (firebaseManager == null)
        {
            Debug.LogWarning("CommentLoader: FirebaseManager が設定されていません");
            return;
        }

        if (!firebaseManager.IsInitialized)
        {
            if (showDebugLog)
            {
                Debug.LogWarning("CommentLoader: Firebase未初期化");
            }
            return;
        }

        if (spatialDataProvider == null)
        {
            Debug.LogWarning("CommentLoader: SpatialDataProvider が設定されていません");
            return;
        }

        SpatialInfo info = spatialDataProvider.CurrentSpatialInfo;

        // 位置情報が無効な場合はスキップ
        if (info.緯度 == 0.0 && info.経度 == 0.0)
        {
            if (showDebugLog)
            {
                Debug.LogWarning("CommentLoader: 位置情報が取得できていません");
            }
            return;
        }

        isLoading = true;
        lastUpdateTime = Time.time;

        if (showDebugLog)
        {
            Debug.Log($"<color=yellow>コメント読み込み開始: ({info.緯度:F6}, {info.経度:F6}), 半径{loadRadius}m</color>");
        }

        try
        {
            // Firestoreから周囲のコメントを取得
            List<CommentData> comments = await firebaseManager.GetNearbyCommentsAsync(
                info.緯度,
                info.経度,
                loadRadius,
                maxComments
            );

            loadedComments = comments;

            if (showDebugLog)
            {
                Debug.Log($"<color=green>✓ コメント読み込み完了: {loadedComments.Count}件</color>");

                // デバッグ: 各コメントの内容を表示
                foreach (CommentData comment in loadedComments)
                {
                    Debug.Log($"  - \"{comment.comment}\" at ({comment.latitude:F6}, {comment.longitude:F6})");
                }
            }
        }
        catch (System.Exception e)
        {
            Debug.LogError($"CommentLoader: コメント読み込みエラー: {e.Message}");
        }
        finally
        {
            isLoading = false;
        }
    }

    /// <summary>
    /// 手動でコメント読み込みをトリガー
    /// </summary>
    public void ForceReload()
    {
        lastUpdateTime = 0f;
        LoadNearbyComments();
    }
}
