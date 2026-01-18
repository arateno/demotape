using System;

/// <summary>
/// 地理座標計算ユーティリティ
/// </summary>
public static class GeoUtils
{
    private const double EarthRadiusMeters = 6371000.0; // 地球半径（メートル）

    /// <summary>
    /// Haversine公式による2点間の距離を計算（メートル）
    /// </summary>
    /// <param name="lat1">地点1の緯度</param>
    /// <param name="lon1">地点1の経度</param>
    /// <param name="lat2">地点2の緯度</param>
    /// <param name="lon2">地点2の経度</param>
    /// <returns>2点間の距離（メートル）</returns>
    public static double CalculateDistance(double lat1, double lon1, double lat2, double lon2)
    {
        // 緯度経度をラジアンに変換
        double lat1Rad = DegreesToRadians(lat1);
        double lon1Rad = DegreesToRadians(lon1);
        double lat2Rad = DegreesToRadians(lat2);
        double lon2Rad = DegreesToRadians(lon2);

        // 差分
        double dLat = lat2Rad - lat1Rad;
        double dLon = lon2Rad - lon1Rad;

        // Haversine公式
        double a = Math.Sin(dLat / 2) * Math.Sin(dLat / 2) +
                   Math.Cos(lat1Rad) * Math.Cos(lat2Rad) *
                   Math.Sin(dLon / 2) * Math.Sin(dLon / 2);

        double c = 2 * Math.Atan2(Math.Sqrt(a), Math.Sqrt(1 - a));

        double distance = EarthRadiusMeters * c;

        return distance;
    }

    /// <summary>
    /// 度をラジアンに変換
    /// </summary>
    private static double DegreesToRadians(double degrees)
    {
        return degrees * Math.PI / 180.0;
    }
}
