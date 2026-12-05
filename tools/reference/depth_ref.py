"""Reference implementation of DemotapeCore depth algorithms.

1:1 mirror of
  ios/Packages/DemotapeCore/Sources/DemotapeCore/DepthFusion.swift
  ios/Packages/DemotapeCore/Sources/DemotapeCore/MonocularDepth.swift
(ARCHITECTURE.md §4.6).  Pure Python floats (IEEE double) with sequential
summation so results match the Swift code to ~1e-12; numpy is only used to
round map values to float32 like Swift's `[Float]`.

Keep the two implementations in sync: change one -> change the other.
"""

from __future__ import annotations

import math
from dataclasses import dataclass
from typing import List, Optional, Sequence, Tuple

import numpy as np

# --------------------------------------------------------------------------
# Depth sources / noise model
# --------------------------------------------------------------------------

LIDAR = "lidar"
AR_RAYCAST = "arRaycast"
STREETSCAPE = "streetscape"
MONOCULAR = "monocular"
FEATURE_POINT = "featurePoint"  # ARKit raw feature points (ARCHITECTURE.md §4.9), appended last
ALL_KINDS = [LIDAR, AR_RAYCAST, STREETSCAPE, MONOCULAR, FEATURE_POINT]  # == DepthSourceKind.allCases order

DEFAULT_GEO_HORIZONTAL_ACCURACY = 5.0
DEFAULT_FIT_RELATIVE_ERROR = 0.25


def valid_range(kind: str) -> Tuple[float, float]:
    if kind == LIDAR:
        return (0.2, 5.0)
    if kind == AR_RAYCAST:
        return (0.2, 15.0)
    if kind == STREETSCAPE:
        return (1.0, 200.0)
    if kind == MONOCULAR:
        return (0.3, 150.0)
    if kind == FEATURE_POINT:
        return (0.2, 80.0)
    raise ValueError(kind)


def sigma(kind: str, rng: float, geo_horizontal_accuracy: Optional[float] = None,
          fit_relative_error: Optional[float] = None) -> float:
    if not math.isfinite(rng):
        return math.inf
    r = max(0.0, rng)
    if kind == LIDAR:
        return 0.02 + 0.01 * r
    if kind == AR_RAYCAST:
        return 0.05 + 0.04 * r
    if kind == STREETSCAPE:
        h = DEFAULT_GEO_HORIZONTAL_ACCURACY
        if geo_horizontal_accuracy is not None and math.isfinite(geo_horizontal_accuracy) \
                and geo_horizontal_accuracy >= 0:
            h = geo_horizontal_accuracy
        range_term = 0.02 * r
        return math.sqrt(1.0 * 1.0 + h * h * 0.25 + range_term * range_term)
    if kind == MONOCULAR:
        e = DEFAULT_FIT_RELATIVE_ERROR
        if fit_relative_error is not None and math.isfinite(fit_relative_error) \
                and fit_relative_error >= 0:
            e = fit_relative_error
        return max(0.1, e * r) + 0.05 * r
    if kind == FEATURE_POINT:
        return 0.05 + 0.03 * r + 0.002 * r * r
    raise ValueError(kind)


# --------------------------------------------------------------------------
# Fusion
# --------------------------------------------------------------------------

@dataclass
class DepthMeasurement:
    kind: str
    range: float
    sigma: float


@dataclass
class FusedDepth:
    range: float
    sigma: float
    primary: str
    contributors: List[str]


REJECTION_SIGMAS = 3.0


def fuse(ms: Sequence[DepthMeasurement]) -> Optional[FusedDepth]:
    # 1. validity filter; entries are (measurement, weight)
    valid: List[Tuple[DepthMeasurement, float]] = []
    for m in ms:
        if not (math.isfinite(m.range) and math.isfinite(m.sigma)):
            continue
        if not (m.sigma > 0):
            continue
        lo, hi = valid_range(m.kind)
        if m.range < lo or m.range > hi:
            continue
        w = 1.0 / (m.sigma * m.sigma)
        if not (math.isfinite(w) and w > 0):
            continue
        valid.append((m, w))
    if not valid:
        return None

    # 2. weighted median (lower): first element, by ascending range, whose
    #    cumulative weight reaches half of the total.
    by_range = sorted(valid, key=lambda e: (e[0].range, -e[1], ALL_KINDS.index(e[0].kind)))
    total = 0.0
    for _, w in by_range:
        total += w
    half = 0.5 * total
    median = by_range[-1][0]
    acc = 0.0
    for m, w in by_range:
        acc += w
        if acc >= half:
            median = m
            break

    # 3. reject > 3 combined sigma from the median
    survivors: List[Tuple[DepthMeasurement, float]] = []
    for m, w in valid:
        limit = REJECTION_SIGMAS * math.sqrt(m.sigma * m.sigma + median.sigma * median.sigma)
        if abs(m.range - median.range) <= limit:
            survivors.append((m, w))
    if not survivors:  # cannot happen (the median always survives); defensive
        return None

    # 4. inverse-variance mean
    sw = 0.0
    swr = 0.0
    for m, w in survivors:
        sw += w
        swr += w * m.range
    ordered = sorted(survivors, key=lambda e: (-e[1], ALL_KINDS.index(e[0].kind), e[0].range))
    contributors: List[str] = []
    for m, _ in ordered:
        if m.kind not in contributors:
            contributors.append(m.kind)
    return FusedDepth(range=swr / sw, sigma=1.0 / math.sqrt(sw),
                      primary=ordered[0][0].kind, contributors=contributors)


# --------------------------------------------------------------------------
# Relative depth map
# --------------------------------------------------------------------------

class RelativeDepthMap:
    """Row-major float32 map, sensor orientation."""

    def __init__(self, width: int, height: int, values: Sequence[float]):
        self.width = width
        self.height = height
        self.values = [float(np.float32(v)) for v in values]

    def sample(self, u: float, v: float) -> Optional[float]:
        w, h = self.width, self.height
        if w <= 0 or h <= 0 or len(self.values) != w * h:
            return None
        if not (math.isfinite(u) and math.isfinite(v)):
            return None
        if u < 0 or u > 1 or v < 0 or v > 1:
            return None
        x = min(max(u * w - 0.5, 0.0), float(w - 1))
        y = min(max(v * h - 0.5, 0.0), float(h - 1))
        x0 = int(math.floor(x))
        y0 = int(math.floor(y))
        x1 = min(x0 + 1, w - 1)
        y1 = min(y0 + 1, h - 1)
        fx = x - x0
        fy = y - y0
        v00 = self.values[y0 * w + x0]
        v10 = self.values[y0 * w + x1]
        v01 = self.values[y1 * w + x0]
        v11 = self.values[y1 * w + x1]
        if not (math.isfinite(v00) and math.isfinite(v10) and math.isfinite(v01) and math.isfinite(v11)):
            return None
        top = v00 + (v10 - v00) * fx
        bottom = v01 + (v11 - v01) * fx
        out = float(np.float32(top + (bottom - top) * fy))
        return out if math.isfinite(out) else None


# --------------------------------------------------------------------------
# Scale alignment
# --------------------------------------------------------------------------

INVERSE_DEPTH = "inverseDepth"
DEPTH = "depth"


@dataclass
class DepthAnchor:
    u: float
    v: float
    metric_depth: float
    weight: float
    kind: str = LIDAR


@dataclass
class ScaleFit:
    model: str
    a: float
    b: float
    relative_rmse: float
    inlier_count: int

    def metric_depth(self, r: float) -> Optional[float]:
        if not math.isfinite(r):
            return None
        t = self.a * r + self.b
        if not (math.isfinite(t) and t > 0):
            return None
        z = 1.0 / t if self.model == INVERSE_DEPTH else t
        if not (math.isfinite(z) and z > 0):
            return None
        return z


def median(xs: Sequence[float]) -> float:
    s = sorted(xs)
    n = len(s)
    if n == 0:
        return 0.0
    if n % 2 == 1:
        return s[n // 2]
    return 0.5 * (s[n // 2 - 1] + s[n // 2])


def weighted_line_fit(rs, ts, ws) -> Optional[Tuple[float, float]]:
    """Weighted least squares t ~= a*r + b."""
    sw = sr = st = srr = srt = 0.0
    for i in range(len(rs)):
        w = ws[i]
        sw += w
        sr += w * rs[i]
        st += w * ts[i]
        srr += w * rs[i] * rs[i]
        srt += w * rs[i] * ts[i]
    if not (sw > 0):
        return None
    den = sw * srr - sr * sr
    if not (den > 1e-12 * max(sw * srr, 1e-300)):
        return None
    a = (sw * srt - sr * st) / den
    b = (st - a * sr) / sw
    if not (math.isfinite(a) and math.isfinite(b)):
        return None
    return (a, b)


class MonocularScaleAligner:
    ANCHOR_DEPTH_RANGE = (0.2, 200.0)
    OUTPUT_DEPTH_RANGE = (0.2, 300.0)
    IRLS_ITERATIONS = 8
    HUBER_K = 1.345
    MAD_TO_SIGMA = 1.4826
    INLIER_RELATIVE_ERROR = 0.3
    RESCALE_JUMP = 0.25

    def __init__(self):
        self.min_anchors = 8
        self.smoothing = 0.3
        self.max_acceptable_relative_rmse = 0.35
        self.current: Optional[ScaleFit] = None

    def reset(self):
        self.current = None

    def _fit(self, model: str, rs, zs, ws) -> Optional[ScaleFit]:
        n = len(rs)
        ts = [(1.0 / z if model == INVERSE_DEPTH else z) for z in zs]
        line = weighted_line_fit(rs, ts, ws)
        if line is None:
            return None
        a, b = line
        for _ in range(self.IRLS_ITERATIONS):
            res = [ts[i] - (a * rs[i] + b) for i in range(n)]
            med = median(res)
            scale = self.MAD_TO_SIGMA * median([abs(x - med) for x in res])
            if not (scale > 1e-12):
                break
            k = self.HUBER_K * scale
            robust = []
            for i in range(n):
                ar = abs(res[i])
                robust.append(ws[i] * (1.0 if ar <= k else k / ar))
            nxt = weighted_line_fit(rs, ts, robust)
            if nxt is None:
                break
            a, b = nxt

        if model == INVERSE_DEPTH:
            if not (a > 0):
                return None
        else:
            if a == 0:
                return None
        fit = ScaleFit(model, a, b, 0.0, 0)
        sum_sq = 0.0
        inliers = 0
        for i in range(n):
            z_pred = fit.metric_depth(rs[i])
            if z_pred is None:
                continue
            e = (z_pred - zs[i]) / zs[i]
            if abs(e) < self.INLIER_RELATIVE_ERROR:
                sum_sq += e * e
                inliers += 1
        if inliers < max(self.min_anchors, 2):
            return None
        fit.relative_rmse = math.sqrt(sum_sq / inliers)
        fit.inlier_count = inliers
        return fit

    def _raw_fit(self, depth_map: RelativeDepthMap,
                 anchors: Sequence[DepthAnchor]) -> Optional[Tuple[ScaleFit, List[float]]]:
        """Samples the anchors and fits both models; returns (best fit, sampled r values)."""
        rs: List[float] = []
        zs: List[float] = []
        ws: List[float] = []
        lo, hi = self.ANCHOR_DEPTH_RANGE
        for an in anchors:
            z = an.metric_depth
            if not math.isfinite(z) or z < lo or z > hi:
                continue
            if not (math.isfinite(an.weight) and an.weight > 0):
                continue
            r = depth_map.sample(an.u, an.v)
            if r is None or not math.isfinite(r):
                continue
            rs.append(r)
            zs.append(z)
            ws.append(an.weight)
        if len(rs) < max(self.min_anchors, 2):
            return None

        best: Optional[ScaleFit] = None
        for model in (INVERSE_DEPTH, DEPTH):
            f = self._fit(model, rs, zs, ws)
            if f is None:
                continue
            if best is None or f.relative_rmse < best.relative_rmse:
                best = f
        if best is None:
            return None
        return (best, rs)

    def fit(self, depth_map: RelativeDepthMap, anchors: Sequence[DepthAnchor]) -> Optional[ScaleFit]:
        """Same robust fit as `update`, but no EMA and no state mutation (§4.9)."""
        result = self._raw_fit(depth_map, anchors)
        if result is None:
            return None
        return result[0]

    def update(self, depth_map: RelativeDepthMap, anchors: Sequence[DepthAnchor]) -> Optional[ScaleFit]:
        result = self._raw_fit(depth_map, anchors)
        if result is None:
            return None
        best, rs = result

        if best.relative_rmse <= self.max_acceptable_relative_rmse:
            cur = self.current
            if cur is None or cur.model != best.model:
                self.current = ScaleFit(best.model, best.a, best.b, best.relative_rmse, best.inlier_count)
            else:
                r_med = median(rs)
                p_new = best.metric_depth(r_med)
                p_cur = cur.metric_depth(r_med)
                jump = True
                if p_new is not None and p_cur is not None:
                    jump = abs(p_new - p_cur) / p_cur > self.RESCALE_JUMP
                if jump:
                    self.current = ScaleFit(best.model, best.a, best.b, best.relative_rmse, best.inlier_count)
                else:
                    s = min(max(self.smoothing, 0.0), 1.0)
                    self.current = ScaleFit(best.model,
                                            cur.a + s * (best.a - cur.a),
                                            cur.b + s * (best.b - cur.b),
                                            best.relative_rmse, best.inlier_count)
        return best

    def metric_depth(self, depth_map: RelativeDepthMap, u: float, v: float) -> Optional[float]:
        if self.current is None:
            return None
        r = depth_map.sample(u, v)
        if r is None:
            return None
        z = self.current.metric_depth(r)
        if z is None:
            return None
        lo, hi = self.OUTPUT_DEPTH_RANGE
        if z < lo or z > hi:
            return None
        return z


# --------------------------------------------------------------------------
# Deterministic test-vector generator (same LCG as the Swift tests)
# --------------------------------------------------------------------------

class LCG:
    """Knuth MMIX 64-bit LCG; `next()` is uniform in [0, 1)."""

    MASK = (1 << 64) - 1

    def __init__(self, seed: int):
        self.state = seed & self.MASK

    def next(self) -> float:
        self.state = (self.state * 6364136223846793005 + 1442695040888963407) & self.MASK
        return (self.state >> 11) / 9007199254740992.0  # 2^53


def true_depth(x: int, y: int) -> float:
    """Synthetic scene used by the tests: z in [2, 20.7] m on a 24x16 map."""
    return 2.0 + 0.6 * x + 0.3 * y


def synthetic_scene(model: str, seed: int = 42, scale: float = 2.0, noise: float = 0.002,
                    outlier_fraction: float = 0.2, width: int = 24, height: int = 16):
    """Returns (map, anchors). One anchor per pixel centre on a 3-px lattice.

    inverseDepth: r = scale / z + 0.1 (+ noise);  depth: r = 0.5 * z + 1 (+ noise).
    Draw order per pixel (row-major): noise. Then per anchor: outlier?, factor.
    """
    rng = LCG(seed)
    values = []
    for y in range(height):
        for x in range(width):
            z = true_depth(x, y)
            r = (scale / z + 0.1) if model == INVERSE_DEPTH else (0.5 * z + 1.0)
            r += (rng.next() * 2.0 - 1.0) * noise
            values.append(r)
    depth_map = RelativeDepthMap(width, height, values)
    anchors = []
    for y in range(1, height, 3):
        for x in range(1, width, 3):
            z = true_depth(x, y)
            is_outlier = rng.next() < outlier_fraction
            f = rng.next()
            if is_outlier:
                z = z * (2.0 + 2.0 * f) if f >= 0.5 else z * (0.2 + 0.4 * f)
            anchors.append(DepthAnchor((x + 0.5) / width, (y + 0.5) / height, z, 1.0, LIDAR))
    return depth_map, anchors
