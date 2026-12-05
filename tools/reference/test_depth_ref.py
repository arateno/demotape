"""pytest for depth_ref.py. The numeric vectors and expected values here are the
same ones used by DepthFusionTests.swift / MonocularDepthTests.swift."""

import math

import pytest

from depth_ref import (
    ALL_KINDS, AR_RAYCAST, DEPTH, FEATURE_POINT, INVERSE_DEPTH, LIDAR, MONOCULAR, STREETSCAPE,
    DepthAnchor, DepthMeasurement, LCG, MonocularScaleAligner, RelativeDepthMap, ScaleFit,
    fuse, sigma, synthetic_scene, true_depth, valid_range,
)


def meas(kind, rng, **kw):
    return DepthMeasurement(kind, rng, sigma(kind, rng, **kw))


# ---------------------------------------------------------------- noise model

def test_valid_ranges():
    assert valid_range(LIDAR) == (0.2, 5.0)
    assert valid_range(AR_RAYCAST) == (0.2, 15.0)
    assert valid_range(STREETSCAPE) == (1.0, 200.0)
    assert valid_range(MONOCULAR) == (0.3, 150.0)
    assert valid_range(FEATURE_POINT) == (0.2, 80.0)


def test_sigma_values():
    assert sigma(LIDAR, 2.0) == pytest.approx(0.04, abs=1e-12)
    assert sigma(AR_RAYCAST, 3.0) == pytest.approx(0.17, abs=1e-12)
    assert sigma(STREETSCAPE, 40.0) == pytest.approx(2.808914381037628, abs=1e-12)
    assert sigma(STREETSCAPE, 40.0, geo_horizontal_accuracy=2.0) == pytest.approx(1.624807680927192, abs=1e-12)
    assert sigma(MONOCULAR, 2.6) == pytest.approx(0.78, abs=1e-12)
    assert sigma(MONOCULAR, 10.0, fit_relative_error=0.1) == pytest.approx(1.5, abs=1e-12)
    assert sigma(MONOCULAR, 0.3, fit_relative_error=0.1) == pytest.approx(0.115, abs=1e-12)  # floor 0.1
    assert sigma(FEATURE_POINT, 10.0) == pytest.approx(0.55, abs=1e-12)   # 0.05 + 0.3 + 0.2
    assert sigma(LIDAR, float("nan")) == math.inf
    # bad optional inputs fall back to the defaults
    assert sigma(STREETSCAPE, 40.0, geo_horizontal_accuracy=float("nan")) == sigma(STREETSCAPE, 40.0)
    assert sigma(MONOCULAR, 2.6, fit_relative_error=-1.0) == sigma(MONOCULAR, 2.6)


def test_sigma_monotonic_in_range():
    for kind in ALL_KINDS:
        prev = 0.0
        for r in (0.5, 1.0, 2.0, 5.0, 20.0, 100.0):
            s = sigma(kind, r)
            assert s > 0 and s >= prev
            prev = s


# --------------------------------------------------------------------- fusion

def test_fuse_empty_and_invalid():
    assert fuse([]) is None
    assert fuse([
        DepthMeasurement(LIDAR, float("nan"), 0.1),
        DepthMeasurement(LIDAR, 7.0, 0.1),            # > 5 m
        DepthMeasurement(AR_RAYCAST, 0.1, 0.1),       # < 0.2 m
        DepthMeasurement(MONOCULAR, 5.0, 0.0),        # sigma 0
        DepthMeasurement(MONOCULAR, 5.0, -1.0),
        DepthMeasurement(STREETSCAPE, 30.0, float("inf")),
        DepthMeasurement(STREETSCAPE, 30.0, float("nan")),
    ]) is None


def test_fuse_single_passthrough():
    f = fuse([meas(STREETSCAPE, 40.0)])
    assert f.range == pytest.approx(40.0, abs=1e-12)
    assert f.sigma == pytest.approx(2.808914381037628, abs=1e-12)
    assert f.primary == STREETSCAPE
    assert f.contributors == [STREETSCAPE]


def test_fuse_lidar_dominates_monocular():
    f = fuse([meas(LIDAR, 2.0), meas(MONOCULAR, 2.6)])
    assert f.range == pytest.approx(2.0015737704918033, abs=1e-9)
    assert f.sigma == pytest.approx(0.039947506539063544, abs=1e-9)
    assert abs(f.range - 2.0) < 0.01
    assert f.primary == LIDAR
    assert f.contributors == [LIDAR, MONOCULAR]
    # order of the input must not matter
    g = fuse([meas(MONOCULAR, 2.6), meas(LIDAR, 2.0)])
    assert g.range == pytest.approx(f.range, abs=1e-12)
    assert g.contributors == f.contributors


def test_fuse_conflict_streetscape_vs_near_raycast():
    # Streetscape says 40 m (sigma 2.81), an ARKit plane raycast says 3 m (sigma 0.17).
    # They disagree by far more than 3 combined sigma, so exactly one survives.
    # The weighted median is the heavier (more precise) measurement = the 3 m
    # raycast, so the streetscape value is the one that is rejected.
    f = fuse([meas(STREETSCAPE, 40.0), meas(AR_RAYCAST, 3.0)])
    assert f.range == pytest.approx(3.0, abs=1e-12)
    assert f.sigma == pytest.approx(0.17, abs=1e-12)
    assert f.primary == AR_RAYCAST
    assert f.contributors == [AR_RAYCAST]
    # ...even when monocular agrees with streetscape (inverse-variance weights).
    f = fuse([meas(STREETSCAPE, 40.0), meas(MONOCULAR, 43.0), meas(AR_RAYCAST, 3.0)])
    assert f.contributors == [AR_RAYCAST]
    # Without the near raycast, streetscape + monocular fuse normally.
    f = fuse([meas(STREETSCAPE, 40.0), meas(MONOCULAR, 43.0)])
    assert f.range == pytest.approx(40.13580034423408, abs=1e-9)
    assert f.sigma == pytest.approx(2.744602902910432, abs=1e-9)
    assert f.contributors == [STREETSCAPE, MONOCULAR]


def test_fuse_mixed_with_outlier_and_garbage():
    f = fuse([
        DepthMeasurement(AR_RAYCAST, 4.0, 0.2),
        DepthMeasurement(LIDAR, 4.1, 0.06),
        DepthMeasurement(MONOCULAR, 4.4, 1.3),
        DepthMeasurement(LIDAR, 6.0, 0.1),               # out of LiDAR range
        DepthMeasurement(STREETSCAPE, float("nan"), 1.0),
        DepthMeasurement(MONOCULAR, 5.0, 0.0),
    ])
    assert f.range == pytest.approx(4.092344367990464, abs=1e-9)
    assert f.sigma == pytest.approx(0.057413503141328266, abs=1e-9)
    assert f.primary == LIDAR
    assert f.contributors == [LIDAR, AR_RAYCAST, MONOCULAR]


def test_fuse_rejects_3_sigma_outlier():
    f = fuse([
        DepthMeasurement(AR_RAYCAST, 10.0, 0.3),
        DepthMeasurement(MONOCULAR, 10.4, 0.5),
        DepthMeasurement(STREETSCAPE, 14.0, 0.6),   # |14-10| = 4 > 3*sqrt(0.36+0.09) = 2.01
    ])
    assert f.contributors == [AR_RAYCAST, MONOCULAR]
    assert f.range == pytest.approx(10.105882352941176, abs=1e-9)
    assert f.sigma == pytest.approx(0.2572478777137633, abs=1e-9)


# ------------------------------------------------------------------- sampling

def test_sample_bilinear():
    m = RelativeDepthMap(2, 2, [0.0, 1.0, 2.0, 3.0])
    assert m.sample(0.5, 0.5) == pytest.approx(1.5, abs=1e-6)
    assert m.sample(0.25, 0.25) == pytest.approx(0.0, abs=1e-6)   # pixel centre (0,0)
    assert m.sample(0.75, 0.25) == pytest.approx(1.0, abs=1e-6)
    assert m.sample(0.25, 0.75) == pytest.approx(2.0, abs=1e-6)
    assert m.sample(0.5, 0.25) == pytest.approx(0.5, abs=1e-6)
    assert m.sample(0.0, 0.0) == pytest.approx(0.0, abs=1e-6)     # clamped to edge
    assert m.sample(1.0, 1.0) == pytest.approx(3.0, abs=1e-6)
    assert m.sample(0.4, 0.9) == pytest.approx(2.3, abs=1e-6)
    assert m.sample(-0.01, 0.5) is None
    assert m.sample(0.5, 1.01) is None
    assert m.sample(float("nan"), 0.5) is None


def test_sample_non_finite_and_malformed():
    m = RelativeDepthMap(2, 2, [0.0, float("nan"), 2.0, 3.0])
    assert m.sample(0.5, 0.5) is None
    assert m.sample(0.25, 0.25) is None          # NaN corner even with zero weight
    assert RelativeDepthMap(2, 2, [0.0, 1.0, 2.0]).sample(0.5, 0.5) is None
    assert RelativeDepthMap(0, 0, []).sample(0.5, 0.5) is None
    assert RelativeDepthMap(1, 1, [7.0]).sample(0.3, 0.9) == pytest.approx(7.0, abs=1e-6)


# ------------------------------------------------------------------ scale fit

def test_lcg_vectors():
    rng = LCG(42)
    assert rng.next() == pytest.approx(0.5682303266439076, abs=1e-15)
    assert rng.next() == pytest.approx(0.2254634289477513, abs=1e-15)
    assert rng.next() == pytest.approx(0.41283831882951183, abs=1e-15)
    assert rng.state == 7615522811268512075


def test_scale_fit_metric_depth():
    inv = ScaleFit(INVERSE_DEPTH, 0.5, -0.05, 0.0, 10)
    assert inv.metric_depth(0.3) == pytest.approx(10.0, abs=1e-9)
    assert inv.metric_depth(0.1) is None          # 1/z == 0
    assert inv.metric_depth(0.05) is None         # negative
    assert inv.metric_depth(float("nan")) is None
    dep = ScaleFit(DEPTH, 2.0, -2.0, 0.0, 10)
    assert dep.metric_depth(6.0) == pytest.approx(10.0, abs=1e-9)
    assert dep.metric_depth(1.0) is None
    assert dep.metric_depth(0.5) is None


def worst_relative_error(aligner, depth_map):
    worst = 0.0
    for y in range(depth_map.height):
        for x in range(depth_map.width):
            z = aligner.metric_depth(depth_map, (x + 0.5) / depth_map.width, (y + 0.5) / depth_map.height)
            assert z is not None
            worst = max(worst, abs(z - true_depth(x, y)) / true_depth(x, y))
    return worst


def test_aligner_disparity_with_noise_and_outliers():
    depth_map, anchors = synthetic_scene(INVERSE_DEPTH)
    assert len(anchors) == 40
    outliers = sum(1 for i, an in enumerate(anchors)
                   if abs(an.metric_depth - true_depth(1 + 3 * (i % 8), 1 + 3 * (i // 8))) > 1e-9)
    assert outliers == 4
    al = MonocularScaleAligner()
    fit = al.update(depth_map, anchors)
    assert fit.model == INVERSE_DEPTH
    assert fit.a == pytest.approx(0.5008820975262621, abs=1e-6)
    assert fit.b == pytest.approx(-0.050407639901359345, abs=1e-6)
    assert fit.relative_rmse == pytest.approx(0.00614272017196242, abs=1e-6)
    assert fit.inlier_count == 36
    assert al.current == fit
    assert worst_relative_error(al, depth_map) < 0.05
    assert al.metric_depth(depth_map, 0.5, 0.5) == pytest.approx(11.161926578500676, abs=1e-4)


def test_aligner_depth_like_map_picks_depth_model():
    depth_map, anchors = synthetic_scene(DEPTH)
    al = MonocularScaleAligner()
    fit = al.update(depth_map, anchors)
    assert fit.model == DEPTH
    assert fit.a == pytest.approx(1.9995717516829945, abs=1e-6)
    assert fit.b == pytest.approx(-1.9981218655432536, abs=1e-6)
    assert fit.inlier_count == 36
    assert worst_relative_error(al, depth_map) < 0.05


def test_aligner_too_few_anchors():
    depth_map, anchors = synthetic_scene(INVERSE_DEPTH, noise=0.0, outlier_fraction=0.0)
    al = MonocularScaleAligner()
    assert al.update(depth_map, anchors[:7]) is None
    assert al.current is None
    assert al.metric_depth(depth_map, 0.5, 0.5) is None
    assert al.update(depth_map, anchors[:8]) is not None
    # unusable anchors do not count
    al.reset()
    assert al.current is None
    bad = list(anchors[:7]) + [
        DepthAnchor(0.5, 0.5, 0.05, 1.0),            # metric depth < 0.2
        DepthAnchor(0.5, 0.5, 500.0, 1.0),           # > 200
        DepthAnchor(0.5, 0.5, float("nan"), 1.0),
        DepthAnchor(1.5, 0.5, 5.0, 1.0),             # outside the image
        DepthAnchor(0.5, 0.5, 5.0, 0.0),             # zero weight
    ]
    assert al.update(depth_map, bad) is None
    assert al.current is None


def test_aligner_degenerate_constant_map():
    depth_map = RelativeDepthMap(4, 4, [1.0] * 16)
    anchors = [DepthAnchor((i % 4 + 0.5) / 4, (i // 4 + 0.5) / 4, 2.0 + i, 1.0) for i in range(16)]
    al = MonocularScaleAligner()
    assert al.update(depth_map, anchors) is None
    assert al.current is None


def test_aligner_rejects_bad_fit_but_returns_it():
    depth_map, anchors = synthetic_scene(INVERSE_DEPTH, noise=0.0, outlier_fraction=0.0)
    al = MonocularScaleAligner()
    al.max_acceptable_relative_rmse = 1e-12
    fit = al.update(depth_map, anchors)
    assert fit is not None and fit.relative_rmse > 1e-12
    assert al.current is None


def test_aligner_ema_and_rescale_jump():
    def scene(scale):
        return synthetic_scene(INVERSE_DEPTH, scale=scale, noise=0.0, outlier_fraction=0.0)

    al = MonocularScaleAligner()
    m, a = scene(2.0)
    f1 = al.update(m, a)
    assert f1.a == pytest.approx(0.5, abs=1e-6) and f1.b == pytest.approx(-0.05, abs=1e-6)
    assert al.current == f1                                   # first fit taken as is

    m, a = scene(2.2)                                         # ~9 % scale change -> EMA
    f2 = al.update(m, a)
    assert f2.a == pytest.approx(1 / 2.2, abs=1e-6) and f2.b == pytest.approx(-0.1 / 2.2, abs=1e-6)
    assert al.current.a == pytest.approx(0.5 + 0.3 * (1 / 2.2 - 0.5), abs=1e-6)       # 0.4863636
    assert al.current.b == pytest.approx(-0.05 + 0.3 * (-0.1 / 2.2 + 0.05), abs=1e-6)  # -0.0486364
    assert al.current.inlier_count == 40

    m, a = scene(4.0)                                         # 2x re-scale -> jump
    f3 = al.update(m, a)
    assert al.current == f3
    assert f3.a == pytest.approx(0.25, abs=1e-6) and f3.b == pytest.approx(-0.025, abs=1e-6)

    m, a = synthetic_scene(DEPTH, noise=0.0, outlier_fraction=0.0)   # model change -> replace
    f4 = al.update(m, a)
    assert f4.model == DEPTH and al.current == f4
    assert f4.a == pytest.approx(2.0, abs=1e-6) and f4.b == pytest.approx(-2.0, abs=1e-6)

    al.reset()
    assert al.current is None


def test_aligner_output_range_limit():
    al = MonocularScaleAligner()
    depth_map, anchors = synthetic_scene(INVERSE_DEPTH, noise=0.0, outlier_fraction=0.0)
    al.update(depth_map, anchors)
    # r = 0.1001 -> 1/z = 0.00005 -> z = 20 km: outside 0.2...300
    far = RelativeDepthMap(1, 1, [0.1001])
    assert al.metric_depth(far, 0.5, 0.5) is None
    # r = 20 -> z = 0.1005 m: too close
    near = RelativeDepthMap(1, 1, [20.0])
    assert al.metric_depth(near, 0.5, 0.5) is None
    ok = RelativeDepthMap(1, 1, [0.3])
    assert al.metric_depth(ok, 0.5, 0.5) == pytest.approx(10.0, abs=1e-4)
