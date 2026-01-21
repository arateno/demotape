using UnityEngine;
using System;

/// <summary>
/// DB送信用のコメントデータ
/// </summary>
[Serializable]
public class CommentData
{
    public string comment;
    public double latitude;
    public double longitude;
    public double altitude;
    public float heading;
    public float pitch;
    public float projectionDistance;
    public string geohash;  // 位置情報クエリ用
    public string timestamp;
    public string userId;   // ユーザーID（将来用）
    public string commentId; // コメント固有ID（ランダムhash）

    // ローカル属性（DBには保存されない）
    [NonSerialized]
    public bool isHit = false;  // ヒット判定（方位角差60度以内 AND 仰角差120度以内）

    [NonSerialized]
    public DateTime? lastDisplayTime = null;  // 最終表示時刻

    [NonSerialized]
    public float distanceToProjectionPoint = -1f;  // ユーザーからコメント投射点までの距離（メートル）

    /// <summary>
    /// デフォルトコンストラクタ（DBからの読み込み用）
    /// </summary>
    public CommentData()
    {
    }

    /// <summary>
    /// コンストラクタ（新規投稿用）
    /// </summary>
    public CommentData(string commentText, CommentSnapshot snapshot, string userIdValue = "anonymous")
    {
        comment = commentText;
        latitude = snapshot.緯度;
        longitude = snapshot.経度;
        altitude = snapshot.高度;
        heading = snapshot.方位角;
        pitch = snapshot.仰角;
        projectionDistance = snapshot.投射距離;
        geohash = Geohash.Encode(snapshot.緯度, snapshot.経度, 9); // 精度9（約4.77m四方）
        timestamp = DateTime.UtcNow.ToString("o"); // ISO 8601形式
        userId = userIdValue;
        commentId = GenerateRandomHash(); // ランダムhash生成
    }

    /// <summary>
    /// ランダムなハッシュ値を生成（CommentId用）
    /// </summary>
    private string GenerateRandomHash()
    {
        // GUIDを使用してランダムなハッシュを生成
        return System.Guid.NewGuid().ToString("N"); // 32文字の16進数文字列（ハイフンなし）
    }

    /// <summary>
    /// JSON文字列に変換
    /// </summary>
    public string ToJson()
    {
        return JsonUtility.ToJson(this, true);
    }

    /// <summary>
    /// デバッグ用の整形された文字列
    /// </summary>
    public string ToFormattedString()
    {
        return $"CommentData:\n" +
               $"  comment: \"{comment}\"\n" +
               $"  latitude: {latitude:F6}\n" +
               $"  longitude: {longitude:F6}\n" +
               $"  altitude: {altitude:F1}m\n" +
               $"  heading: {heading:F1}°\n" +
               $"  pitch: {pitch:F1}°\n" +
               $"  projectionDistance: {projectionDistance:F1}m\n" +
               $"  geohash: {geohash}\n" +
               $"  timestamp: {timestamp}\n" +
               $"  userId: {userId}";
    }
}
