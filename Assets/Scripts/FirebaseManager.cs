using UnityEngine;
using Firebase;
using Firebase.Firestore;
using Firebase.Extensions;
using System.Collections.Generic;
using System.Threading.Tasks;

/// <summary>
/// Firebase Firestoreの管理
/// </summary>
public class FirebaseManager : MonoBehaviour
{
    [Header("Settings")]
    [Tooltip("デバッグログを表示")]
    public bool showDebugLog = true;

    private FirebaseApp firebaseApp;
    private FirebaseFirestore db;
    private bool isInitialized = false;

    /// <summary>
    /// Firebaseが初期化済みか
    /// </summary>
    public bool IsInitialized => isInitialized;

    /// <summary>
    /// Firestoreインスタンス（外部からアクセス可能）
    /// </summary>
    public FirebaseFirestore Database => db;

    void Start()
    {
        InitializeFirebase();
    }

    /// <summary>
    /// Firebaseの初期化
    /// </summary>
    private void InitializeFirebase()
    {
        FirebaseApp.CheckAndFixDependenciesAsync().ContinueWithOnMainThread(task =>
        {
            DependencyStatus dependencyStatus = task.Result;

            if (dependencyStatus == DependencyStatus.Available)
            {
                firebaseApp = FirebaseApp.DefaultInstance;
                db = FirebaseFirestore.DefaultInstance;
                isInitialized = true;

                if (showDebugLog)
                {
                    Debug.Log("<color=green>Firebase初期化成功！</color>");
                }
            }
            else
            {
                Debug.LogError($"Firebase依存関係の解決に失敗: {dependencyStatus}");
                isInitialized = false;
            }
        });
    }

    /// <summary>
    /// コメントをFirestoreに保存
    /// </summary>
    public async Task<bool> SaveCommentAsync(CommentData commentData)
    {
        if (!isInitialized)
        {
            Debug.LogError("FirebaseManager: Firebase未初期化");
            return false;
        }

        try
        {
            // Firestoreのドキュメントに変換
            Dictionary<string, object> data = new Dictionary<string, object>
            {
                { "comment", commentData.comment },
                { "latitude", commentData.latitude },
                { "longitude", commentData.longitude },
                { "altitude", commentData.altitude },
                { "heading", commentData.heading },
                { "pitch", commentData.pitch },
                { "projectionDistance", commentData.projectionDistance },
                { "geohash", commentData.geohash },
                { "timestamp", FieldValue.ServerTimestamp }, // サーバー側のタイムスタンプ
                { "userId", commentData.userId },
                { "commentId", commentData.commentId }
            };

            // "comments" コレクションに追加
            DocumentReference docRef = await db.Collection("comments").AddAsync(data);

            if (showDebugLog)
            {
                Debug.Log($"<color=green>コメント保存成功！ DocumentID: {docRef.Id}</color>");
            }

            return true;
        }
        catch (System.Exception e)
        {
            Debug.LogError($"FirebaseManager: コメント保存エラー: {e.Message}");
            return false;
        }
    }

    /// <summary>
    /// 指定位置の近くのコメントを取得（Geohashベース）
    /// </summary>
    /// <param name="latitude">中心の緯度</param>
    /// <param name="longitude">中心の経度</param>
    /// <param name="radiusMeters">検索半径（メートル）</param>
    /// <param name="limit">最大取得件数</param>
    public async Task<List<CommentData>> GetNearbyCommentsAsync(
        double latitude,
        double longitude,
        double radiusMeters = 100,
        int limit = 50)
    {
        if (!isInitialized)
        {
            Debug.LogError("FirebaseManager: Firebase未初期化");
            return new List<CommentData>();
        }

        try
        {
            // Geohash精度を距離から計算
            int precision = Geohash.GetPrecisionForRadius(radiusMeters);
            string centerGeohash = Geohash.Encode(latitude, longitude, precision);

            if (showDebugLog)
            {
                Debug.Log($"位置情報クエリ: 中心({latitude:F6}, {longitude:F6}), 半径{radiusMeters}m, Geohash精度{precision}");
                Debug.Log($"中心Geohash: {centerGeohash}");
            }

            // Geohashの範囲クエリ
            // 前方一致でクエリ（centerGeohashで始まるドキュメントを取得）
            Query query = db.Collection("comments")
                .WhereGreaterThanOrEqualTo("geohash", centerGeohash)
                .WhereLessThan("geohash", GetGeohashUpperBound(centerGeohash))
                .OrderBy("geohash")
                .Limit(limit);

            QuerySnapshot snapshot = await query.GetSnapshotAsync();

            List<CommentData> comments = new List<CommentData>();
            int totalFetched = 0;
            int filteredCount = 0;

            foreach (DocumentSnapshot document in snapshot.Documents)
            {
                if (document.Exists)
                {
                    Dictionary<string, object> data = document.ToDictionary();

                    // CommentDataオブジェクトを直接作成（コンストラクタを使わない）
                    CommentData comment = new CommentData();
                    comment.comment = data.ContainsKey("comment") ? data["comment"].ToString() : "";
                    comment.latitude = data.ContainsKey("latitude") ? System.Convert.ToDouble(data["latitude"]) : 0;
                    comment.longitude = data.ContainsKey("longitude") ? System.Convert.ToDouble(data["longitude"]) : 0;
                    comment.altitude = data.ContainsKey("altitude") ? System.Convert.ToDouble(data["altitude"]) : 0;
                    comment.heading = data.ContainsKey("heading") ? System.Convert.ToSingle(data["heading"]) : 0;
                    comment.pitch = data.ContainsKey("pitch") ? System.Convert.ToSingle(data["pitch"]) : 0;
                    comment.projectionDistance = data.ContainsKey("projectionDistance") ? System.Convert.ToSingle(data["projectionDistance"]) : 0;
                    comment.geohash = data.ContainsKey("geohash") ? data["geohash"].ToString() : "";
                    comment.timestamp = data.ContainsKey("timestamp") ? data["timestamp"].ToString() : "";
                    comment.userId = data.ContainsKey("userId") ? data["userId"].ToString() : "anonymous";
                    comment.commentId = data.ContainsKey("commentId") ? data["commentId"].ToString() : "";

                    totalFetched++;

                    // 距離フィルタ: 指定半径以内のコメントだけ残す
                    double distance = GeoUtils.CalculateDistance(
                        latitude, longitude,
                        comment.latitude, comment.longitude
                    );

                    if (distance <= radiusMeters)
                    {
                        comments.Add(comment);
                    }
                    else
                    {
                        filteredCount++;
                    }
                }
            }

            if (showDebugLog)
            {
                Debug.Log($"<color=cyan>近くのコメント取得: Firestore取得={totalFetched}件, 距離フィルタ後={comments.Count}件 (除外={filteredCount}件)</color>");
            }

            return comments;
        }
        catch (System.Exception e)
        {
            Debug.LogError($"FirebaseManager: コメント取得エラー: {e.Message}");
            return new List<CommentData>();
        }
    }

    /// <summary>
    /// Geohashの上限値を取得（範囲クエリ用）
    /// </summary>
    private string GetGeohashUpperBound(string geohash)
    {
        // 最後の文字をインクリメントして上限を作る
        if (string.IsNullOrEmpty(geohash))
        {
            return "~"; // 最大値
        }

        char[] chars = geohash.ToCharArray();
        chars[chars.Length - 1] = (char)(chars[chars.Length - 1] + 1);
        return new string(chars);
    }

    /// <summary>
    /// 全コメント数を取得（デバッグ用）
    /// </summary>
    public async Task<int> GetTotalCommentsCountAsync()
    {
        if (!isInitialized)
        {
            return 0;
        }

        try
        {
            QuerySnapshot snapshot = await db.Collection("comments").GetSnapshotAsync();
            return snapshot.Count;
        }
        catch (System.Exception e)
        {
            Debug.LogError($"FirebaseManager: コメント数取得エラー: {e.Message}");
            return 0;
        }
    }
}
