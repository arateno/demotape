import Foundation

/// Standard base-32 geohash (longitude bit first).
public enum Geohash {
    static let alphabet: [Character] = Array("0123456789bcdefghjkmnpqrstuvwxyz")

    static let decodeTable: [Character: Int] = {
        var table: [Character: Int] = [:]
        for (index, ch) in Array("0123456789bcdefghjkmnpqrstuvwxyz").enumerated() {
            table[ch] = index
        }
        return table
    }()

    /// Meters per degree of latitude on the mean sphere.
    static let metersPerDegree: Double = Double.pi / 180.0 * 6371008.8

    /// Returns "" for precision <= 0 or non-finite input. Latitude is clamped,
    /// longitude wrapped into [-180, 180).
    public static func encode(latitude: Double, longitude: Double, precision: Int) -> String {
        if precision <= 0 || !latitude.isFinite || !longitude.isFinite {
            return ""
        }
        let lat = Swift.min(90.0, Swift.max(-90.0, latitude))
        var lon = longitude
        if lon < -180.0 || lon >= 180.0 {
            lon = lon - 360.0 * ((lon + 180.0) / 360.0).rounded(.down)
            if lon < -180.0 || lon >= 180.0 {
                lon = -180.0
            }
        }
        var latLo = -90.0
        var latHi = 90.0
        var lonLo = -180.0
        var lonHi = 180.0
        var out = ""
        var count = 0
        var even = true   // even bit → longitude
        var bit = 0
        var idx = 0
        while count < precision {
            if even {
                let mid = (lonLo + lonHi) / 2.0
                if lon >= mid {
                    idx = idx * 2 + 1
                    lonLo = mid
                } else {
                    idx = idx * 2
                    lonHi = mid
                }
            } else {
                let mid = (latLo + latHi) / 2.0
                if lat >= mid {
                    idx = idx * 2 + 1
                    latLo = mid
                } else {
                    idx = idx * 2
                    latHi = mid
                }
            }
            even = !even
            bit += 1
            if bit == 5 {
                out.append(alphabet[idx])
                count += 1
                bit = 0
                idx = 0
            }
        }
        return out
    }

    /// Cell bounds; nil for an empty hash or one with characters outside the alphabet.
    public static func bounds(of hash: String) -> (minLat: Double, maxLat: Double, minLon: Double, maxLon: Double)? {
        if hash.isEmpty {
            return nil
        }
        var latLo = -90.0
        var latHi = 90.0
        var lonLo = -180.0
        var lonHi = 180.0
        var even = true
        let shifts: [Int] = [4, 3, 2, 1, 0]
        for ch in hash.lowercased() {
            guard let idx = decodeTable[ch] else {
                return nil
            }
            for shift in shifts {
                let b = (idx >> shift) & 1
                if even {
                    let mid = (lonLo + lonHi) / 2.0
                    if b == 1 {
                        lonLo = mid
                    } else {
                        lonHi = mid
                    }
                } else {
                    let mid = (latLo + latHi) / 2.0
                    if b == 1 {
                        latLo = mid
                    } else {
                        latHi = mid
                    }
                }
                even = !even
            }
        }
        return (minLat: latLo, maxLat: latHi, minLon: lonLo, maxLon: lonHi)
    }

    /// The 8 neighbours (N, NE, E, SE, S, SW, W, NW). Handles longitude wrap.
    /// At the poles the out-of-range row collapses onto existing cells, so fewer
    /// than 8 (deduplicated, never the cell itself) are returned. Empty for an invalid hash.
    public static func neighbors(of hash: String) -> [String] {
        guard let b = bounds(of: hash) else {
            return []
        }
        let key = hash.lowercased()
        let precision = key.count
        let cellHeight = b.maxLat - b.minLat
        let cellWidth = b.maxLon - b.minLon
        let centerLat = (b.minLat + b.maxLat) / 2.0
        let centerLon = (b.minLon + b.maxLon) / 2.0
        // (dLat, dLon) steps for N, NE, E, SE, S, SW, W, NW
        let latSteps: [Double] = [1, 1, 0, -1, -1, -1, 0, 1]
        let lonSteps: [Double] = [0, 1, 1, 1, 0, -1, -1, -1]
        var out: [String] = []
        for i in 0..<8 {
            var lat = centerLat + latSteps[i] * cellHeight
            if lat > 90.0 || lat < -90.0 {
                lat = centerLat   // clamp at the poles (deduped below)
            }
            var lon = centerLon + lonSteps[i] * cellWidth
            if lon >= 180.0 {
                lon -= 360.0
            } else if lon < -180.0 {
                lon += 360.0
            }
            let n = encode(latitude: lat, longitude: lon, precision: precision)
            if !n.isEmpty && n != key && !out.contains(n) {
                out.append(n)
            }
        }
        return out
    }

    /// (height, width) in degrees of a cell at `precision`.
    static func cellSizeDegrees(precision: Int) -> (height: Double, width: Double) {
        let bits = 5 * precision
        let latBits = bits / 2
        let lonBits = bits - latBits
        return (height: 180.0 / pow(2.0, Double(latBits)),
                width: 360.0 / pow(2.0, Double(lonBits)))
    }

    /// Largest precision in 1...9 whose cell height and width (meters) are both
    /// >= radius. The width is evaluated at the poleward edge of the query circle
    /// (where cells are narrowest) so the 3x3 block always covers the circle.
    static func queryPrecision(latitude: Double, radiusMeters: Double) -> Int {
        let radiusDegrees = radiusMeters / metersPerDegree
        let edgeLat = Swift.min(90.0, abs(latitude) + Swift.max(0.0, radiusDegrees))
        let cosLat = Swift.max(0.0, cos(edgeLat * Double.pi / 180.0))
        var best = 1
        for p in 1...9 {
            let size = cellSizeDegrees(precision: p)
            let heightMeters = size.height * metersPerDegree
            let widthMeters = size.width * metersPerDegree * cosLat
            if heightMeters >= radiusMeters && widthMeters >= radiusMeters {
                best = p
            }
        }
        return best
    }

    /// Firestore range queries (start inclusive, end exclusive) whose union covers
    /// a circle of `radiusMeters` around the center: the cell at the chosen
    /// precision plus its neighbours, deduplicated and sorted. `end` = start + "~".
    /// Empty for non-finite input.
    public static func queryBounds(latitude: Double, longitude: Double, radiusMeters: Double) -> [(start: String, end: String)] {
        if !latitude.isFinite || !longitude.isFinite {
            return []
        }
        let p = queryPrecision(latitude: latitude, radiusMeters: radiusMeters)
        let center = encode(latitude: latitude, longitude: longitude, precision: p)
        if center.isEmpty {
            return []
        }
        var cells: [String] = [center]
        for n in neighbors(of: center) {
            if !cells.contains(n) {
                cells.append(n)
            }
        }
        cells.sort()
        var out: [(start: String, end: String)] = []
        for c in cells {
            out.append((start: c, end: c + "~"))
        }
        return out
    }
}
