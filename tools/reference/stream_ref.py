"""Reference implementation of the vertical comment-stream layout.

1:1 mirror of ios/Packages/DemotapeCore/Sources/DemotapeCore/StreamLayout.swift
(ARCHITECTURE.md §4.8). Keep both in sync.

Geometry: every comment is a vertical column of glyphs that rises from below
the screen to above it. "Edge" values are distances from the screen bottom
(points, positive up). The top edge starts at 0 and the item is finished when
its bottom edge reaches `screen_height`.
"""

from __future__ import annotations

import unicodedata
from dataclasses import dataclass
from typing import Dict, List, Optional, Tuple


@dataclass
class StreamLayoutConfig:
    screen_height: float
    column_count: int = 10
    duration: float = 5.0
    gap: float = 12.0


@dataclass
class StreamPlacement:
    key: str
    lane: int
    start_time: float
    height: float
    speed: float
    duration: float

    @property
    def end_time(self) -> float:
        return self.start_time + self.duration

    def top_edge(self, t: float) -> float:
        return self.speed * (t - self.start_time)

    def bottom_edge(self, t: float) -> float:
        return self.top_edge(t) - self.height


class StreamLayoutEngine:
    MIN_DURATION = 0.001

    def __init__(self, config: StreamLayoutConfig):
        self.config = config
        self._items: List[StreamPlacement] = []          # insertion order
        self._by_key: Dict[str, StreamPlacement] = {}
        self._last_in_lane: Dict[int, StreamPlacement] = {}

    @property
    def active(self) -> List[StreamPlacement]:
        return list(self._items)

    def _lane_is_free(self, prev: StreamPlacement, new: StreamPlacement) -> bool:
        gap = self.config.gap
        start = new.start_time
        if prev.end_time <= start:
            return True
        # at the moment the new item appears (its top edge is at 0)
        if prev.bottom_edge(start) - new.top_edge(start) < gap:
            return False
        # at the moment the first of the two leaves; the difference is linear
        # in t, so both ends being OK means the whole interval is OK.
        t_end = min(prev.end_time, new.end_time)
        return prev.bottom_edge(t_end) - new.top_edge(t_end) >= gap

    def place(self, key: str, height: float, at: float) -> StreamPlacement:
        existing = self._by_key.get(key)
        if existing is not None:
            return existing
        h = height if (height == height and height > 0 and height != float("inf")) else 0.0
        duration = max(self.config.duration, self.MIN_DURATION)
        lanes = max(self.config.column_count, 1)
        candidate = StreamPlacement(key, 0, at, h, (self.config.screen_height + h) / duration, duration)

        chosen: Optional[int] = None
        for lane in range(lanes):
            prev = self._last_in_lane.get(lane)
            if prev is None or self._lane_is_free(prev, candidate):
                chosen = lane
                break
        if chosen is None:
            best_lane = 0
            best_end = float("inf")
            for lane in range(lanes):
                prev = self._last_in_lane.get(lane)
                end = prev.end_time if prev is not None else float("-inf")
                if end < best_end:
                    best_end = end
                    best_lane = lane
            chosen = best_lane

        candidate.lane = chosen
        self._items.append(candidate)
        self._by_key[key] = candidate
        self._last_in_lane[chosen] = candidate
        return candidate

    def prune(self, now: float) -> None:
        self._items = [p for p in self._items if p.end_time > now]
        self._by_key = {p.key: p for p in self._items}
        self._last_in_lane = {l: p for l, p in self._last_in_lane.items() if p.end_time > now}


# --------------------------------------------------------------------------
# Vertical text
# --------------------------------------------------------------------------

DEFAULT_ROTATED = frozenset([
    "ー",  # ー  katakana prolonged sound mark
    "−",  # −  minus sign
    "‐",  # ‐  hyphen
    "〜",  # 〜  wave dash
    "～",  # ～  full-width tilde
    "＜",  # ＜
    "＞",  # ＞
    "（",  # （
    "）",  # ）
    "(", ")", "<", ">", "-", "~",
    "「",  # 「
    "」",  # 」
    "『",  # 『
    "』",  # 』
    "…",  # …
    "‥",  # ‥
    "＝",  # ＝
    "=",
])


def _extends_cluster(ch: str) -> bool:
    cp = ord(ch)
    return (unicodedata.combining(ch) != 0
            or unicodedata.category(ch) in ("Mn", "Me", "Mc")
            or cp == 0x200D                       # ZWJ
            or 0xFE00 <= cp <= 0xFE0F             # variation selectors
            or 0x1F3FB <= cp <= 0x1F3FF           # emoji skin tones
            or 0xFF9E <= cp <= 0xFF9F             # half-width (han)dakuten
            or 0xE0020 <= cp <= 0xE007F)          # tag characters


def grapheme_clusters(s: str) -> List[str]:
    """Simplified extended-grapheme-cluster split.

    Swift's `Character` implements full UAX #29; this approximation covers
    what the tests exercise (combining marks, ZWJ sequences, variation
    selectors, skin tones, regional-indicator pairs).
    """
    out: List[str] = []
    join_next = False
    for ch in s:
        cp = ord(ch)
        is_ri = 0x1F1E6 <= cp <= 0x1F1FF
        if out and (join_next or _extends_cluster(ch)):
            out[-1] += ch
        elif out and is_ri and len(out[-1]) == 1 and 0x1F1E6 <= ord(out[-1]) <= 0x1F1FF:
            out[-1] += ch
        else:
            out.append(ch)
        join_next = cp == 0x200D
    return out


def glyphs(s: str, rotated=DEFAULT_ROTATED) -> List[Tuple[str, bool]]:
    return [(g, g in rotated) for g in grapheme_clusters(s)]
