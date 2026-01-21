using UnityEngine;
using System.Collections.Generic;

/// <summary>
/// 3D空間でのコメントHIT判定（FOVベース）
/// </summary>
public class CommentHitDetector3D
{
    // 定数
    private const float FovDegrees = 60.0f; // 視野角
    private readonly float _cosHalfFov; // cos(30°) ≈ 0.866

    private const float EarthRadius = 6371000f; // 地球半径（メートル）

    public CommentHitDetector3D()
    {
        // 視野角の半分のコサイン値を事前計算
        _cosHalfFov = Mathf.Cos((FovDegrees / 2.0f) * Mathf.Deg2Rad);
    }

    /// <summary>
    /// HIT判定を実行（3D版）
    /// </summary>
    /// <param name="comments">全コメントリスト</param>
    /// <param name="userLat">ユーザー緯度</param>
    /// <param name="userLon">ユーザー経度</param>
    /// <param name="userAlt">ユーザー高度（楕円体高）</param>
    /// <param name="userHeading">ユーザーの方位角（度）</param>
    /// <param name="userPitch">ユーザーの仰角（度）</param>
    /// <param name="userDistance">ユーザーの距離（H距離またはS距離）</param>
    /// <param name="viewDistance">最大視認距離（メートル）</param>
    /// <param name="defaultProjectionDistance">コメント投射距離のデフォルト値（メートル）</param>
    /// <param name="defaultUserDistance">ユーザー距離のデフォルト値（メートル）</param>
    public void UpdateHitDetection(
        List<CommentData> comments,
        double userLat,
        double userLon,
        double userAlt,
        float userHeading,
        float userPitch,
        float userDistance,
        float viewDistance,
        float defaultProjectionDistance,
        float defaultUserDistance)
    {
        // ユーザーの視線方向をENU座標系で計算
        Vector3 lookDir = HeadingPitchToDirection(userHeading, userPitch);

        foreach (CommentData comment in comments)
        {
            // コメントの投射距離が無効な場合、デフォルト値を使用
            float effectiveProjectionDistance = comment.projectionDistance > 0f
                ? comment.projectionDistance
                : defaultProjectionDistance;

            // コメント投射点を計算（投射距離を考慮）
            Vector3 commentProjectionPoint = CalculateCommentProjectionPoint(
                comment.latitude,
                comment.longitude,
                comment.altitude,
                comment.heading,
                comment.pitch,
                effectiveProjectionDistance,
                userLat,
                userLon,
                userAlt
            );

            // ユーザーからコメント投射点へのベクトル
            Vector3 toTarget = commentProjectionPoint;

            // 投射点までの距離を保存（デバッグ表示用）
            float targetDist = toTarget.magnitude;
            comment.distanceToProjectionPoint = targetDist;

            // 1. 距離判定（二乗のまま比較）
            float distSq = toTarget.sqrMagnitude;
            float viewDistanceSq = viewDistance * viewDistance;
            if (distSq > viewDistanceSq)
            {
                comment.isHit = false;
                continue;
            }

            // 2. FOV判定（ドット積）
            Vector3 toTargetNorm = toTarget.normalized;
            float dot = Vector3.Dot(toTargetNorm, lookDir);

            if (dot >= _cosHalfFov)
            {
                // 3. 距離の整合性チェック
                // ユーザーの距離が無効な場合、デフォルト値を使用
                float effectiveUserDistance = userDistance > 0f ? userDistance : defaultUserDistance;

                // 許容範囲: 0～1.2倍（直近でも視界に入るため下限なし）
                bool distanceMatch = targetDist <= effectiveUserDistance * 1.2f;

                comment.isHit = distanceMatch;
            }
            else
            {
                comment.isHit = false;
            }
        }
    }

    /// <summary>
    /// コメント投射点を計算（ENU座標系、ユーザー位置が原点）
    /// </summary>
    private Vector3 CalculateCommentProjectionPoint(
        double commentLat,
        double commentLon,
        double commentAlt,
        float commentHeading,
        float commentPitch,
        float projectionDistance,
        double userLat,
        double userLon,
        double userAlt)
    {
        // 1. コメント投稿位置をENU座標に変換（ユーザー位置が原点）
        Vector3 commentBasePos = LatLonAltToENU(
            commentLat, commentLon, commentAlt,
            userLat, userLon, userAlt
        );

        // 2. コメントの方位角・仰角から投射方向ベクトルを計算
        Vector3 projectionDir = HeadingPitchToDirection(commentHeading, commentPitch);

        // 3. 投射距離分だけ進んだ位置 = コメント投射点
        Vector3 commentProjectionPoint = commentBasePos + projectionDir * projectionDistance;

        return commentProjectionPoint;
    }

    /// <summary>
    /// 緯度経度高度をENU座標系に変換（小範囲用近似式）
    /// </summary>
    private Vector3 LatLonAltToENU(
        double targetLat, double targetLon, double targetAlt,
        double originLat, double originLon, double originAlt)
    {
        // 緯度をラジアンに変換
        float latRad = (float)originLat * Mathf.Deg2Rad;

        // 経度・緯度の差分をメートルに変換
        float dx = (float)(targetLon - originLon) * Mathf.Deg2Rad * EarthRadius * Mathf.Cos(latRad); // East
        float dy = (float)(targetLat - originLat) * Mathf.Deg2Rad * EarthRadius; // North
        float dz = (float)(targetAlt - originAlt); // Up

        // Unity座標系に合わせる: ENU → Unity (x=East, z=North, y=Up)
        return new Vector3(dx, dz, dy);
    }

    /// <summary>
    /// 方位角・仰角から方向ベクトルを計算
    /// </summary>
    private Vector3 HeadingPitchToDirection(float heading, float pitch)
    {
        // 方位角: 0°=北、90°=東、180°=南、270°=西
        // 仰角: 正=上向き、負=下向き

        float headingRad = heading * Mathf.Deg2Rad;
        float pitchRad = pitch * Mathf.Deg2Rad;

        // 水平成分
        float horizontalDist = Mathf.Cos(pitchRad);
        float east = horizontalDist * Mathf.Sin(headingRad);
        float north = horizontalDist * Mathf.Cos(headingRad);

        // 垂直成分
        float up = Mathf.Sin(pitchRad);

        // Unity座標系に合わせる: (east, up, north) → (x, y, z)
        return new Vector3(east, up, north);
    }
}
