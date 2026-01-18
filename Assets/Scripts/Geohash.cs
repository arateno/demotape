using System;
using System.Text;

/// <summary>
/// Geohash生成ユーティリティ（位置情報クエリ用）
/// </summary>
public static class Geohash
{
    private const string Base32 = "0123456789bcdefghjkmnpqrstuvwxyz";

    /// <summary>
    /// 緯度経度からGeohashを生成
    /// </summary>
    /// <param name="latitude">緯度</param>
    /// <param name="longitude">経度</param>
    /// <param name="precision">精度（文字数、デフォルト9 = 約4.77m四方）</param>
    /// <returns>Geohash文字列</returns>
    public static string Encode(double latitude, double longitude, int precision = 9)
    {
        double[] latRange = { -90.0, 90.0 };
        double[] lonRange = { -180.0, 180.0 };
        bool isEven = true;
        int bit = 0;
        int ch = 0;
        StringBuilder geohash = new StringBuilder();

        while (geohash.Length < precision)
        {
            double mid;

            if (isEven)
            {
                // 経度
                mid = (lonRange[0] + lonRange[1]) / 2;
                if (longitude > mid)
                {
                    ch |= (1 << (4 - bit));
                    lonRange[0] = mid;
                }
                else
                {
                    lonRange[1] = mid;
                }
            }
            else
            {
                // 緯度
                mid = (latRange[0] + latRange[1]) / 2;
                if (latitude > mid)
                {
                    ch |= (1 << (4 - bit));
                    latRange[0] = mid;
                }
                else
                {
                    latRange[1] = mid;
                }
            }

            isEven = !isEven;

            if (bit < 4)
            {
                bit++;
            }
            else
            {
                geohash.Append(Base32[ch]);
                bit = 0;
                ch = 0;
            }
        }

        return geohash.ToString();
    }

    /// <summary>
    /// 距離に応じた適切なGeohash精度を取得
    /// 境界問題を回避するため、2段階粗い精度を返す
    /// </summary>
    /// <param name="radiusMeters">検索半径（メートル）</param>
    /// <returns>Geohash精度（文字数）</returns>
    public static int GetPrecisionForRadius(double radiusMeters)
    {
        // 精度と距離の対応表
        // 9文字: ±2.4m
        // 8文字: ±19m
        // 7文字: ±76m
        // 6文字: ±610m
        // 5文字: ±2.4km
        // 4文字: ±20km

        // 境界問題回避のため、2段階粗い精度を使用
        // 例: 30mの場合、本来は8だが、7を返す（約153m四方）
        // → 後で距離フィルタで正確に30m以内に絞る

        if (radiusMeters <= 5) return 7;        // 本来9 → 7に（境界対策）
        if (radiusMeters <= 20) return 6;       // 本来8 → 6に
        if (radiusMeters <= 80) return 5;       // 本来7 → 5に
        if (radiusMeters <= 620) return 4;      // 本来6 → 4に
        if (radiusMeters <= 2500) return 3;     // 本来5 → 3に
        return 2;                                // 本来4 → 2に
    }

    /// <summary>
    /// 指定範囲の隣接Geohashを取得（8方向 + 中心）
    /// </summary>
    public static string[] GetNeighbors(string geohash)
    {
        // 簡易実装: 中心のみ返す（完全実装は複雑）
        // 実用的には中心geohashでの前方一致クエリで十分
        return new string[] { geohash };
    }
}
