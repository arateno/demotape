"""pytest for transparency_ref.py (ARCHITECTURE.md §4.9). The numeric vectors and
expected values here are the same ones used by TransparencyTests.swift."""

import math

import pytest

from depth_ref import (
    AR_RAYCAST, FEATURE_POINT, INVERSE_DEPTH, LIDAR, MONOCULAR, STREETSCAPE,
    DepthAnchor, DepthMeasurement, MonocularScaleAligner, sigma, synthetic_scene, true_depth,
)
from geo_ref import Intrinsics
from transparency_ref import (
    GLASS_SENSITIVE_KINDS, INDEPENDENT_KINDS,
    TransparencyConfig, TransparencyDetector, TransparencyVerdict,
    center_feature_range, filter_anchors, is_transparent_hit, lower_median,
)

K = Intrinsics(1450.0, 1450.0, 960.0, 720.0, 1920.0, 1440.0)
WIDTH, HEIGHT = 24, 16


def meas(kind, rng):
    return DepthMeasurement(kind, rng, sigma(kind, rng))


def glass_scene():
    """Disparity map of the synthetic scene (no anchor outliers). On the 3-px lattice
    (40 pixels), in row-major order, each pixel gets a feature point at the true depth
    followed by a glass-sensitive anchor: for x < 13 a LiDAR hit at the true depth, for
    x >= 13 (a window; true depth >= 10.1 m) a hit on the glass at 1.0 m (LiDAR on odd
    rows, ARKit raycast on even rows)."""
    depth_map, _ = synthetic_scene(INVERSE_DEPTH, outlier_fraction=0.0)
    anchors = []
    for y in range(1, HEIGHT, 3):
        for x in range(1, WIDTH, 3):
            u, v = (x + 0.5) / WIDTH, (y + 0.5) / HEIGHT
            z = true_depth(x, y)
            anchors.append(DepthAnchor(u, v, z, 1.0, FEATURE_POINT))
            if x >= 13:
                anchors.append(DepthAnchor(u, v, 1.0, 1.0, LIDAR if y % 2 == 1 else AR_RAYCAST))
            else:
                anchors.append(DepthAnchor(u, v, z, 1.0, LIDAR))
    return depth_map, anchors


# ------------------------------------------------------------------------ rule

def test_config_defaults_and_kind_sets():
    c = TransparencyConfig()
    assert (c.ratio, c.min_gap, c.hold_seconds, c.center_radius, c.min_center_feature_points) \
        == (1.6, 1.0, 1.5, 0.12, 3)
    assert GLASS_SENSITIVE_KINDS == {LIDAR, AR_RAYCAST}
    assert INDEPENDENT_KINDS == {FEATURE_POINT, STREETSCAPE}


def test_feature_point_noise_model():
    from depth_ref import ALL_KINDS, valid_range
    assert ALL_KINDS == ["lidar", "arRaycast", "streetscape", "monocular", "featurePoint"]
    assert valid_range(FEATURE_POINT) == (0.2, 80.0)
    assert sigma(FEATURE_POINT, 10.0) == pytest.approx(0.55, abs=1e-12)
    assert sigma(FEATURE_POINT, 12.0) == pytest.approx(0.698, abs=1e-12)
    assert sigma(FEATURE_POINT, -5.0) == pytest.approx(0.05, abs=1e-12)
    assert sigma(FEATURE_POINT, float("nan")) == math.inf


def test_is_transparent_hit():
    c = TransparencyConfig()
    assert is_transparent_hit(0.8, 12.0, c)
    assert not is_transparent_hit(2.0, 2.1, c)
    assert not is_transparent_hit(1.0, 1.9, c)       # ratio ok (1.9 > 1.6), gap 0.9 <= 1.0
    assert is_transparent_hit(1.0, 2.5, c)
    assert not is_transparent_hit(10.0, 15.0, c)     # gap ok, ratio 1.5 <= 1.6
    assert not is_transparent_hit(10.0, 16.0, c)     # strict: far must EXCEED near * ratio
    assert is_transparent_hit(10.0, 16.5, c)
    assert not is_transparent_hit(12.0, 0.8, c)      # far closer than near
    nan, inf = float("nan"), float("inf")
    for near, far in [(nan, 12.0), (0.8, nan), (0.8, inf), (inf, inf), (0.0, 12.0), (-1.0, 12.0), (0.8, 0.0)]:
        assert not is_transparent_hit(near, far, c)
    c.ratio = 20.0
    assert not is_transparent_hit(0.8, 12.0, c)


def test_lower_median():
    assert lower_median([]) is None
    assert lower_median([3.0]) == 3.0
    assert lower_median([14.0, 11.0]) == 11.0
    assert lower_median([12.0, 14.0, 11.0]) == 12.0
    assert lower_median([4.0, 1.0, 3.0, 2.0]) == 2.0


# -------------------------------------------------------------------- detector

def test_detector_glass_scenario():
    d = TransparencyDetector()
    assert not d.is_transparent
    v = d.update([meas(LIDAR, 0.8), meas(AR_RAYCAST, 0.9), meas(MONOCULAR, 11.0),
                  meas(FEATURE_POINT, 12.0), meas(STREETSCAPE, 14.0)], 0.0)
    assert v == TransparencyVerdict(True, 0.8, 12.0, [STREETSCAPE, MONOCULAR, FEATURE_POINT])
    assert d.is_transparent


def test_detector_agreement_is_not_transparent():
    d = TransparencyDetector()
    v = d.update([meas(LIDAR, 2.0), meas(FEATURE_POINT, 2.1)], 0.0)
    assert v == TransparencyVerdict(False, 2.0, 2.1, [FEATURE_POINT])
    assert not d.is_transparent


def test_detector_hold():
    d = TransparencyDetector()
    glass = [meas(LIDAR, 0.8), meas(FEATURE_POINT, 12.0)]
    wall = [meas(LIDAR, 2.0), meas(FEATURE_POINT, 2.1)]
    assert d.update(glass, 0.0).is_transparent
    v = d.update(wall, 1.0)                           # negative evidence, inside the 1.5 s hold
    assert v == TransparencyVerdict(True, 2.0, 2.1, [FEATURE_POINT])
    assert d.update([], 1.4).is_transparent
    assert not d.update(wall, 1.6).is_transparent
    assert not d.is_transparent
    # a new positive frame restarts the hold; the hold ends exactly at now + holdSeconds
    assert d.update(glass, 10.0).is_transparent
    assert d.update(wall, 11.25).is_transparent
    assert not d.update(wall, 11.5).is_transparent
    # non-finite `now` changes nothing
    assert d.update(glass, 20.0).is_transparent
    v = d.update(wall, float("nan"))
    assert v == TransparencyVerdict(True, 2.0, 2.1, [FEATURE_POINT])
    assert d.update(wall, 21.0).is_transparent        # the hold from t = 20 is still running
    d.reset()
    assert not d.is_transparent
    assert not d.update(wall, 20.5).is_transparent    # reset cleared the hold
    fresh = TransparencyDetector()
    v = fresh.update(glass, float("nan"))
    assert v == TransparencyVerdict(False, 0.8, 12.0, [FEATURE_POINT])
    assert not fresh.update(wall, 0.1).is_transparent  # the NaN frame did not start a hold


def test_detector_needs_near_and_far():
    d = TransparencyDetector()
    assert d.update([], 0.0) == TransparencyVerdict(False, None, None, [])
    v = d.update([meas(FEATURE_POINT, 12.0), meas(STREETSCAPE, 14.0)], 0.1)       # no near
    assert v == TransparencyVerdict(False, None, 12.0, [STREETSCAPE, FEATURE_POINT])
    v = d.update([meas(LIDAR, 0.8), meas(AR_RAYCAST, 0.9)], 0.2)                   # no far
    assert v == TransparencyVerdict(False, 0.8, None, [])
    # unusable ranges are ignored
    v = d.update([DepthMeasurement(LIDAR, float("nan"), 0.1), DepthMeasurement(AR_RAYCAST, 0.0, 0.1),
                  DepthMeasurement(LIDAR, -2.0, 0.1), meas(FEATURE_POINT, 12.0),
                  DepthMeasurement(STREETSCAPE, float("inf"), 1.0)], 0.3)
    assert v == TransparencyVerdict(False, None, 12.0, [FEATURE_POINT])
    assert not d.is_transparent


def test_detector_uses_min_near_and_lower_median_far():
    d = TransparencyDetector()
    # near = min(3.0, 0.9); far = lower median of [30, 2, 2.2, 40] = 2.2 -> gap 1.3, ratio 2.4
    v = d.update([meas(AR_RAYCAST, 3.0), meas(LIDAR, 0.9), meas(STREETSCAPE, 30.0),
                  meas(FEATURE_POINT, 2.0), meas(FEATURE_POINT, 2.2), meas(MONOCULAR, 40.0)], 0.0)
    assert v == TransparencyVerdict(True, 0.9, 2.2, [STREETSCAPE, MONOCULAR, FEATURE_POINT])
    # one far outlier among agreeing sources does not make glass
    d.reset()
    v = d.update([meas(LIDAR, 2.0), meas(FEATURE_POINT, 2.1), meas(MONOCULAR, 2.2),
                  meas(STREETSCAPE, 40.0)], 0.0)
    assert v == TransparencyVerdict(False, 2.0, 2.2, [STREETSCAPE, MONOCULAR, FEATURE_POINT])


# -------------------------------------------------------------- center features

def test_center_feature_range():
    anchors = [
        DepthAnchor(0.5, 0.5, 12.0, 1.0, FEATURE_POINT),
        DepthAnchor(0.55, 0.5, 10.0, 1.0, FEATURE_POINT),
        DepthAnchor(0.5, 0.6, 14.0, 1.0, FEATURE_POINT),
        DepthAnchor(0.5, 0.65, 3.0, 1.0, FEATURE_POINT),     # 0.15 from the center: outside 0.12
        DepthAnchor(0.5, 0.5, 0.8, 1.0, LIDAR),              # not a feature point
    ]
    c = TransparencyConfig()
    # ranges: 12.0, 10.0219, 14.0689 -> median 12.0
    assert center_feature_range(anchors, K, c) == pytest.approx(12.0, abs=1e-12)
    c.min_center_feature_points = 4
    assert center_feature_range(anchors, K, c) is None
    c.center_radius = 0.2                                     # now 4 points: 3.03, 10.02, 12, 14.07
    assert center_feature_range(anchors, K, c) == pytest.approx(10.021892801018232, abs=1e-9)  # lower median
    c.min_center_feature_points = 5
    assert center_feature_range(anchors, K, c) is None
    assert center_feature_range([], K, TransparencyConfig()) is None
    # unusable depths do not count
    bad = [DepthAnchor(0.5, 0.5, float("nan"), 1.0, FEATURE_POINT),
           DepthAnchor(0.5, 0.5, -1.0, 1.0, FEATURE_POINT),
           DepthAnchor(0.5, 0.5, 5.0, 1.0, FEATURE_POINT),
           DepthAnchor(0.5, 0.5, 6.0, 1.0, FEATURE_POINT)]
    assert center_feature_range(bad, K, TransparencyConfig()) is None
    c = TransparencyConfig()
    c.min_center_feature_points = 2
    assert center_feature_range(bad, K, c) == pytest.approx(5.0, abs=1e-12)


# --------------------------------------------------------------- anchor filter

def test_filter_anchors_drops_only_glass_hits():
    depth_map, anchors = glass_scene()
    assert len(anchors) == 80
    c = TransparencyConfig()
    al = MonocularScaleAligner()
    independent = [a for a in anchors if a.kind in INDEPENDENT_KINDS]
    assert len(independent) == 40
    fit = al.fit(depth_map, independent)
    assert fit.model == INVERSE_DEPTH
    assert fit.a == pytest.approx(0.501157940065284, abs=1e-6)
    assert fit.b == pytest.approx(-0.050534196276483576, abs=1e-6)
    assert fit.inlier_count == 40
    assert al.current is None

    kept, rejected = filter_anchors(anchors, depth_map, fit, c)
    assert rejected == 20
    assert len(kept) == 60
    # exactly the glass hits are gone; order preserved
    expected = [a for a in anchors if not (a.kind in GLASS_SENSITIVE_KINDS and a.metric_depth == 1.0)]
    assert kept == expected
    assert sum(1 for a in kept if a.kind == FEATURE_POINT) == 40
    assert sum(1 for a in kept if a.kind == LIDAR) == 20
    assert sum(1 for a in kept if a.kind == AR_RAYCAST) == 0

    # no independent fit -> nothing is filtered
    kept_all, rejected_none = filter_anchors(anchors, depth_map, None, c)
    assert kept_all == anchors and rejected_none == 0

    # non-glass-sensitive kinds are never dropped, nor anchors without a map sample / usable depth
    extra = [
        DepthAnchor(0.9, 0.5, 1.0, 1.0, FEATURE_POINT),
        DepthAnchor(0.9, 0.5, 1.0, 1.0, STREETSCAPE),
        DepthAnchor(0.9, 0.5, 1.0, 1.0, MONOCULAR),
        DepthAnchor(1.5, 0.5, 1.0, 1.0, LIDAR),               # outside the map
        DepthAnchor(0.9, 0.5, float("nan"), 1.0, LIDAR),
        DepthAnchor(0.9, 0.5, 1.0, 1.0, LIDAR),               # the only glass hit
    ]
    kept_extra, rejected_extra = filter_anchors(extra, depth_map, fit, c)
    assert rejected_extra == 1
    assert len(kept_extra) == 5 and kept_extra[:4] == extra[:4] and math.isnan(kept_extra[4].metric_depth)

    # the glass anchors skew the scale fit; the filtered set does not
    u, v = 0.9, 0.5
    skewed = MonocularScaleAligner()
    skewed.update(depth_map, anchors)
    assert skewed.metric_depth(depth_map, u, v) == pytest.approx(14.938895673922495, abs=1e-3)
    clean = MonocularScaleAligner()
    clean.update(depth_map, kept)
    assert clean.metric_depth(depth_map, u, v) == pytest.approx(16.935670801894776, abs=1e-3)


# ------------------------------------------------------------------ aligner.fit

def test_aligner_fit_does_not_mutate():
    depth_map, anchors = synthetic_scene(INVERSE_DEPTH)
    al = MonocularScaleAligner()
    fit = al.fit(depth_map, anchors)
    assert al.current is None
    assert fit.model == INVERSE_DEPTH
    assert fit.a == pytest.approx(0.5008820975262621, abs=1e-6)
    assert fit.b == pytest.approx(-0.050407639901359345, abs=1e-6)
    assert fit.inlier_count == 36
    assert al.fit(depth_map, anchors[:7]) is None

    # fit == the raw fit `update` returns
    assert al.update(depth_map, anchors) == fit
    assert al.current == fit
    # a different fit afterwards leaves `current` alone (no EMA, no replacement)
    other_map, other_anchors = synthetic_scene(INVERSE_DEPTH, seed=7, scale=4.0)
    other = al.fit(other_map, other_anchors)
    assert other is not None and other.a == pytest.approx(0.25, abs=0.01)
    assert al.current == fit
