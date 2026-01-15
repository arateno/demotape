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

    /// <summary>
    /// コンストラクタ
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
