"""Reference implementation of DemotapeCore transparent-surface (glass) handling.

1:1 mirror of
  ios/Packages/DemotapeCore/Sources/DemotapeCore/Transparency.swift
(ARCHITECTURE.md §4.9).  Keep the two implementations in sync: change one ->
change the other.
"""

from __future__ import annotations

import math
from dataclasses import dataclass, field
from typing import List, Optional, Sequence, Tuple

from depth_ref import (
    ALL_KINDS, AR_RAYCAST, FEATURE_POINT, LIDAR, STREETSCAPE,
    DepthAnchor, DepthMeasurement, RelativeDepthMap, ScaleFit,
)


@dataclass
class TransparencyConfig:
    ratio: float = 1.6             # far must exceed near * ratio ...
    min_gap: float = 1.0           # ... and near + min_gap (meters)
    hold_seconds: float = 1.5
    center_radius: float = 0.12    # normalized radius around the image center
    min_center_feature_points: int = 3


GLASS_SENSITIVE_KINDS = frozenset([LIDAR, AR_RAYCAST])
INDEPENDENT_KINDS = frozenset([FEATURE_POINT, STREETSCAPE])


def is_transparent_hit(near: float, far: float, config: TransparencyConfig) -> bool:
    if not (math.isfinite(near) and math.isfinite(far) and near > 0 and far > 0):
        return False
    return far > near * config.ratio and far - near > config.min_gap


def lower_median(xs: Sequence[float]) -> Optional[float]:
    """Element at index (n - 1) // 2 of the sorted values; None when empty."""
    if len(xs) == 0:
        return None
    s = sorted(xs)
    return s[(len(s) - 1) // 2]


def center_feature_range(anchors: Sequence[DepthAnchor], intrinsics,
                         config: TransparencyConfig) -> Optional[float]:
    """`intrinsics` is a geo_ref.Intrinsics (needs `range_per_depth((u, v))`)."""
    ranges: List[float] = []
    for an in anchors:
        if an.kind != FEATURE_POINT:
            continue
        du = an.u - 0.5
        dv = an.v - 0.5
        distance = math.sqrt(du * du + dv * dv)
        if not (math.isfinite(distance) and distance <= config.center_radius):
            continue
        rng = an.metric_depth * intrinsics.range_per_depth((an.u, an.v))
        if not (math.isfinite(rng) and rng > 0):
            continue
        ranges.append(rng)
    if len(ranges) == 0 or len(ranges) < config.min_center_feature_points:
        return None
    return lower_median(ranges)


def filter_anchors(anchors: Sequence[DepthAnchor], depth_map: RelativeDepthMap,
                   independent_fit: Optional[ScaleFit],
                   config: TransparencyConfig) -> Tuple[List[DepthAnchor], int]:
    """Returns (kept, rejected)."""
    if independent_fit is None:
        return (list(anchors), 0)
    kept: List[DepthAnchor] = []
    rejected = 0
    for an in anchors:
        drop = False
        if an.kind in GLASS_SENSITIVE_KINDS:
            r = depth_map.sample(an.u, an.v)
            if r is not None:
                z_ind = independent_fit.metric_depth(r)
                if z_ind is not None:
                    drop = is_transparent_hit(an.metric_depth, z_ind, config)
        if drop:
            rejected += 1
        else:
            kept.append(an)
    return (kept, rejected)


@dataclass
class TransparencyVerdict:
    is_transparent: bool
    near_range: Optional[float]
    far_estimate: Optional[float]
    evidence: List[str]


@dataclass
class TransparencyDetector:
    config: TransparencyConfig = field(default_factory=TransparencyConfig)
    is_transparent: bool = False
    _hold_until: float = -math.inf

    def update(self, measurements: Sequence[DepthMeasurement], now: float) -> TransparencyVerdict:
        near: Optional[float] = None
        far_ranges: List[float] = []
        far_kinds: List[str] = []
        for m in measurements:
            if not (math.isfinite(m.range) and m.range > 0):
                continue
            if m.kind in GLASS_SENSITIVE_KINDS:
                near = m.range if near is None else min(near, m.range)
            else:
                far_ranges.append(m.range)
                if m.kind not in far_kinds:
                    far_kinds.append(m.kind)
        far = lower_median(far_ranges)
        evidence = sorted(far_kinds, key=ALL_KINDS.index)

        if not math.isfinite(now):
            return TransparencyVerdict(self.is_transparent, near, far, evidence)

        positive = False
        if near is not None and far is not None:
            positive = is_transparent_hit(near, far, self.config)
        if positive:
            self._hold_until = now + self.config.hold_seconds
        self.is_transparent = positive or now < self._hold_until
        return TransparencyVerdict(self.is_transparent, near, far, evidence)

    def reset(self) -> None:
        self.is_transparent = False
        self._hold_until = -math.inf
