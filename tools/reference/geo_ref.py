"""Python reference for DemotapeCore geometry (docs/ARCHITECTURE.md §3, §4.1-4.5).

Mirrors the Swift sources 1:1 (Vector.swift, Geodesy.swift, Camera.swift,
Geohash.swift, Comment.swift, HitDetection.swift). Pure stdlib `math`, so the
arithmetic is the same IEEE-754 double arithmetic the Swift code performs.

Vectors are plain tuples (x, y, z); quaternions are tuples (x, y, z, w).
Coordinates are tuples (latitude_deg, longitude_deg, ellipsoidal_altitude_m).
"""
from __future__ import annotations

import math
from typing import Any, Callable, Dict, List, Optional, Tuple

Vec3 = Tuple[float, float, float]
Quat = Tuple[float, float, float, float]
Geo = Tuple[float, float, float]

# --------------------------------------------------------------------------- Vec3

ZERO: Vec3 = (0.0, 0.0, 0.0)


def add(a: Vec3, b: Vec3) -> Vec3:
    return (a[0] + b[0], a[1] + b[1], a[2] + b[2])


def sub(a: Vec3, b: Vec3) -> Vec3:
    return (a[0] - b[0], a[1] - b[1], a[2] - b[2])


def scale(a: Vec3, s: float) -> Vec3:
    return (a[0] * s, a[1] * s, a[2] * s)


def dot(a: Vec3, b: Vec3) -> float:
    return a[0] * b[0] + a[1] * b[1] + a[2] * b[2]


def cross(a: Vec3, b: Vec3) -> Vec3:
    return (a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0])


def length(a: Vec3) -> float:
    return math.sqrt(dot(a, a))


def normalized(a: Vec3) -> Vec3:
    n = length(a)
    if not (n > 0.0) or not math.isfinite(n):
        return ZERO
    return (a[0] / n, a[1] / n, a[2] / n)


# --------------------------------------------------------------------------- Quat (Hamilton)

Q_IDENTITY: Quat = (0.0, 0.0, 0.0, 1.0)


def quat_axis_angle(axis: Vec3, angle_rad: float) -> Quat:
    n = normalized(axis)
    if n == ZERO:
        return Q_IDENTITY
    s = math.sin(angle_rad / 2.0)
    return (n[0] * s, n[1] * s, n[2] * s, math.cos(angle_rad / 2.0))


def quat_conj(q: Quat) -> Quat:
    return (-q[0], -q[1], -q[2], q[3])


def quat_normalized(q: Quat) -> Quat:
    n = math.sqrt(q[0] * q[0] + q[1] * q[1] + q[2] * q[2] + q[3] * q[3])
    if not (n > 0.0) or not math.isfinite(n):
        return Q_IDENTITY
    return (q[0] / n, q[1] / n, q[2] / n, q[3] / n)


def quat_mul(a: Quat, b: Quat) -> Quat:
    ax, ay, az, aw = a
    bx, by, bz, bw = b
    return (
        aw * bx + ax * bw + ay * bz - az * by,
        aw * by - ax * bz + ay * bw + az * bx,
        aw * bz + ax * by - ay * bx + az * bw,
        aw * bw - ax * bx - ay * by - az * bz,
    )


def quat_act(q: Quat, v: Vec3) -> Vec3:
    """q * (v, 0) * q^-1 for a unit quaternion."""
    u = (q[0], q[1], q[2])
    t = scale(cross(u, v), 2.0)
    return add(add(v, scale(t, q[3])), cross(u, t))


# --------------------------------------------------------------------------- Geodesy

WGS84_A = 6378137.0
WGS84_F = 1.0 / 298.257223563
WGS84_E2 = WGS84_F * (2.0 - WGS84_F)
WGS84_B = WGS84_A * (1.0 - WGS84_F)
MEAN_EARTH_RADIUS = 6371008.8


def is_valid_coordinate(c: Geo) -> bool:
    lat, lon, alt = c
    if not (math.isfinite(lat) and math.isfinite(lon) and math.isfinite(alt)):
        return False
    if abs(lat) > 90.0 or abs(lon) > 180.0:
        return False
    if lat == 0.0 and lon == 0.0:
        return False
    return True


def ecef(c: Geo) -> Vec3:
    lat = math.radians(c[0])
    lon = math.radians(c[1])
    h = c[2]
    s = math.sin(lat)
    co = math.cos(lat)
    n = WGS84_A / math.sqrt(1.0 - WGS84_E2 * s * s)
    return ((n + h) * co * math.cos(lon), (n + h) * co * math.sin(lon), (n * (1.0 - WGS84_E2) + h) * s)


def geodetic_from_ecef(p: Vec3) -> Geo:
    x, y, z = p
    r = math.sqrt(x * x + y * y)
    if r < 1e-9:
        # On the polar axis: longitude is undefined (0 by convention).
        lat = 90.0 if z >= 0.0 else -90.0
        return (lat, 0.0, abs(z) - WGS84_B)
    lon = math.atan2(y, x)
    lat = math.atan2(z, r * (1.0 - WGS84_E2))
    h = 0.0
    for _ in range(12):
        s = math.sin(lat)
        co = math.cos(lat)
        n = WGS84_A / math.sqrt(1.0 - WGS84_E2 * s * s)
        if abs(co) >= abs(s):
            h = r / co - n
        else:
            h = z / s - n * (1.0 - WGS84_E2)
        nxt = math.atan2(z, r * (1.0 - WGS84_E2 * n / (n + h)))
        done = abs(nxt - lat) < 1e-15
        lat = nxt
        if done:
            break
    s = math.sin(lat)
    co = math.cos(lat)
    n = WGS84_A / math.sqrt(1.0 - WGS84_E2 * s * s)
    if abs(co) >= abs(s):
        h = r / co - n
    else:
        h = z / s - n * (1.0 - WGS84_E2)
    return (math.degrees(lat), math.degrees(lon), h)


def enu(target: Geo, origin: Geo) -> Vec3:
    d = sub(ecef(target), ecef(origin))
    lat = math.radians(origin[0])
    lon = math.radians(origin[1])
    sl, cl = math.sin(lat), math.cos(lat)
    so, co = math.sin(lon), math.cos(lon)
    e = -so * d[0] + co * d[1]
    n = -sl * co * d[0] - sl * so * d[1] + cl * d[2]
    u = cl * co * d[0] + cl * so * d[1] + sl * d[2]
    return (e, n, u)


def coordinate_at_enu(offset: Vec3, origin: Geo) -> Geo:
    lat = math.radians(origin[0])
    lon = math.radians(origin[1])
    sl, cl = math.sin(lat), math.cos(lat)
    so, co = math.sin(lon), math.cos(lon)
    e, n, u = offset
    dx = -so * e - sl * co * n + cl * co * u
    dy = co * e - sl * so * n + cl * so * u
    dz = cl * n + sl * u
    return geodetic_from_ecef(add(ecef(origin), (dx, dy, dz)))


def haversine(a: Geo, b: Geo) -> float:
    la1, la2 = math.radians(a[0]), math.radians(b[0])
    dlat = la2 - la1
    dlon = math.radians(b[1] - a[1])
    s1 = math.sin(dlat / 2.0)
    s2 = math.sin(dlon / 2.0)
    h = s1 * s1 + math.cos(la1) * math.cos(la2) * s2 * s2
    h = min(1.0, max(0.0, h))
    return 2.0 * MEAN_EARTH_RADIUS * math.asin(math.sqrt(h))


def direction(heading_deg: float, elevation_deg: float) -> Vec3:
    h = math.radians(heading_deg)
    e = math.radians(elevation_deg)
    ce = math.cos(e)
    return (ce * math.sin(h), ce * math.cos(h), math.sin(e))


def heading_elevation(v: Vec3) -> Tuple[float, float]:
    n = normalized(v)
    if n == ZERO:
        return (0.0, 0.0)
    elevation = math.degrees(math.asin(min(1.0, max(-1.0, n[2]))))
    if math.sqrt(n[0] * n[0] + n[1] * n[1]) < 1e-9:
        return (0.0, elevation)
    heading = math.degrees(math.atan2(n[0], n[1]))
    if heading < 0.0:
        heading += 360.0
    if heading >= 360.0:
        heading = 0.0
    return (heading, elevation)


def eus_to_enu(v: Vec3) -> Vec3:
    return (v[0], -v[2], v[1])


def enu_to_eus(v: Vec3) -> Vec3:
    return (v[0], v[2], -v[1])


# --------------------------------------------------------------------------- Camera


class Intrinsics:
    def __init__(self, fx: float, fy: float, cx: float, cy: float, width: float, height: float):
        self.fx, self.fy, self.cx, self.cy, self.width, self.height = fx, fy, cx, cy, width, height

    def project(self, p: Vec3) -> Optional[Tuple[float, float]]:
        x, y, z = p
        if not (z < 0.0):
            return None
        d = -z
        u = (self.cx + self.fx * (x / d)) / self.width
        v = (self.cy - self.fy * (y / d)) / self.height
        if not (math.isfinite(u) and math.isfinite(v)):
            return None
        return (u, v)

    def _plane(self, n: Tuple[float, float]) -> Tuple[float, float]:
        xn = (n[0] * self.width - self.cx) / self.fx
        yn = (n[1] * self.height - self.cy) / self.fy
        return (xn, yn)

    def ray_direction(self, n: Tuple[float, float]) -> Vec3:
        xn, yn = self._plane(n)
        return normalized((xn, -yn, -1.0))

    def range_per_depth(self, n: Tuple[float, float]) -> float:
        xn, yn = self._plane(n)
        return math.sqrt(1.0 + xn * xn + yn * yn)

    @property
    def horizontal_fov_deg(self) -> float:
        return math.degrees(2.0 * math.atan(self.width / (2.0 * self.fx)))

    @property
    def vertical_fov_deg(self) -> float:
        return math.degrees(2.0 * math.atan(self.height / (2.0 * self.fy)))


def inside_image(n: Tuple[float, float]) -> bool:
    return 0.0 <= n[0] <= 1.0 and 0.0 <= n[1] <= 1.0


class CameraPose:
    """GeoCameraPose: coordinate + EUS-from-camera quaternion."""

    def __init__(self, coordinate: Geo, q_eus_from_camera: Quat = Q_IDENTITY):
        self.coordinate = coordinate
        self.q = q_eus_from_camera

    @property
    def forward_enu(self) -> Vec3:
        return normalized(eus_to_enu(quat_act(quat_normalized(self.q), (0.0, 0.0, -1.0))))

    @property
    def up_enu(self) -> Vec3:
        return normalized(eus_to_enu(quat_act(quat_normalized(self.q), (0.0, 1.0, 0.0))))

    @property
    def heading_deg(self) -> float:
        return heading_elevation(self.forward_enu)[0]

    @property
    def elevation_deg(self) -> float:
        return heading_elevation(self.forward_enu)[1]

    def camera_vector_from_enu(self, v: Vec3) -> Vec3:
        return quat_act(quat_conj(quat_normalized(self.q)), enu_to_eus(v))

    def enu_vector_from_camera(self, v: Vec3) -> Vec3:
        return eus_to_enu(quat_act(quat_normalized(self.q), v))


def look_quat(heading_deg: float, elevation_deg: float) -> Quat:
    """TEST HELPER (also in the Swift tests): EUS-from-camera quaternion of an
    un-rolled camera looking along heading/elevation. yaw about EUS +Y (up) by
    -heading, then pitch about camera +X by +elevation."""
    yaw = quat_axis_angle((0.0, 1.0, 0.0), -math.radians(heading_deg))
    pitch = quat_axis_angle((1.0, 0.0, 0.0), math.radians(elevation_deg))
    return quat_mul(yaw, pitch)


# --------------------------------------------------------------------------- Geohash

GEOHASH_ALPHABET = "0123456789bcdefghjkmnpqrstuvwxyz"


def geohash_encode(latitude: float, longitude: float, precision: int) -> str:
    if precision <= 0 or not (math.isfinite(latitude) and math.isfinite(longitude)):
        return ""
    lat = min(90.0, max(-90.0, latitude))
    lon = longitude
    if lon < -180.0 or lon >= 180.0:
        lon = lon - 360.0 * math.floor((lon + 180.0) / 360.0)
        if lon < -180.0 or lon >= 180.0:
            lon = -180.0
    lat_lo, lat_hi = -90.0, 90.0
    lon_lo, lon_hi = -180.0, 180.0
    out = []
    even = True  # even bit -> longitude
    bit = 0
    idx = 0
    while len(out) < precision:
        if even:
            mid = (lon_lo + lon_hi) / 2.0
            if lon >= mid:
                idx = idx * 2 + 1
                lon_lo = mid
            else:
                idx = idx * 2
                lon_hi = mid
        else:
            mid = (lat_lo + lat_hi) / 2.0
            if lat >= mid:
                idx = idx * 2 + 1
                lat_lo = mid
            else:
                idx = idx * 2
                lat_hi = mid
        even = not even
        bit += 1
        if bit == 5:
            out.append(GEOHASH_ALPHABET[idx])
            bit = 0
            idx = 0
    return "".join(out)


def geohash_bounds(h: str) -> Optional[Tuple[float, float, float, float]]:
    """(minLat, maxLat, minLon, maxLon) or None for empty / invalid input."""
    if not h:
        return None
    lat_lo, lat_hi = -90.0, 90.0
    lon_lo, lon_hi = -180.0, 180.0
    even = True
    for ch in h.lower():
        idx = GEOHASH_ALPHABET.find(ch)
        if idx < 0:
            return None
        for shift in (4, 3, 2, 1, 0):
            b = (idx >> shift) & 1
            if even:
                mid = (lon_lo + lon_hi) / 2.0
                if b == 1:
                    lon_lo = mid
                else:
                    lon_hi = mid
            else:
                mid = (lat_lo + lat_hi) / 2.0
                if b == 1:
                    lat_lo = mid
                else:
                    lat_hi = mid
            even = not even
    return (lat_lo, lat_hi, lon_lo, lon_hi)


# (dLat, dLon) steps for N, NE, E, SE, S, SW, W, NW
_NEIGHBOR_STEPS = [(1, 0), (1, 1), (0, 1), (-1, 1), (-1, 0), (-1, -1), (0, -1), (1, -1)]


def geohash_neighbors(h: str) -> List[str]:
    b = geohash_bounds(h)
    if b is None:
        return []
    key = h.lower()
    precision = len(key)
    min_lat, max_lat, min_lon, max_lon = b
    dh = max_lat - min_lat
    dw = max_lon - min_lon
    clat = (min_lat + max_lat) / 2.0
    clon = (min_lon + max_lon) / 2.0
    out: List[str] = []
    for s_lat, s_lon in _NEIGHBOR_STEPS:
        lat = clat + s_lat * dh
        if lat > 90.0 or lat < -90.0:
            lat = clat  # clamp at the poles (deduped below)
        lon = clon + s_lon * dw
        if lon >= 180.0:
            lon -= 360.0
        elif lon < -180.0:
            lon += 360.0
        n = geohash_encode(lat, lon, precision)
        if n and n != key and n not in out:
            out.append(n)
    return out


def geohash_cell_size_degrees(precision: int) -> Tuple[float, float]:
    """(height_deg, width_deg) of a cell at a precision."""
    bits = 5 * precision
    lat_bits = bits // 2
    lon_bits = bits - lat_bits
    return (180.0 / float(2 ** lat_bits), 360.0 / float(2 ** lon_bits))


METERS_PER_DEGREE = math.pi / 180.0 * MEAN_EARTH_RADIUS


def geohash_query_precision(latitude: float, radius_m: float) -> int:
    """Largest precision in 1...9 whose cell height and width are both >= radius.
    The width is evaluated at the poleward edge of the query circle (where
    cells are narrowest), so the 3x3 block always covers the circle."""
    radius_deg = radius_m / METERS_PER_DEGREE
    edge_lat = min(90.0, abs(latitude) + max(0.0, radius_deg))
    cos_lat = max(0.0, math.cos(math.radians(edge_lat)))
    best = 1
    for p in range(1, 10):
        h_deg, w_deg = geohash_cell_size_degrees(p)
        h_m = h_deg * METERS_PER_DEGREE
        w_m = w_deg * METERS_PER_DEGREE * cos_lat
        if h_m >= radius_m and w_m >= radius_m:
            best = p
    return best


def geohash_query_bounds(latitude: float, longitude: float, radius_m: float) -> List[Tuple[str, str]]:
    if not (math.isfinite(latitude) and math.isfinite(longitude)):
        return []
    p = geohash_query_precision(latitude, radius_m)
    center = geohash_encode(latitude, longitude, p)
    if not center:
        return []
    cells = [center]
    for n in geohash_neighbors(center):
        if n not in cells:
            cells.append(n)
    cells.sort()
    return [(c, c + "~") for c in cells]


# --------------------------------------------------------------------------- Comment schema

COLLECTION = "comments"
CURRENT_VERSION = 2
MAX_TEXT_LENGTH = 120
MAX_PROJECTION_DISTANCE = 150.0
GEOHASH_PRECISION = 9


class Comment:
    def __init__(self, id: str, text: str, origin: Geo, heading: float, elevation: float,
                 projection_distance: Optional[float], geohash: str, created_at: Any,
                 user_id: str, depth_source: Optional[str], schema_version: int):
        self.id = id
        self.text = text
        self.origin = origin
        self.heading = heading
        self.elevation = elevation
        self.projection_distance = projection_distance
        self.geohash = geohash
        self.created_at = created_at
        self.user_id = user_id
        self.depth_source = depth_source
        self.schema_version = schema_version

    def projection_point(self, fallback_distance: float) -> Geo:
        d = fallback_distance
        pd = self.projection_distance
        if pd is not None and math.isfinite(pd) and pd > 0.0:
            d = pd
        return coordinate_at_enu(scale(direction(self.heading, self.elevation), d), self.origin)


def sanitize(text: str) -> Optional[str]:
    t = text.strip()
    if not t or len(t) > MAX_TEXT_LENGTH:
        return None
    return t


def _number(v: Any) -> Optional[float]:
    if isinstance(v, bool):
        return None
    if isinstance(v, (int, float)):
        d = float(v)
    elif isinstance(v, str):
        try:
            d = float(v.strip())
        except ValueError:
            return None
    else:
        return None
    return d if math.isfinite(d) else None


def _string(v: Any) -> Optional[str]:
    return v if isinstance(v, str) else None


def _clean_distance(d: Optional[float]) -> Optional[float]:
    if d is None or not math.isfinite(d) or d <= 0.0:
        return None
    return min(d, MAX_PROJECTION_DISTANCE)


def _wrap360(deg: float) -> float:
    h = math.fmod(deg, 360.0)
    if h < 0.0:
        h += 360.0
    if h >= 360.0:
        h = 0.0
    return h


def _clean_elevation(deg: float) -> float:
    """Wrap to (-180, 180] (Unity eulerAngles report 350 for -10), clamp to +-90."""
    e = math.fmod(deg, 360.0)
    if e > 180.0:
        e -= 360.0
    elif e <= -180.0:
        e += 360.0
    return min(90.0, max(-90.0, e))


def make_comment(text: str, pose: CameraPose, projection_distance: Optional[float],
                 depth_source: Optional[str], user_id: str, now: Any, id: str) -> Optional[Comment]:
    clean = sanitize(text)
    if clean is None or not id:
        return None
    if not is_valid_coordinate(pose.coordinate):
        return None
    heading, elevation = pose.heading_deg, pose.elevation_deg
    if not (math.isfinite(heading) and math.isfinite(elevation)):
        return None
    return Comment(id, clean, pose.coordinate, heading, elevation, _clean_distance(projection_distance),
                   geohash_encode(pose.coordinate[0], pose.coordinate[1], GEOHASH_PRECISION),
                   now, user_id, depth_source, CURRENT_VERSION)


def decode_comment(data: Dict[str, Any], created_at: Any = None) -> Optional[Comment]:
    cid = _string(data.get("commentId"))
    if not cid:
        return None
    raw_text = _string(data.get("comment"))
    if raw_text is None:
        return None
    text = raw_text.strip()
    if not text:
        return None
    if len(text) > MAX_TEXT_LENGTH:
        text = text[:MAX_TEXT_LENGTH]  # legacy docs had no limit: truncate, don't drop
    lat = _number(data.get("latitude"))
    lon = _number(data.get("longitude"))
    alt = _number(data.get("altitude"))
    heading = _number(data.get("heading"))
    if lat is None or lon is None or alt is None or heading is None:
        return None
    origin = (lat, lon, alt)
    if not is_valid_coordinate(origin):
        return None
    elevation = _number(data.get("elevation"))
    if elevation is None:
        pitch = _number(data.get("pitch"))
        if pitch is None:
            return None
        elevation = -_clean_elevation(pitch)  # legacy pitch: positive = looking DOWN
    else:
        elevation = _clean_elevation(elevation)
    geohash = _string(data.get("geohash"))
    if not geohash:
        geohash = geohash_encode(lat, lon, GEOHASH_PRECISION)
    version = _number(data.get("schemaVersion"))
    depth_source = _string(data.get("depthSource"))
    return Comment(cid, text, origin, _wrap360(heading), elevation,
                   _clean_distance(_number(data.get("projectionDistance"))), geohash, created_at,
                   _string(data.get("userId")) or "", depth_source if depth_source else None,
                   int(version) if version is not None and abs(version) < 1e9 else 1)


def encode_comment(c: Comment) -> Dict[str, Any]:
    out: Dict[str, Any] = {
        "comment": c.text,
        "commentId": c.id,
        "userId": c.user_id,
        "latitude": c.origin[0],
        "longitude": c.origin[1],
        "altitude": c.origin[2],
        "heading": c.heading,
        "pitch": 0.0 - c.elevation,
        "elevation": c.elevation,
        "projectionDistance": c.projection_distance if c.projection_distance is not None else -1.0,
        "geohash": c.geohash,
        "schemaVersion": CURRENT_VERSION,
    }
    if c.depth_source is not None:
        out["depthSource"] = c.depth_source
    return out


# --------------------------------------------------------------------------- HIT detection


class HitConfig:
    def __init__(self):
        self.half_fov_deg = 30.0
        self.max_view_distance = 120.0
        self.fallback_projection_distance = 20.0
        self.occlusion_ratio = 1.2
        self.occlusion_margin = 1.5
        self.rehit_interval = 10.0


class HitResult:
    def __init__(self, comment_id, is_hit, distance, angle_deg, image_point, occluded,
                 relative_bearing_deg=0.0):
        self.comment_id = comment_id
        self.is_hit = is_hit
        self.distance = distance
        self.angle_deg = angle_deg
        self.image_point = image_point
        self.occluded = occluded
        self.relative_bearing_deg = relative_bearing_deg


MIN_HORIZONTAL_LENGTH = 1e-9


def relative_bearing_deg(offset: Vec3, forward: Vec3) -> float:
    """Signed angle from `forward` to `offset`, both projected on the horizontal (E, N)
    plane: degrees in (-180, 180], positive = clockwise / right (a target east of a
    north-facing camera is +90). 0 if either projection is ~zero or non-finite."""
    oe, on = offset[0], offset[1]
    fe, fn = forward[0], forward[1]
    offset_length = math.sqrt(oe * oe + on * on)
    forward_length = math.sqrt(fe * fe + fn * fn)
    if not (math.isfinite(offset_length) and math.isfinite(forward_length)):
        return 0.0
    if not (offset_length > MIN_HORIZONTAL_LENGTH and forward_length > MIN_HORIZONTAL_LENGTH):
        return 0.0
    cross_value = oe * fn - on * fe
    dot_value = oe * fe + on * fn
    degrees = math.atan2(cross_value, dot_value) * 180.0 / math.pi
    if not math.isfinite(degrees):
        return 0.0
    if degrees <= -180.0:
        return 180.0
    return degrees


def _usable_range(r: Optional[float]) -> Optional[float]:
    if r is None or not math.isfinite(r) or r <= 0.0:
        return None
    return r


def evaluate_hits(comments: List[Comment], camera: CameraPose, intrinsics: Optional[Intrinsics],
                  center_range: Optional[float],
                  scene_range: Callable[[Tuple[float, float]], Optional[float]],
                  config: Optional[HitConfig] = None) -> List[HitResult]:
    cfg = config or HitConfig()
    forward = camera.forward_enu
    out: List[HitResult] = []
    for c in comments:
        p = c.projection_point(cfg.fallback_projection_distance)
        rel = enu(p, camera.coordinate)
        dist = length(rel)
        cosang = min(1.0, max(-1.0, dot(normalized(rel), forward)))
        angle = math.degrees(math.acos(cosang))
        image_point = intrinsics.project(camera.camera_vector_from_enu(rel)) if intrinsics else None
        scene_r = None
        if intrinsics is not None:
            if image_point is not None and inside_image(image_point):
                scene_r = _usable_range(scene_range(image_point))
        else:
            scene_r = _usable_range(center_range)
        occluded = scene_r is not None and dist > scene_r * cfg.occlusion_ratio + cfg.occlusion_margin
        is_hit = dist <= cfg.max_view_distance and angle <= cfg.half_fov_deg and not occluded
        out.append(HitResult(c.id, is_hit, dist, angle, image_point, occluded,
                             relative_bearing_deg(rel, forward)))
    return out


class HitScheduler:
    def __init__(self, rehit_interval: float):
        self.rehit_interval = rehit_interval
        self._shown: Dict[str, float] = {}

    def update(self, results: List[HitResult], known_ids: set, now: float) -> List[str]:
        self._shown = {k: v for k, v in self._shown.items() if k in known_ids}
        out: List[str] = []
        for r in results:
            if not r.is_hit or r.comment_id not in known_ids:
                continue
            last = self._shown.get(r.comment_id)
            if last is not None and now - last < self.rehit_interval:
                continue
            self._shown[r.comment_id] = now
            out.append(r.comment_id)
        return out

    def last_shown(self, comment_id: str) -> Optional[float]:
        return self._shown.get(comment_id)
