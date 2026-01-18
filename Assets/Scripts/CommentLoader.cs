using UnityEngine;
using System.Collections.Generic;
using System;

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

    [Header("Hit Detection")]
    [Tooltip("3D HIT判定を使用する")]
    public bool use3DHitDetection = true;

    [Tooltip("ヒット判定の方位角許容範囲（度）- 旧式判定用")]
    public float headingTolerance = 30f;

    [Tooltip("ヒット判定の仰角許容範囲（度）- 旧式判定用")]
    public float pitchTolerance = 45f;

    [Tooltip("再ヒット間隔（秒）- 最後の表示から何秒後に再度流すか")]
    public float rehitInterval = 10f;

    [Header("Debug")]
    [Tooltip("デバッグログを表示")]
    public bool showDebugLog = true;

    // 読み込んだコメントのリスト
    private List<CommentData> loadedComments = new List<CommentData>();

    // 最後に更新した時刻
    private float lastUpdateTime = 0f;

    // ロード中フラグ
    private bool isLoading = false;

    // 3D HIT判定器
    private CommentHitDetector3D hitDetector3D;

    /// <summary>
    /// 読み込み済みコメントリスト（外部から参照可能）
    /// </summary>
    public List<CommentData> LoadedComments => loadedComments;

    void Start()
    {
        // 初回読み込みは3秒後から開始
        lastUpdateTime = Time.time - updateInterval + 3f;

        // 3D HIT判定器を初期化
        if (use3DHitDetection)
        {
            hitDetector3D = new CommentHitDetector3D();
            if (showDebugLog)
            {
                Debug.Log("<color=cyan>CommentLoader: 3D HIT判定を有効化</color>");
            }
        }
    }

    void Update()
    {
        // 定期的にコメントを更新
        if (!isLoading && Time.time - lastUpdateTime >= updateInterval)
        {
            LoadNearbyComments();
        }

        // 毎フレーム、ヒット判定を更新
        UpdateHitDetection();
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
            List<CommentData> newComments = await firebaseManager.GetNearbyCommentsAsync(
                info.緯度,
                info.経度,
                loadRadius,
                maxComments
            );

            // 既存のコメントとマージ（isHitとlastDisplayTimeを引き継ぐ）
            MergeComments(newComments);

            if (showDebugLog)
            {
                Debug.Log($"<color=green>✓ コメント読み込み完了: {loadedComments.Count}件</color>");

                // デバッグ: 各コメントの内容を表示（最初の3件だけ）
                for (int i = 0; i < Mathf.Min(3, loadedComments.Count); i++)
                {
                    CommentData comment = loadedComments[i];
                    Debug.Log($"  [{i}] \"{comment.comment}\" timestamp=\"{comment.timestamp}\"");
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

    /// <summary>
    /// 新しいコメントリストと既存のコメントリストをマージ
    /// 同じコメントがあれば、isHitとlastDisplayTimeを引き継ぐ
    /// </summary>
    private void MergeComments(List<CommentData> newComments)
    {
        // 新しいコメントリストを作成
        List<CommentData> mergedComments = new List<CommentData>();
        int matchCount = 0;

        foreach (CommentData newComment in newComments)
        {
            // デバッグ: commentIdの確認
            if (string.IsNullOrEmpty(newComment.commentId))
            {
                Debug.LogWarning($"<color=orange>commentIdが空: \"{newComment.comment}\"</color>");
            }

            // 既存のコメントから同じものを探す
            // 判定基準: commentIdのみ
            CommentData existingComment = loadedComments.Find(c =>
                !string.IsNullOrEmpty(newComment.commentId) &&
                c.commentId == newComment.commentId
            );

            if (existingComment != null)
            {
                // 既存のコメントが見つかった場合、isHitとlastDisplayTimeを引き継ぐ
                newComment.isHit = existingComment.isHit;
                newComment.lastDisplayTime = existingComment.lastDisplayTime;
                matchCount++;

                if (showDebugLog)
                {
                    string timeInfo = existingComment.lastDisplayTime.HasValue
                        ? existingComment.lastDisplayTime.Value.ToString("HH:mm:ss.ff")
                        : "なし";
                    Debug.Log($"<color=cyan>✓ マージ成功: \"{newComment.comment}\" (時刻={timeInfo})</color>");
                }
            }
            else if (showDebugLog)
            {
                string idInfo = !string.IsNullOrEmpty(newComment.commentId)
                    ? newComment.commentId.Substring(0, 8) + "..."
                    : "なし";
                Debug.Log($"<color=red>✗ マージ失敗: \"{newComment.comment}\" commentId={idInfo}</color>");
            }

            mergedComments.Add(newComment);
        }

        Debug.Log($"<color=cyan>マージ完了: {matchCount}/{newComments.Count}件が既存コメントと一致</color>");

        // 既存コメントの最初の1件を表示
        if (showDebugLog && loadedComments.Count > 0)
        {
            string existingId = !string.IsNullOrEmpty(loadedComments[0].commentId)
                ? loadedComments[0].commentId.Substring(0, 8) + "..."
                : "なし";
            Debug.Log($"<color=magenta>既存[0]: \"{loadedComments[0].comment}\" commentId={existingId}</color>");
        }

        // マージしたリストで更新
        loadedComments = mergedComments;
    }

    /// <summary>
    /// 全コメントのヒット判定を更新
    /// </summary>
    private void UpdateHitDetection()
    {
        if (spatialDataProvider == null || loadedComments == null || loadedComments.Count == 0)
        {
            return;
        }

        SpatialInfo currentInfo = spatialDataProvider.CurrentSpatialInfo;

        // 位置情報が無効な場合はスキップ
        if (currentInfo.緯度 == 0.0 && currentInfo.経度 == 0.0)
        {
            return;
        }

        // 現在時刻を1回だけ取得（計算量削減）
        DateTime now = DateTime.Now;

        // 3D HIT判定を使用する場合
        if (use3DHitDetection && hitDetector3D != null)
        {
            UpdateHitDetection3D(currentInfo, now);
        }
        else
        {
            // 旧式の方位角・仰角ベースの判定
            UpdateHitDetectionLegacy(currentInfo, now);
        }
    }

    /// <summary>
    /// 3D HIT判定（新方式）
    /// </summary>
    private void UpdateHitDetection3D(SpatialInfo currentInfo, DateTime now)
    {
        // カメラの向きを取得
        Camera mainCamera = Camera.main;
        if (mainCamera == null)
        {
            return;
        }

        Vector3 cameraForward = mainCamera.transform.forward;

        // ユーザーの距離データを取得
        float userDistance = -1f;
        if (currentInfo.ハードウェア距離 >= 0 && currentInfo.ハードウェア距離 <= 5f)
        {
            userDistance = currentInfo.ハードウェア距離;
        }
        else if (currentInfo.ソフトウェア距離 >= 0)
        {
            userDistance = currentInfo.ソフトウェア距離;
        }

        // 3D HIT判定を実行（全コメント一括処理）
        hitDetector3D.UpdateHitDetection(
            loadedComments,
            currentInfo.緯度,
            currentInfo.経度,
            currentInfo.高度,
            cameraForward,
            userDistance
        );

        // 時刻更新処理
        foreach (CommentData comment in loadedComments)
        {
            if (comment.isHit && CanUpdateDisplayTime(comment, now))
            {
                bool isFirstHit = !comment.lastDisplayTime.HasValue;
                comment.lastDisplayTime = now;

                if (showDebugLog)
                {
                    if (isFirstHit)
                    {
                        Debug.Log($"<color=lime>[3D] 初回ヒット: \"{comment.comment}\"</color>");
                    }
                    else
                    {
                        double elapsedSeconds = (now - comment.lastDisplayTime.Value).TotalSeconds;
                        Debug.Log($"<color=yellow>[3D] 再ヒット: \"{comment.comment}\" ({elapsedSeconds:F1}秒経過)</color>");
                    }
                }
            }
        }
    }

    /// <summary>
    /// 旧式HIT判定（方位角・仰角ベース）
    /// </summary>
    private void UpdateHitDetectionLegacy(SpatialInfo currentInfo, DateTime now)
    {
        float currentHeading = currentInfo.方位角;
        float currentPitch = currentInfo.仰角;

        // 現在の投射距離を取得（優先されている方）
        float currentDistance = -1f;
        if (currentInfo.ハードウェア距離 >= 0 && currentInfo.ハードウェア距離 <= 5f)
        {
            currentDistance = currentInfo.ハードウェア距離;
        }
        else if (currentInfo.ソフトウェア距離 >= 0)
        {
            currentDistance = currentInfo.ソフトウェア距離;
        }

        foreach (CommentData comment in loadedComments)
        {
            // 方位角の差分を計算（-180〜180度に正規化）
            float headingDiff = Mathf.DeltaAngle(currentHeading, comment.heading);

            // 仰角の差分を計算
            float pitchDiff = Mathf.Abs(currentPitch - comment.pitch);

            // 投射距離の判定
            bool distanceOK = false;
            if (currentDistance >= 0)
            {
                // 現在の距離の1.6倍以下ならOK
                distanceOK = comment.projectionDistance <= currentDistance * 1.6f;
            }

            // ヒット判定（方位角 AND 仰角 AND 投射距離）
            bool wasHit = comment.isHit;
            comment.isHit = (Mathf.Abs(headingDiff) <= headingTolerance) &&
                            (pitchDiff <= pitchTolerance) &&
                            distanceOK;

            // HITしている場合のみ時刻更新チェック
            if (comment.isHit && CanUpdateDisplayTime(comment, now))
            {
                // インターバル経過チェックをパスした → lastDisplayTimeを更新
                bool isFirstHit = !comment.lastDisplayTime.HasValue;
                comment.lastDisplayTime = now;

                if (showDebugLog)
                {
                    if (isFirstHit)
                    {
                        Debug.Log($"<color=lime>初回ヒット: \"{comment.comment}\" (方位差={headingDiff:F1}°, 仰角差={pitchDiff:F1}°, 距離={comment.projectionDistance:F2}m/{currentDistance * 1.6f:F2}m)</color>");
                    }
                    else
                    {
                        double elapsedSeconds = (now - comment.lastDisplayTime.Value).TotalSeconds;
                        Debug.Log($"<color=yellow>再ヒット: \"{comment.comment}\" ({elapsedSeconds:F1}秒経過)</color>");
                    }
                }
            }
        }
    }

    /// <summary>
    /// 最終表示時刻を更新可能かチェック
    /// </summary>
    private bool CanUpdateDisplayTime(CommentData comment, DateTime now)
    {
        // 初回HITの場合（lastDisplayTimeがnull）→ 更新OK
        if (!comment.lastDisplayTime.HasValue)
        {
            return true;
        }

        // 既にHIT済みの場合 → rehitInterval経過していれば更新OK
        double elapsedSeconds = (now - comment.lastDisplayTime.Value).TotalSeconds;
        return elapsedSeconds >= rehitInterval;
    }

    /// <summary>
    /// 方位角の差分を計算（-180〜180度の範囲）
    /// </summary>
    private float CalculateHeadingDifference(float heading1, float heading2)
    {
        float diff = heading2 - heading1;

        // -180〜180度に正規化
        while (diff > 180f) diff -= 360f;
        while (diff < -180f) diff += 360f;

        return diff;
    }
}
