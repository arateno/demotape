"""pytest for geo_ref.py. The Swift XCTests in
ios/Packages/DemotapeCore/Tests/DemotapeCoreTests use the SAME vectors."""
import math

import pytest

from geo_ref import *  # noqa: F401,F403

OMIYA = (35.906, 139.624, 70.0)
NORTH_100 = (35.90690123800592, 139.624, 70.0)       # 100 m along the meridian
EAST_100 = (35.906, 139.62510776864863, 70.0)        # 100 m along the parallel
K = Intrinsics(1450.0, 1450.0, 960.0, 720.0, 1920.0, 1440.0)


def vec_close(a, b, tol):
    return all(abs(x - y) <= tol for x, y in zip(a, b))


# ----------------------------------------------------------------- vectors / quaternions

def test_vec_basics():
    assert cross((1, 0, 0), (0, 1, 0)) == (0, 0, 1)
    assert dot((1, 2, 3), (4, 5, 6)) == 32
    assert length((3, 4, 12)) == 13
    assert normalized(ZERO) == ZERO
    assert vec_close(normalized((0, 3, 4)), (0, 0.6, 0.8), 1e-15)


def test_quat_rotation_right_handed():
    q = quat_axis_angle((0, 1, 0), math.pi / 2)
    assert vec_close(quat_act(q, (0, 0, 1)), (1, 0, 0), 1e-12)   # +Z -> +X
    assert vec_close(quat_act(q, (1, 0, 0)), (0, 0, -1), 1e-12)  # +X -> -Z
    assert vec_close(quat_act(quat_conj(q), quat_act(q, (0.3, -2, 5))), (0.3, -2, 5), 1e-12)


def test_quat_product_composes():
    a = quat_axis_angle((0, 0, 1), math.pi / 2)   # X -> Y
    b = quat_axis_angle((1, 0, 0), math.pi / 2)   # Y -> Z
    v = (0, 1, 0)
    # (a*b) acts as "b first, then a"
    assert vec_close(quat_act(quat_mul(a, b), v), quat_act(a, quat_act(b, v)), 1e-12)
    assert vec_close(quat_act(quat_mul(a, b), v), (0, 0, 1), 1e-12)
    assert quat_normalized((0, 0, 0, 0)) == Q_IDENTITY
    assert vec_close(quat_normalized((0, 0, 0, 2)), Q_IDENTITY, 0)


# ----------------------------------------------------------------- geodesy

def test_ecef_known_value():
    assert vec_close(ecef(OMIYA), (-3940216.4036663226, 3350542.084580786, 3719789.6034566257), 1e-6)
    assert vec_close(ecef((0.0, 0.0, 0.0)), (6378137.0, 0.0, 0.0), 1e-9)
    assert vec_close(ecef((90.0, 0.0, 0.0)), (0.0, 0.0, 6356752.314245179), 1e-6)


@pytest.mark.parametrize("c", [
    OMIYA, (-33.8568, 151.2153, 5.0), (64.1466, -21.9426, 30.0), (0.0, 10.0, 0.0),
    (89.9999999, 10.0, 5.0), (90.0, 0.0, 10.0), (-90.0, 0.0, 10.0), (35.0, -179.9999, 8000.0),
    (-12.5, 45.25, -400.0),
])
def test_ecef_round_trip(c):
    g = geodetic_from_ecef(ecef(c))
    assert abs(g[0] - c[0]) < 1e-9
    assert abs(g[1] - c[1]) < 1e-9
    assert abs(g[2] - c[2]) < 1e-6   # far below the 1 mm requirement


def test_enu_100m_offsets():
    assert vec_close(enu(NORTH_100, OMIYA), (0.0, 100.0, 0.0), 0.01)
    assert vec_close(enu(EAST_100, OMIYA), (100.0, 0.0, 0.0), 0.01)
    assert vec_close(enu((35.906, 139.624, 170.0), OMIYA), (0.0, 0.0, 100.0), 1e-6)
    assert vec_close(enu(OMIYA, OMIYA), ZERO, 0)


def test_enu_round_trip():
    off = (30.0, -40.0, 12.0)
    c = coordinate_at_enu(off, OMIYA)
    assert abs(c[0] - 35.9056395050074) < 1e-9
    assert abs(c[1] - 139.6243323284628) < 1e-9
    assert abs(c[2] - 82.00019630789757) < 1e-6
    assert vec_close(enu(c, OMIYA), off, 1e-6)


def test_haversine_agrees_with_enu():
    for target in (NORTH_100, EAST_100):
        h = haversine(OMIYA, target)
        e = length(enu(target, OMIYA))
        assert abs(h - e) / e < 0.005
    assert abs(haversine(OMIYA, NORTH_100) - 100.213232378458) < 1e-6
    assert haversine(OMIYA, OMIYA) == 0.0


def test_direction_and_inverse():
    assert vec_close(direction(0, 0), (0, 1, 0), 1e-12)
    assert vec_close(direction(90, 0), (1, 0, 0), 1e-12)
    assert vec_close(direction(180, 0), (0, -1, 0), 1e-12)
    assert vec_close(direction(0, 90), (0, 0, 1), 1e-12)
    assert direction(45, -30)[2] == pytest.approx(-0.5, abs=1e-12)
    for h, e in [(0, 0), (90, 0), (225, -20), (359.5, 45), (10, 30)]:
        hh, ee = heading_elevation(scale(direction(h, e), 7.0))
        assert hh == pytest.approx(h, abs=1e-9)
        assert ee == pytest.approx(e, abs=1e-9)
    assert heading_elevation((0, 0, 5)) == (0.0, 90.0)
    assert heading_elevation((0, 0, -5)) == (0.0, -90.0)
    assert heading_elevation((-1, 0, 0))[0] == pytest.approx(270.0, abs=1e-12)


def test_eus_enu_swap():
    assert eus_to_enu((1, 2, 3)) == (1, -3, 2)
    assert enu_to_eus((1, -3, 2)) == (1, 2, 3)


def test_coordinate_validity():
    assert is_valid_coordinate(OMIYA)
    assert not is_valid_coordinate((0.0, 0.0, 0.0))
    assert not is_valid_coordinate((91.0, 10.0, 0.0))
    assert not is_valid_coordinate((10.0, 181.0, 0.0))
    assert not is_valid_coordinate((float("nan"), 10.0, 0.0))
    assert not is_valid_coordinate((10.0, 10.0, float("inf")))


# ----------------------------------------------------------------- camera

def test_pose_identity_faces_north():
    p = CameraPose(OMIYA)
    assert vec_close(p.forward_enu, (0, 1, 0), 1e-12)
    assert vec_close(p.up_enu, (0, 0, 1), 1e-12)
    assert p.heading_deg == pytest.approx(0.0, abs=1e-9)
    assert p.elevation_deg == pytest.approx(0.0, abs=1e-9)


def test_pose_yaw_minus_90_faces_east():
    p = CameraPose(OMIYA, quat_axis_angle((0, 1, 0), -math.pi / 2))
    assert vec_close(p.forward_enu, (1, 0, 0), 1e-12)
    assert p.heading_deg == pytest.approx(90.0, abs=1e-9)
    assert p.elevation_deg == pytest.approx(0.0, abs=1e-9)


def test_pose_pitch_up_30():
    p = CameraPose(OMIYA, quat_axis_angle((1, 0, 0), math.radians(30)))
    assert p.elevation_deg == pytest.approx(30.0, abs=1e-9)
    assert p.heading_deg == pytest.approx(0.0, abs=1e-9)
    assert vec_close(p.up_enu, (0, -0.5, math.sqrt(3) / 2), 1e-12)


def test_look_quat_and_camera_vectors():
    for h, e in [(0, 0), (90, 0), (225, -20), (10, 30)]:
        p = CameraPose(OMIYA, look_quat(h, e))
        assert p.heading_deg == pytest.approx(h, abs=1e-9)
        assert p.elevation_deg == pytest.approx(e, abs=1e-9)
        assert abs(p.up_enu[2] - math.cos(math.radians(e))) < 1e-12    # no roll
    p = CameraPose(OMIYA, look_quat(90, 0))        # facing east
    assert vec_close(p.camera_vector_from_enu((10, 0, 0)), (0, 0, -10), 1e-9)   # ahead
    assert vec_close(p.camera_vector_from_enu((0, -3, 0)), (3, 0, 0), 1e-9)     # south = right
    assert vec_close(p.camera_vector_from_enu((0, 0, 2)), (0, 2, 0), 1e-9)      # up
    v = (1.5, -2.5, 0.75)
    assert vec_close(p.enu_vector_from_camera(p.camera_vector_from_enu(v)), v, 1e-12)


def test_intrinsics_project():
    assert K.project((0, 0, -5)) == (0.5, 0.5)
    u, v = K.project((1, 0.5, -5))
    assert u == pytest.approx(0.6510416666666666, abs=1e-12)   # right of center
    assert v == pytest.approx(0.3993055555555556, abs=1e-12)   # above center (v grows down)
    assert K.project((0, 0, 1)) is None
    assert K.project((0, 0, 0)) is None


def test_intrinsics_ray_and_range():
    n = (0.75, 0.25)
    d = K.ray_direction(n)
    assert vec_close(d, (0.30588143418103975, 0.2294110756357798, -0.9240168324218909), 1e-12)
    assert length(d) == pytest.approx(1.0, abs=1e-12)
    back = K.project(scale(d, 12.0))
    assert vec_close(back, n, 1e-12)
    k = K.range_per_depth(n)
    assert k == pytest.approx(1.0822313673431183, abs=1e-12)
    assert k == pytest.approx(1.0 / -d[2], abs=1e-12)          # range = z * k
    assert K.range_per_depth((0.5, 0.5)) == 1.0
    assert K.horizontal_fov_deg == pytest.approx(67.01461297738007, abs=1e-9)
    assert K.vertical_fov_deg == pytest.approx(52.81355189132773, abs=1e-9)


def test_inside_image():
    assert inside_image((0.5, 0.5)) and inside_image((0.0, 1.0))
    assert not inside_image((-0.01, 0.5)) and not inside_image((0.5, 1.01))


# ----------------------------------------------------------------- geohash

def test_geohash_known_vectors():
    assert geohash_encode(42.6, -5.6, 5) == "ezs42"
    assert geohash_encode(57.64911, 10.40744, 11) == "u4pruydqqvj"
    assert geohash_encode(35.906, 139.624, 9) == "xn7k30rpe"
    assert geohash_encode(35.906, 139.624, 0) == ""
    assert geohash_encode(float("nan"), 139.624, 9) == ""
    assert geohash_encode(35.906, 139.624 + 360.0, 9) == "xn7k30rpe"


def test_geohash_bounds():
    assert geohash_bounds("ezs42") == (42.5830078125, 42.626953125, -5.625, -5.5810546875)
    assert geohash_bounds("") is None
    assert geohash_bounds("abc") is None       # 'a' is not in the alphabet
    b = geohash_bounds("xn7k30rpe")
    assert b[0] <= 35.906 <= b[1] and b[2] <= 139.624 <= b[3]


def test_geohash_neighbors():
    assert geohash_neighbors("dqcjq") == ["dqcjw", "dqcjx", "dqcjr", "dqcjp", "dqcjn", "dqcjj", "dqcjm", "dqcjt"]
    assert geohash_neighbors("ezs42") == ["ezs48", "ezs49", "ezs43", "ezs41", "ezs40", "ezefp", "ezefr", "ezefx"]
    # antimeridian wrap
    assert geohash_neighbors("xbpbp") == ["xbpbr", "80002", "80000", "2pbpb", "rzzzz", "rzzzy", "xbpbn", "xbpbq"]
    # pole: northern row clamps onto existing cells -> deduped
    assert geohash_neighbors("u") == ["v", "t", "s", "e", "g"]
    assert geohash_neighbors("a!") == []


def test_geohash_query_precision():
    expected = {10: 8, 50: 7, 100: 7, 150: 6, 200: 6, 1000: 5, 5000: 4, 1e7: 1, 0: 9}
    for r, p in expected.items():
        assert geohash_query_precision(35.906, r) == p


def test_geohash_query_bounds_cover_circle():
    bounds = geohash_query_bounds(35.906, 139.624, 100.0)
    assert bounds == [(c, c + "~") for c in
                      ["xn7k30n", "xn7k30p", "xn7k30q", "xn7k30r", "xn7k30w", "xn7k30x", "xn7k320", "xn7k322", "xn7k328"]]
    # every point on (and inside) the circle falls in one of the ranges
    for radius in (25.0, 100.0, 149.0, 600.0):
        bs = geohash_query_bounds(35.906, 139.624, radius)
        assert len(bs) == 9 and bs == sorted(bs)
        for i in range(72):
            for frac in (0.5, 1.0):
                h = i * 5.0
                c = coordinate_at_enu(scale(direction(h, 0.0), radius * frac), OMIYA)
                g = geohash_encode(c[0], c[1], 9)
                assert any(s <= g < e for s, e in bs), (radius, h)
    assert geohash_query_bounds(float("nan"), 0.0, 10.0) == []


# ----------------------------------------------------------------- comments

LEGACY_DOC = {
    "comment": "  ここにいるよ \n",
    "commentId": "0123456789abcdef0123456789abcdef",
    "userId": "user-1",
    "latitude": 35.906,
    "longitude": 139.624,
    "altitude": 71,              # Int on purpose
    "heading": 90,
    "pitch": 16.5,               # Unity: positive = looking DOWN
    "projectionDistance": 5.25,
    "geohash": "xn7k30rpe",
}


def test_sanitize():
    assert sanitize("  hi \n") == "hi"
    assert sanitize(" \n\t ") is None
    assert sanitize("a" * 120) == "a" * 120
    assert sanitize("a" * 121) is None


def test_decode_legacy():
    c = decode_comment(LEGACY_DOC, created_at=1700000000.0)
    assert c is not None
    assert c.id == "0123456789abcdef0123456789abcdef"
    assert c.text == "ここにいるよ"
    assert c.origin == (35.906, 139.624, 71.0)
    assert c.heading == 90.0
    assert c.elevation == -16.5                 # sign flipped
    assert c.projection_distance == 5.25
    assert c.geohash == "xn7k30rpe"
    assert c.user_id == "user-1"
    assert c.depth_source is None
    assert c.schema_version == 1
    assert c.created_at == 1700000000.0


def test_decode_variants():
    d = dict(LEGACY_DOC)
    d["projectionDistance"] = -1
    assert decode_comment(d).projection_distance is None
    d["projectionDistance"] = 0
    assert decode_comment(d).projection_distance is None
    d["projectionDistance"] = 500.0
    assert decode_comment(d).projection_distance == 150.0
    d["projectionDistance"] = "42.5"            # numbers as strings are tolerated
    assert decode_comment(d).projection_distance == 42.5
    del d["projectionDistance"]
    assert decode_comment(d).projection_distance is None

    d = dict(LEGACY_DOC)
    d["elevation"] = 12.0                       # v2 field wins over pitch
    d["schemaVersion"] = 2
    d["depthSource"] = "lidar"
    c = decode_comment(d)
    assert c.elevation == 12.0 and c.schema_version == 2 and c.depth_source == "lidar"

    d = dict(LEGACY_DOC)
    d["pitch"] = 350.0                          # Unity eulerAngles.x for "10 deg up"
    assert decode_comment(d).elevation == pytest.approx(10.0)
    d["heading"] = -90
    assert decode_comment(d).heading == 270.0

    d = dict(LEGACY_DOC)
    del d["geohash"]
    del d["userId"]
    c = decode_comment(d)
    assert c.geohash == "xn7k30rpe" and c.user_id == ""

    d = dict(LEGACY_DOC)
    d["comment"] = "x" * 300
    assert decode_comment(d).text == "x" * 120


def test_decode_rejects():
    for key in ("commentId", "comment", "latitude", "longitude", "altitude", "heading", "pitch"):
        d = dict(LEGACY_DOC)
        del d[key]
        assert decode_comment(d) is None, key
    for key, bad in (("comment", "   "), ("commentId", ""), ("latitude", 123.0),
                     ("longitude", float("nan")), ("latitude", "abc")):
        d = dict(LEGACY_DOC)
        d[key] = bad
        assert decode_comment(d) is None, key
    d = dict(LEGACY_DOC)
    d["latitude"] = 0
    d["longitude"] = 0
    assert decode_comment(d) is None


def test_encode_round_trip():
    c = decode_comment(LEGACY_DOC)
    c.depth_source = "monocular"
    e = encode_comment(c)
    assert e["schemaVersion"] == 2
    assert e["elevation"] == -16.5 and e["pitch"] == 16.5
    assert e["projectionDistance"] == 5.25
    assert e["comment"] == "ここにいるよ" and e["commentId"] == c.id
    assert e["depthSource"] == "monocular"
    assert "timestamp" not in e
    c2 = decode_comment(e)
    assert c2.elevation == c.elevation and c2.heading == c.heading and c2.origin == c.origin
    assert c2.schema_version == 2 and c2.geohash == c.geohash and c2.depth_source == "monocular"
    c.projection_distance = None
    c.depth_source = None
    e = encode_comment(c)
    assert e["projectionDistance"] == -1.0 and "depthSource" not in e
    assert decode_comment(e).projection_distance is None


def test_make_comment():
    pose = CameraPose((35.906, 139.624, 71.5), look_quat(225.0, -20.0))
    c = make_comment("  hello ", pose, 500.0, "lidar", "u1", 123.0, "abc")
    assert c.text == "hello" and c.id == "abc" and c.user_id == "u1"
    assert c.heading == pytest.approx(225.0, abs=1e-9)
    assert c.elevation == pytest.approx(-20.0, abs=1e-9)
    assert c.projection_distance == 150.0
    assert c.geohash == "xn7k30rpe" and c.schema_version == 2 and c.depth_source == "lidar"
    assert make_comment("x", pose, -1.0, None, "u1", 0, "abc").projection_distance is None
    assert make_comment("x", pose, None, None, "u1", 0, "abc").projection_distance is None
    assert make_comment("   ", pose, 5.0, None, "u1", 0, "abc") is None
    assert make_comment("x", CameraPose((0.0, 0.0, 0.0)), 5.0, None, "u1", 0, "abc") is None


def test_projection_point():
    c = decode_comment(dict(LEGACY_DOC, heading=0, pitch=0, projectionDistance=100.0, altitude=70))
    p = c.projection_point(20.0)
    assert vec_close(enu(p, OMIYA), (0.0, 100.0, 0.0), 1e-6)
    c.projection_distance = None
    assert vec_close(enu(c.projection_point(20.0), OMIYA), (0.0, 20.0, 0.0), 1e-6)


# ----------------------------------------------------------------- HIT detection

EYE = 1.5
POSTER = (35.906, 139.624, 70.0 + EYE)
DOWN_DEG = math.degrees(math.atan2(EYE, 5.0))          # 16.69924423399362
DOWN_DIST = math.sqrt(5.0 * 5.0 + EYE * EYE)           # 5.220153254455275


def ground_comment():
    """Posted by the legacy app: looking NORTH and DOWN at the ground 5 m ahead."""
    return decode_comment({
        "comment": "足元", "commentId": "ground", "userId": "u",
        "latitude": POSTER[0], "longitude": POSTER[1], "altitude": POSTER[2],
        "heading": 0, "pitch": DOWN_DEG, "projectionDistance": DOWN_DIST,
    })


def viewer_looking_at(target_enu_from_poster, viewer_enu_from_poster):
    viewer = coordinate_at_enu(viewer_enu_from_poster, POSTER)
    target = coordinate_at_enu(target_enu_from_poster, POSTER)
    h, e = heading_elevation(enu(target, viewer))
    return CameraPose(viewer, look_quat(h, e))


def test_constants():
    assert DOWN_DEG == pytest.approx(16.69924423399362, abs=1e-12)
    assert DOWN_DIST == pytest.approx(5.220153254455275, abs=1e-12)


def test_looking_down_projects_below_poster():
    c = ground_comment()
    assert c.elevation < 0
    p = c.projection_point(20.0)
    assert p[2] < POSTER[2]                               # the Unity sign bug put it ABOVE
    assert vec_close(enu(p, POSTER), (0.0, 5.0, -EYE), 1e-6)


def test_second_user_hits_ground_point_not_sky():
    c = ground_comment()
    # viewer stands 10 m east of the ground point, eye height 1.5 m
    cam = viewer_looking_at((0.0, 5.0, -EYE), (10.0, 5.0, 0.0))
    r = evaluate_hits([c], cam, K, None, lambda n: None)[0]
    assert r.is_hit and not r.occluded
    assert r.distance == pytest.approx(math.sqrt(100.0 + EYE * EYE), abs=1e-4)
    assert r.angle_deg < 0.01
    assert vec_close(r.image_point, (0.5, 0.5), 1e-6)
    # same place, looking at the sky above the point (what the buggy version matched)
    sky = viewer_looking_at((0.0, 5.0, 2.0 * EYE + 40.0), (10.0, 5.0, 0.0))
    r = evaluate_hits([c], sky, K, None, lambda n: None)[0]
    assert not r.is_hit and r.angle_deg > 30.0
    # looking the opposite way: behind the camera, no image point
    back = CameraPose(cam.coordinate, look_quat(90.0, 0.0))
    r = evaluate_hits([c], back, K, None, lambda n: None)[0]
    assert not r.is_hit and r.image_point is None


def test_fov_cone_and_distance_limits():
    c = decode_comment({"comment": "a", "commentId": "far", "latitude": OMIYA[0], "longitude": OMIYA[1],
                        "altitude": 70, "heading": 0, "pitch": 0, "projectionDistance": 50})
    # projection point is 50 m north of OMIYA
    def at(heading, south=0.0):
        cam = CameraPose(coordinate_at_enu((0.0, -south, 0.0), OMIYA), look_quat(heading, 0.0))
        return evaluate_hits([c], cam, None, None, lambda n: None)[0]
    assert at(0.0).is_hit and at(0.0).image_point is None
    assert at(0.0).distance == pytest.approx(50.0, abs=1e-6)
    assert at(29.0).is_hit and at(29.0).angle_deg == pytest.approx(29.0, abs=1e-6)
    assert not at(31.0).is_hit
    assert at(0.0, south=69.0).is_hit           # 119 m
    assert not at(0.0, south=71.0).is_hit       # 121 m > maxViewDistance


def test_relative_bearing():
    # helper: (offset, forward) in ENU, only the horizontal (E, N) parts matter
    assert relative_bearing_deg((1.0, 0.0, 0.0), (0.0, 1.0, 0.0)) == pytest.approx(90.0, abs=1e-12)    # east of north-facing
    assert relative_bearing_deg((-1.0, 0.0, 0.0), (0.0, 1.0, 0.0)) == pytest.approx(-90.0, abs=1e-12)
    assert relative_bearing_deg((0.0, -1.0, 0.0), (0.0, 1.0, 0.0)) == 180.0                             # behind
    assert relative_bearing_deg((-0.0, -1.0, 0.0), (-0.0, 1.0, 0.0)) == 180.0                           # atan2 = -pi -> +180
    assert relative_bearing_deg((0.0, 7.0, 0.0), (0.0, 1.0, 0.0)) == 0.0
    assert relative_bearing_deg((0.0, 5.0, 0.0), (1.0, 0.0, 0.0)) == pytest.approx(-90.0, abs=1e-12)   # north of east-facing
    assert relative_bearing_deg((-1.0, -1.0, 0.0), (0.0, 1.0, 0.0)) == pytest.approx(-135.0, abs=1e-12)
    assert relative_bearing_deg((1.0, 1.0, 5.0), (0.0, 1.0, -3.0)) == pytest.approx(45.0, abs=1e-12)   # vertical parts ignored
    assert relative_bearing_deg((0.0, 0.0, 5.0), (0.0, 1.0, 0.0)) == 0.0                                # target straight above
    assert relative_bearing_deg((3.0, 0.0, 0.0), (0.0, 0.0, 1.0)) == 0.0                                # camera looking straight up
    assert relative_bearing_deg((float("nan"), 1.0, 0.0), (0.0, 1.0, 0.0)) == 0.0

    # through evaluate_hits: the projection point is 50 m north of OMIYA
    c = decode_comment({"comment": "a", "commentId": "far", "latitude": OMIYA[0], "longitude": OMIYA[1],
                        "altitude": 70, "heading": 0, "pitch": 0, "projectionDistance": 50})
    def bearing(heading, elevation=0.0):
        cam = CameraPose(OMIYA, look_quat(heading, elevation))
        return evaluate_hits([c], cam, None, None, lambda n: None)[0].relative_bearing_deg
    assert bearing(0.0) == pytest.approx(0.0, abs=1e-6)
    assert bearing(270.0) == pytest.approx(90.0, abs=1e-6)      # facing west: north is to the right
    assert bearing(90.0) == pytest.approx(-90.0, abs=1e-6)      # facing east: north is to the left
    assert abs(bearing(180.0)) == pytest.approx(180.0, abs=1e-6)
    assert bearing(300.0, 40.0) == pytest.approx(60.0, abs=1e-6)    # independent of elevation
    assert bearing(30.0, -20.0) == pytest.approx(-30.0, abs=1e-6)
    assert HitResult("x", True, 1.0, 0.0, None, False).relative_bearing_deg == 0.0


def test_occlusion():
    c = decode_comment({"comment": "a", "commentId": "occ", "latitude": OMIYA[0], "longitude": OMIYA[1],
                        "altitude": 70, "heading": 0, "pitch": 0, "projectionDistance": 50})
    cam = CameraPose(OMIYA, look_quat(0.0, 0.0))
    seen = []

    def wall(r):
        def f(n):
            seen.append(n)
            return r
        return f
    # threshold: dist <= range * 1.2 + 1.5  ->  50 <= r*1.2+1.5  <=>  r >= 40.4166..
    r = evaluate_hits([c], cam, K, None, wall(40.0))[0]
    assert r.occluded and not r.is_hit
    assert vec_close(seen[-1], (0.5, 0.5), 1e-6)
    r = evaluate_hits([c], cam, K, None, wall(41.0))[0]
    assert not r.occluded and r.is_hit
    # invalid depth samples are "no depth"
    for bad in (None, 0.0, -3.0, float("nan")):
        assert evaluate_hits([c], cam, K, None, wall(bad))[0].is_hit
    # with intrinsics, centerRange is ignored
    assert evaluate_hits([c], cam, K, 10.0, lambda n: None)[0].is_hit
    # without intrinsics, centerRange is the occluder
    r = evaluate_hits([c], cam, None, 10.0, wall(100.0))[0]
    assert r.occluded and not r.is_hit
    assert evaluate_hits([c], cam, None, 45.0, lambda n: None)[0].is_hit
    # in the cone but outside the image -> sceneRange not consulted
    narrow = Intrinsics(6000.0, 6000.0, 960.0, 720.0, 1920.0, 1440.0)
    seen.clear()
    r = evaluate_hits([c], CameraPose(OMIYA, look_quat(20.0, 0.0)), narrow, None, wall(1.0))[0]
    assert r.is_hit and not seen and not inside_image(r.image_point)


def test_scheduler_emits_once_until_interval():
    s = HitScheduler(10.0)
    hit = HitResult("a", True, 5.0, 1.0, None, False)
    miss = HitResult("b", False, 5.0, 80.0, None, False)
    known = {"a", "b"}
    assert s.update([hit, miss], known, 100.0) == ["a"]
    assert s.last_shown("a") == 100.0 and s.last_shown("b") is None
    for t in (100.1, 105.0, 109.9):            # Unity re-emitted every frame
        assert s.update([hit, miss], known, t) == []
    assert s.update([hit, miss], known, 110.0) == ["a"]
    assert s.last_shown("a") == 110.0
    assert s.update([hit, hit], known, 130.0) == ["a"]       # duplicates in one frame
    # forgetting: id leaves knownIDs -> state dropped -> immediate re-emit when back
    assert s.update([], {"b"}, 131.0) == []
    assert s.last_shown("a") is None
    assert s.update([hit], known, 132.0) == ["a"]
    # results for unknown ids are ignored
    assert s.update([HitResult("zz", True, 1.0, 1.0, None, False)], known, 200.0) == []
