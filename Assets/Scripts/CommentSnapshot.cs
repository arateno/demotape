using UnityEngine;

/// <summary>
/// コメント投稿時の位置情報スナップショット
/// </summary>
public struct CommentSnapshot
{
    public double 緯度 { get; }
    public double 経度 { get; }
    public double 高度 { get; }
    public float 方位角 { get; }
    public float 仰角 { get; }
    public float 投射距離 { get; }  // H距離またはS距離から選別された値
    public bool IsValid { get; }

    /// <summary>
    /// コンストラクタ
    /// </summary>
    public CommentSnapshot(
        double latitude,
        double longitude,
        double altitude,
        float heading,
        float pitch,
        float projectionDistance,
        bool isValid = true)
    {
        緯度 = latitude;
        経度 = longitude;
        高度 = altitude;
        方位角 = heading;
        仰角 = pitch;
        投射距離 = projectionDistance;
        IsValid = isValid;
    }

    /// <summary>
    /// 無効なスナップショットを作成
    /// </summary>
    public static CommentSnapshot CreateInvalid()
    {
        return new CommentSnapshot(0, 0, 0, 0, 0, -1f, false);
    }

    /// <summary>
    /// デバッグ用文字列表現
    /// </summary>
    public override string ToString()
    {
        if (!IsValid)
        {
            return "CommentSnapshot: Invalid";
        }

        return $"CommentSnapshot: ({緯度:F6}, {経度:F6}, {高度:F1}m), 方位={方位角:F1}°, 仰角={仰角:F1}°, 投射距離={投射距離:F1}m";
    }
}
