"""pytest for stream_ref.py. Same scenarios / numbers as StreamLayoutTests.swift."""

import pytest

from stream_ref import StreamLayoutConfig, StreamLayoutEngine, glyphs, DEFAULT_ROTATED


def engine(columns=10):
    c = StreamLayoutConfig(screen_height=800.0)
    c.column_count = columns
    return StreamLayoutEngine(c)


def test_placement_kinematics():
    p = engine().place("a", 100.0, 2.0)
    assert p.lane == 0
    assert p.speed == pytest.approx(180.0)
    assert p.end_time == pytest.approx(7.0)
    assert p.top_edge(2.0) == pytest.approx(0.0)
    assert p.top_edge(3.0) == pytest.approx(180.0)
    assert p.top_edge(p.end_time) == pytest.approx(900.0)       # screenHeight + height
    assert p.bottom_edge(p.end_time) == pytest.approx(800.0)    # bottom edge leaves the screen


def test_two_close_comments_use_different_lanes():
    e = engine()
    assert e.place("a", 100.0, 0.0).lane == 0
    assert e.place("b", 100.0, 0.1).lane == 1


def test_lane_reused_once_previous_moved_up():
    e = engine()
    assert e.place("a", 100.0, 0.0).lane == 0
    # a.bottom(0.6) = 108 - 100 = 8 < gap 12  -> still blocked
    assert e.place("b", 100.0, 0.6).lane == 1
    # a.bottom(0.7) = 126 - 100 = 26 >= 12    -> lane 0 again
    assert e.place("c", 100.0, 0.7).lane == 0


def test_fast_long_comment_does_not_catch_up():
    e = engine()
    a = e.place("a", 50.0, 0.0)                 # speed 170
    assert a.lane == 0 and a.speed == pytest.approx(170.0)
    # At t=1 a.bottom = 120 (free at entry), but b (speed 280) would reach
    # 1120 at t=5 while a.bottom is only 800 -> overlap -> lane 0 refused.
    b = e.place("b", 600.0, 1.0)
    assert b.speed == pytest.approx(280.0)
    assert b.lane == 1
    # A same-speed comment at the same instant fits lane 0.
    assert e.place("c", 50.0, 1.0).lane == 0


def test_all_lanes_busy_picks_earliest_freeing_lane():
    e = engine(columns=3)
    assert e.place("a", 100.0, 0.0).lane == 0
    assert e.place("b", 100.0, 0.1).lane == 1
    assert e.place("c", 100.0, 0.2).lane == 2
    assert e.place("d", 100.0, 0.7).lane == 0      # lane 0 free again, ends 5.7
    # t=0.72: lane0 (d) just started, lane1 b.bottom = 11.6 < 12, lane2 c.bottom < 0.
    # Ends: lane0 5.7, lane1 5.1, lane2 5.2 -> lane 1.
    assert e.place("e", 100.0, 0.72).lane == 1
    # tie on end time -> lowest lane
    e2 = engine(columns=2)
    e2.place("a", 100.0, 0.0)
    e2.place("b", 100.0, 0.0)
    assert e2.place("c", 100.0, 0.0).lane == 0


def test_place_same_key_twice_is_idempotent():
    # Regression: the Unity version re-created finished comments every frame.
    e = engine()
    p1 = e.place("id@1.0", 100.0, 1.0)
    p2 = e.place("id@1.0", 300.0, 1.5)
    assert p1 == p2
    assert len(e.active) == 1
    assert e.place("other@1.5", 100.0, 1.5).lane == 1
    assert len(e.active) == 2


def test_prune():
    e = engine()
    e.place("a", 100.0, 0.0)       # ends 5.0
    e.place("b", 100.0, 1.0)       # ends 6.0
    e.prune(4.999)
    assert [p.key for p in e.active] == ["a", "b"]
    e.prune(5.0)                    # endTime <= now is removed
    assert [p.key for p in e.active] == ["b"]
    e.prune(100.0)
    assert e.active == []
    assert e.place("c", 100.0, 100.0).lane == 0


def test_degenerate_config():
    c = StreamLayoutConfig(screen_height=800.0)
    c.column_count = 0
    e = StreamLayoutEngine(c)
    assert e.place("a", 100.0, 0.0).lane == 0
    assert e.place("b", 100.0, 0.0).lane == 0
    assert e.place("c", -5.0, 0.0).height == 0.0


def test_vertical_text():
    g = glyphs("ラーメン〜(笑)")
    assert [x[0] for x in g] == ["ラ", "ー", "メ", "ン", "〜", "(", "笑", ")"]
    assert [x[1] for x in g] == [False, True, False, False, True, True, False, True]


def test_vertical_text_grapheme_clusters():
    family = "\U0001F468‍\U0001F469‍\U0001F467"
    s = "w" + family + "が" + "\U0001F44D\U0001F3FD" + "…"
    g = glyphs(s)
    assert [x[0] for x in g] == ["w", family, "が", "\U0001F44D\U0001F3FD", "…"]
    assert [x[1] for x in g] == [False, False, False, False, True]
    assert glyphs("") == []
    assert glyphs("a-b", rotated=frozenset()) == [("a", False), ("-", False), ("b", False)]
    assert len(DEFAULT_ROTATED) == 23
