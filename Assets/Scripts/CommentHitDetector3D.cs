using UnityEngine;
using System.Collections.Generic;

/// <summary>
/// 3D空間でのコメントHIT判定（FOVベース）
/// </summary>
public class CommentHitDetector3D
{
    // 定数
    private const float ViewDistance = 100.0f; // 最大視認距離（メートル）
    private const float ViewDistanceSq = ViewDistance * ViewDistance;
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
    /// <param name="cameraForward">カメラの向き（Unityワールド座標）</param>
    /// <param name="userDistance">ユーザーの距離（H距離またはS距離）</param>
    public void UpdateHitDetection(
        List<CommentData> comments,
        double userLat,
        double userLon,
        double userAlt,
        Vector3 cameraForward,
        float userDistance)
    {
        // カメラの向きを正規化
        Vector3 lookDir = cameraForward.normalized;

        foreach (CommentData comment in comments)
        {
            // コメントの表示位置を計算（投射距離を考慮）
            Vector3 commentDisplayPos = CalculateCommentDisplayPosition(
                comment.latitude,
                comment.longitude,
                comment.altitude,
                comment.heading,
                comment.pitch,
                comment.projectionDistance,
                userLat,
                userLon,
                userAlt
            );

            // ユーザーからコメント表示位置へのベクトル
            Vector3 toTarget = commentDisplayPos;

            // 1. 距離判定（二乗のまま比較）
            float distSq = toTarget.sqrMagnitude;
            if (distSq > ViewDistanceSq)
            {
                comment.isHit = false;
                continue;
            }

            // 2. FOV判定（ドット積）
            Vector3 toTargetNorm = toTarget.normalized;
            float dot = Vector3.Dot(toTargetNorm, lookDir);

            if (dot >= _cosHalfFov)
            {
                // 3. 距離の整合性チェック（オプション）
                // ユーザーの距離が有効な場合、コメントの距離と比較
                bool distanceMatch = true;
                if (userDistance > 0f)
                {
                    float targetDist = toTarget.magnitude;
                    // 許容範囲: ±50%
                    distanceMatch = targetDist >= userDistance * 0.5f && targetDist <= userDistance * 1.5f;
                }

                comment.isHit = distanceMatch;
            }
            else
            {
                comment.isHit = false;
            }
        }
    }

    /// <summary>
    /// コメントの表示位置を計算（ENU座標系、ユーザー位置が原点）
    /// </summary>
    private Vector3 CalculateCommentDisplayPosition(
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

        // 3. 投射距離分だけ進んだ位置 = コメント表示位置
        Vector3 commentDisplayPos = commentBasePos + projectionDir * projectionDistance;

        return commentDisplayPos;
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
