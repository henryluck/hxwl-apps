"""今日轨迹投影（V4.12.3 → V4.12.5 停留 10 分钟）：对齐交付包 samples.json 28 场景 + 真实坐标（无 motion）推断路径。"""
import json
import math
from pathlib import Path

import pytest

from app.family import trajectory as tj

SAMPLES = Path(__file__).resolve().parent / "fixtures" / "trajectory_samples_v4_12_5.json"
BASE = 1_798_106_400_000   # 2026-12-24 18:00 北京时间，与交付包 ctx.now 一致


@pytest.fixture(scope="module")
def samples() -> dict:
    return {s["id"]: s for s in json.loads(SAMPLES.read_text())}


def _m_to_deg(m: float) -> float:
    return m / 111_320.0


def _rows_of(sample: dict) -> list:
    """交付包 rows → project 输入：保留 id / quality / link / breakBefore（A 形态），
    坐标从局部米制换成经纬度。"""
    out = []
    for r in sample["rows"]:
        out.append({**r, "ts": r["at"],
                    "lat": 31.0 + _m_to_deg(r["y"]),
                    "lng": 121.0 + _m_to_deg(r["x"]) / math.cos(math.radians(31.0)),
                    "acc": 0.0})
    return out


def _result(sample: dict) -> dict:
    return tj.project(_rows_of(sample), sample["ctx"]["now"],
                      scope=(sample["ctx"]["familyId"], sample["ctx"]["subjectId"]))


def _levels(sample: dict) -> list:
    return [s["level"] for s in _result(sample)["strokes"]]


# ---- 交付包 28 场景：分段类型 / 边数 / 断开数逐条对齐 ----

@pytest.mark.parametrize("fid", ["F01", "F02", "F03", "F04", "F05", "F06", "F07", "F08",
                                 "F09", "F10", "F11", "F12", "F13", "F14", "F15", "F17",
                                 "F19", "F20", "F21", "F22", "F23", "F24", "F25", "F26",
                                 "F27", "F28"])
def test_samples_match_reference(samples, fid):
    s = samples[fid]
    r = _result(s)
    assert r["status"] == "ok", fid
    assert [x["kind"] for x in r["sections"]] == s["expect"]["kinds"], fid
    assert len(r["strokes"]) == s["expect"]["edgeCount"], fid
    # 不丢点：各段 pointCount 之和 ≥ 有效点数（过渡点可被相邻两段共用，故 ≥）
    assert sum(sec["pointCount"] for sec in r["sections"]) >= len(r["points"]), fid
    assert len(r["points"]) >= 1


def test_f01_home_stay_85_minutes(samples):
    r = _result(samples["F01"])
    assert len(r["points"]) == 16
    assert [s["durationMs"] for s in r["sections"]] == [5_100_000]
    assert r["strokes"] == []


def test_f02_levels_first_light_second_dark_third_fixed(samples):
    assert _levels(samples["F02"]) == [1] * 8 + [2] * 8 + [3] * 24


def test_f03_levels(samples):
    assert _levels(samples["F03"]) == [1, 2, 3, 3]


def test_f05_home_shop_home(samples):
    assert [s["durationMs"] for s in _result(samples["F05"])["sections"]] == \
        [900_000, 600_000, 3_600_000, 600_000, 900_000]


def test_f06_single_drift_rejected(samples):
    assert _result(samples["F06"])["rejected"] == 1


def test_f07_same_place_gap_two_stays(samples):
    r = _result(samples["F07"])
    assert [s["durationMs"] for s in r["sections"]] == [900_000, 900_000]
    assert r["breaks"][0]["reason"] == "gap"


@pytest.mark.parametrize("fid,reason", [("F09", "outsideAnchor"), ("F12", "gap"),
                                        ("F13", "interrupted"), ("F14", "unconfirmed"),
                                        ("F21", "unconfirmed")])
def test_break_reasons(samples, fid, reason):
    assert _result(samples[fid])["breaks"][0]["reason"] == reason


def test_f17_cross_midnight_only_today(samples):
    r = _result(samples["F17"])
    # p0 是昨日、p1 是今日：只保留今日的 p1
    assert len(r["points"]) == 1


def test_f18_denied_has_no_points(samples):
    s = samples["F18"]
    r = tj.project(_rows_of(s), s["ctx"]["now"], can_view=False)
    assert r["status"] == "denied" and r["points"] == []


def test_f16_empty(samples):
    assert tj.project([], samples["F16"]["ctx"]["now"])["status"] == "empty"


def test_f20_zero_length_edges(samples):
    assert len(_result(samples["F20"])["points"]) == 4


def test_f24_same_ts_conflict_rejected(samples):
    assert _result(samples["F24"])["rejected"] == 2


def test_f25_levels(samples):
    assert _levels(samples["F25"]) == [1, 2]


def test_f26_supermarket_two_hours(samples):
    assert [s["durationMs"] for s in _result(samples["F26"])["sections"]] == [7_200_000]


def test_f27_levels(samples):
    assert _levels(samples["F27"]) == [1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3]


def test_f28_short_leave(samples):
    assert [s["durationMs"] for s in _result(samples["F28"])["sections"]] == [900_000, 240_000, 900_000]


# ---- 无 motion（旧客户端 / 坐标推断）路径 ----

def test_no_motion_large_displacement_is_moving():
    rows = [{"ts": BASE - 600_000, "lat": 31.0, "lng": 121.0, "acc": 10},
            {"ts": BASE - 540_000, "lat": 31.0 + _m_to_deg(55), "lng": 121.0, "acc": 10},
            {"ts": BASE - 480_000, "lat": 31.0 + _m_to_deg(110), "lng": 121.0, "acc": 10}]
    r = tj.project(rows, BASE)
    assert [s["kind"] for s in r["sections"]] == ["move"] and len(r["strokes"]) == 2


def test_no_motion_small_displacement_is_quiet():
    rows = [{"ts": BASE - 1_800_000, "lat": 31.0, "lng": 121.0, "acc": 10},
            {"ts": BASE - 1_200_000, "lat": 31.0 + _m_to_deg(5), "lng": 121.0, "acc": 10},
            {"ts": BASE - 600_000, "lat": 31.0, "lng": 121.0, "acc": 10}]
    r = tj.project(rows, BASE)
    assert [s["kind"] for s in r["sections"]] == ["stay"]
    assert r["sections"][0]["durationMs"] == 1_200_000


def test_no_motion_medium_displacement_without_evidence_is_unconfirmed():
    # 位移 ≈ 12 m、精度 10：既不 ≥ 25 m 也不 ≤ 精度 → unknown → unconfirmed 断开，不猜
    rows = [{"ts": BASE - 600_000, "lat": 31.0, "lng": 121.0, "acc": 10},
            {"ts": BASE - 300_000, "lat": 31.0 + _m_to_deg(12), "lng": 121.0, "acc": 10}]
    r = tj.project(rows, BASE)
    assert r["breaks"][0]["reason"] == "unconfirmed" and r["strokes"] == []


def test_invalid_now_raises():
    with pytest.raises(ValueError):
        tj.project([], "not-int")


def test_stays_derived_from_sections():
    rows = [{"ts": BASE - 2_000_000, "lat": 31.0, "lng": 121.0, "acc": 5, "motion": "quiet"},
            {"ts": BASE - 1_000_000, "lat": 31.0001, "lng": 121.0, "acc": 5, "motion": "quiet"}]
    s = tj.stays(tj.project(rows, BASE))[0]
    assert (s["arriveAt"], s["leaveAt"], s["pointCount"]) == (BASE - 2_000_000, BASE - 1_000_000, 2)


def test_exactly_thirty_minutes_stays_connected():
    rows = [{"ts": BASE - 3_600_000, "lat": 31.0, "lng": 121.0, "acc": 5, "motion": "moving"},
            {"ts": BASE - 1_800_000, "lat": 31.0 + _m_to_deg(30), "lng": 121.0, "acc": 5,
             "motion": "moving"}]
    r = tj.project(rows, BASE)
    assert r["breaks"] == [] and len(r["strokes"]) == 1


def test_radius_boundary_30m_in_31m_out():
    common = {"acc": 0, "motion": "quiet"}

    def run(third_dy_m):
        return tj.project([
            {"ts": BASE - 1_800_000, "lat": 31.0, "lng": 121.0, **common},
            {"ts": BASE - 1_200_000, "lat": 31.0 + _m_to_deg(10), "lng": 121.0, **common},
            {"ts": BASE - 600_000, "lat": 31.0 + _m_to_deg(third_dy_m), "lng": 121.0, **common},
        ], BASE)

    assert len(run(30.0)["sections"]) == 1
    r = run(31.0)
    assert len(r["sections"]) == 2 and r["breaks"][0]["reason"] == "outsideAnchor"


def test_stroke_carries_coordinates_for_map():
    rows = [{"ts": BASE - 600_000, "lat": 31.0, "lng": 121.0, "acc": 5, "motion": "moving"},
            {"ts": BASE - 540_000, "lat": 31.0003, "lng": 121.0, "acc": 5, "motion": "moving"}]
    s = tj.project(rows, BASE)["strokes"][0]
    assert s["fromLat"] == 31.0 and s["toLat"] == 31.0003
    assert s["stroke"] == "#B09ADE" and s["width"] == 3


# ---- 生产真机数据回归（row 30：静止用户被切成大量同秒「位置记录」） ----

# 2026-12-26 生产库 user 6 在 15:42 的真实点：静止在家，精度 42~77 m，坐标在 ~60 m 范围漂
_INDOOR_JITTER = [
    # (ts 偏移 ms, lat, lng, acc)
    (0,      34.205141, 117.215691, 73),
    (7_000,  34.204907, 117.215803, 52),
    (12_000, 34.205164, 117.215778, 77),
    (30_000, 34.204855, 117.215824, 49),
    (42_000, 34.204610, 117.216010, 48),
    (49_000, 34.205025, 117.215885, 42),
    (64_000, 34.205110, 117.215760, 55),
]


def test_indoor_gps_jitter_stays_one_section_not_same_second_duplicates():
    """精度 42~77 m 的静止点每对位移 15~30 m：不能各自成段（曾出现 15:42–15:42 ×3）。"""
    start = BASE - 3_600_000
    rows = [{"ts": start + dt, "lat": la, "lng": ln, "acc": acc} for dt, la, ln, acc in _INDOOR_JITTER]
    r = tj.project(rows, start + 70_000)
    assert r["breaks"] == [], r["breaks"]
    assert [s["kind"] for s in r["sections"]] == ["observation"]
    assert r["sections"][0]["pointCount"] == len(_INDOOR_JITTER)


def test_radius_tolerance_is_bounded_by_accuracy_not_unbounded():
    """容差只放宽到定位误差量级：精度 10 m 时 45 m（> 30+10）仍 outsideAnchor 断开，
    不会把真正的离开停留点吞进同一段。"""
    rows = [{"ts": BASE - 600_000, "lat": 31.0, "lng": 121.0, "acc": 10, "motion": "quiet"},
            {"ts": BASE - 540_000, "lat": 31.0 + _m_to_deg(45), "lng": 121.0, "acc": 10,
             "motion": "quiet"}]
    r = tj.project(rows, BASE)
    assert r["breaks"] and r["breaks"][0]["reason"] == "outsideAnchor"


def test_link_form_radius_stays_strict_30m_regardless_of_accuracy():
    """A 形态（带 link）不受精度容差影响：31 m + acc 50 仍断开，与交付包口径一致。"""
    rows = [{"id": "p1", "ts": BASE - 600_000, "lat": 31.0, "lng": 121.0, "acc": 50,
             "quality": "ok"},
            {"id": "p2", "ts": BASE - 540_000, "lat": 31.0 + _m_to_deg(31), "lng": 121.0, "acc": 50,
             "quality": "ok", "link": {"from": "p1", "kind": "quiet"}}]
    r = tj.project(rows, BASE)
    assert r["breaks"] and r["breaks"][0]["reason"] == "outsideAnchor"


# ---- motion 证据坐标校验（2026-12-26 生产回归：轨迹「太密」成毛线球） ----

def test_moving_motion_within_accuracy_is_treated_as_quiet():
    """两点都标 moving、但位移 28 m < 精度之和 60 m：这是精度 30 m 下的定位抖动。
    既不能画成移动边，也不能断开成 unconfirmed（会切碎轨迹）——按 quiet 归入同一段。"""
    rows = [{"ts": BASE - 600_000, "lat": 31.0, "lng": 121.0, "acc": 30, "motion": "moving"},
            {"ts": BASE - 590_000, "lat": 31.0 + _m_to_deg(28), "lng": 121.0, "acc": 30,
             "motion": "moving"}]
    r = tj.project(rows, BASE)
    assert r["breaks"] == [] and r["strokes"] == []
    assert [s["kind"] for s in r["sections"]] == ["observation"]


def test_moving_motion_beyond_accuracy_sum_stays_moving():
    """位移明显超过精度之和（出门 200 m，精度 20 m）：motion=moving 照常采信。"""
    rows = [{"ts": BASE - 600_000, "lat": 31.0, "lng": 121.0, "acc": 20, "motion": "moving"},
            {"ts": BASE - 540_000, "lat": 31.0 + _m_to_deg(200), "lng": 121.0, "acc": 20,
             "motion": "moving"}]
    r = tj.project(rows, BASE)
    assert r["breaks"] == [] and len(r["strokes"]) == 1


def test_quiet_motion_still_trusted_without_displacement_check():
    """quiet 误判代价低（不画线），仍直接采用：两 quiet 点不生成边、不因位移断开。"""
    rows = [{"ts": BASE - 600_000, "lat": 31.0, "lng": 121.0, "acc": 30, "motion": "quiet"},
            {"ts": BASE - 540_000, "lat": 31.0 + _m_to_deg(20), "lng": 121.0, "acc": 30,
             "motion": "quiet"}]
    r = tj.project(rows, BASE)
    assert r["breaks"] == [] and r["strokes"] == []


def test_coarse_accuracy_point_is_rejected():
    """acc 2000 m 的粗定位（WiFi/基站）不参与投影，计入 rejected。"""
    rows = [{"ts": BASE - 600_000, "lat": 31.0, "lng": 121.0, "acc": 10, "motion": "moving"},
            {"ts": BASE - 540_000, "lat": 31.0 + _m_to_deg(50), "lng": 121.0, "acc": 2000,
             "motion": "moving"},
            {"ts": BASE - 480_000, "lat": 31.0 + _m_to_deg(100), "lng": 121.0, "acc": 10,
             "motion": "moving"}]
    r = tj.project(rows, BASE)
    assert r["rejected"] == 1 and len(r["points"]) == 2


def test_production_jitter_run_draws_no_strokes():
    """生产库 user 6 的典型抖动序列：密集 moving 点、位移均小于精度之和 → 不出任何边。

    实测口径：间隔 < 10 秒的点对里 96 对标 moving，中位位移 28 m，而精度 p50 17~30 m、
    p90 52 m——位移落在定位误差量级内，不能证明真实移动。
    """
    base_lat, base_lng = 34.2051, 117.2158
    raw = [(0, 0, 0, 30), (7_000, 20, 15, 35), (13_000, -5, -25, 32),
           (20_000, -15, 10, 38), (27_000, 10, 30, 30), (35_000, -10, -15, 33)]
    start = BASE - 3_600_000
    rows = [{"ts": start + dt,
             "lat": base_lat + _m_to_deg(dy),
             "lng": base_lng + _m_to_deg(dx) / math.cos(math.radians(31.0)),
             "acc": acc, "motion": "moving"} for dt, dy, dx, acc in raw]
    r = tj.project(rows, start + 60_000)
    assert r["strokes"] == [], "抖动序列不得画出任何移动边"


# ---- 生产形态行程列表简化（12.28 表 row 61：出行中短暂停顿并入移动段，不再刷一串「位置记录」） ----

def test_production_move_with_brief_pause_merges_into_single_move():
    start = BASE - 3_600_000
    rows = [
        {"ts": start, "lat": 31.0, "lng": 121.0, "acc": 10, "motion": "moving"},
        {"ts": start + 30_000, "lat": 31.0 + _m_to_deg(200), "lng": 121.0, "acc": 10,
         "motion": "moving"},
        {"ts": start + 60_000, "lat": 31.0 + _m_to_deg(205), "lng": 121.0, "acc": 10,
         "motion": "quiet"},
        {"ts": start + 90_000, "lat": 31.0 + _m_to_deg(210), "lng": 121.0, "acc": 10,
         "motion": "quiet"},
        {"ts": start + 120_000, "lat": 31.0 + _m_to_deg(410), "lng": 121.0, "acc": 10,
         "motion": "moving"},
    ]
    r = tj.project(rows, start + 200_000)
    assert [s["kind"] for s in r["sections"]] == ["move"]
    assert (r["sections"][0]["start"], r["sections"][0]["end"]) == (start, start + 120_000)
    assert len(r["strokes"]) == 2


def test_production_stay_still_separates_moves():
    start = BASE - 3_600_000
    rows = [
        {"ts": start, "lat": 31.0, "lng": 121.0, "acc": 10, "motion": "moving"},
        {"ts": start + 30_000, "lat": 31.0 + _m_to_deg(200), "lng": 121.0, "acc": 10,
         "motion": "moving"},
        {"ts": start + 330_000, "lat": 31.0 + _m_to_deg(200), "lng": 121.0, "acc": 10,
         "motion": "quiet"},
        {"ts": start + 930_000, "lat": 31.0 + _m_to_deg(200), "lng": 121.0, "acc": 10,
         "motion": "quiet"},
        {"ts": start + 960_000, "lat": 31.0 + _m_to_deg(400), "lng": 121.0, "acc": 10,
         "motion": "moving"},
    ]
    r = tj.project(rows, start + 1_000_000)
    assert [s["kind"] for s in r["sections"]] == ["move", "stay", "move"]
