"""今日行程 · 地点汇总（V4.12.6）：对齐交付包 03-开发参考 samples.json 52 组样本（含逆序 / 重复复验）。"""
import json
import math
from pathlib import Path

import pytest

from app.family import itinerary as it

SAMPLES = Path(__file__).resolve().parent / "fixtures" / "itinerary_samples_v4_12_6.json"


@pytest.fixture(scope="module")
def samples() -> dict:
    return {s["id"]: s for s in json.loads(SAMPLES.read_text())}


_M_PER_DEG = math.pi * it.EARTH_RADIUS_M / 180.0   # 与 itinerary.distance_m 同一地球半径，避免边界样本往返漂移


def _m_to_deg(m: float) -> float:
    return m / _M_PER_DEG


def _rows_of(sample: dict) -> list:
    """交付包 rows → project 输入：保留 id / quality / link / breakBefore / siteID 等证据，
    坐标从局部米制换成经纬度（x → lng、y → lat，按 31°N 换算）。"""
    out = []
    for r in sample["rows"]:
        out.append({**r, "ts": r["at"],
                    "lat": 31.0 + _m_to_deg(r["y"]),
                    "lng": 121.0 + _m_to_deg(r["x"]) / math.cos(math.radians(31.0)),
                    "acc": 0.0})
    return out


def _result(sample: dict) -> dict:
    return it.project(_rows_of(sample), sample["ctx"])


IDS = ["F01", "F02", "F03", "F04", "F05", "F06", "F07", "F08", "F09", "F10", "F11", "F12",
       "F13", "F14", "F15", "F16", "F17", "F18", "F19", "F20", "F21", "F22", "F23", "F24",
       "F25", "F26", "F27", "F28",
       "A01", "A02", "A03", "A04", "A05", "A06", "A07", "A08", "A09", "A10", "A11", "A12",
       "A13", "A14", "A15", "A16", "A17", "A18", "A19", "A20", "A21", "A22", "A23", "A24"]


@pytest.mark.parametrize("fid", IDS)
def test_samples_match_reference(samples, fid):
    sample = samples[fid]
    got = _result(sample)
    e = sample["expect"]
    assert got["status"] == e["status"], fid
    summary = [{"kind": v["kind"], "name": v["name"], "durationMs": v["durationMs"]} for v in got["visits"]]
    assert summary == e["visits"], f"{fid} {summary}"
    if e.get("edgeCount") is not None:
        assert len(got["edges"]) == e["edgeCount"], fid
    if e.get("levels") is not None:
        assert [x["level"] for x in got["edges"]] == e["levels"], fid
    if e.get("breaks") is not None:
        assert got["breaks"] == e["breaks"], fid
    # 逆序 + 重复输入复验（交付包 main.swift 同口径）
    shuffled = list(reversed(_rows_of(sample))) + _rows_of(sample)
    assert it.project(shuffled, sample["ctx"]) == got, f"{fid} 乱序/重复不一致"


def test_visit_invariants(samples):
    for fid in IDS:
        got = _result(samples[fid])
        if got["status"] != "ok":
            assert got["latestPointID"] is None and not got["visits"] and not got["edges"], fid
            continue
        assert got["latestPointID"] is not None, fid
        for v in got["visits"]:
            assert v["durationMs"] >= it.STAY_MS and v["end"] - v["start"] == v["durationMs"], fid
            assert v["name"] and v["end"] <= samples[fid]["ctx"]["now"], fid
            assert v["lat"] and v["lng"], fid
        for a, b in zip(got["visits"], got["visits"][1:]):
            assert a["start"] >= b["end"], f"{fid} 行程行重叠"


def test_a01_covers_screenshot_range(samples):
    got = _result(samples["A01"])
    rows = sorted(samples["A01"]["rows"], key=lambda r: r["at"])
    assert got["visits"][0]["start"] == rows[0]["at"] and got["visits"][0]["end"] == rows[-1]["at"]


def test_a05_pending_outside_no_spike_no_extra_duration(samples):
    """A05：越界尚未确认时不提前延时、不绘制尖刺（交付包 main.swift 同口径）。"""
    sample = samples["A05"]
    rows = _rows_of(sample)
    pending = it.project(rows[:-1], sample["ctx"])
    assert pending["edges"] == []
    assert pending["visits"][0]["durationMs"] == 600_000


def test_scope_and_midnight(samples):
    assert _result(samples["F23"])["latestPointID"] == "p0"
    assert _result(samples["F17"])["latestPointID"] == "p1"


def test_invalid_rules_and_status():
    ctx = {"familyId": "f", "subjectId": "s", "canView": True, "positionAvailable": True, "now": 1_798_106_400_000}
    assert it.project([], ctx, {"insideM": 200, "outsideM": 100})["status"] == "invalid"
    assert it.project([], ctx, {"stayMs": 0})["status"] == "invalid"
    assert it.project([], {**ctx, "now": 0})["status"] == "invalid"
    assert it.project([], {**ctx, "canView": False})["status"] == "denied"
    assert it.project([], {**ctx, "positionAvailable": False})["status"] == "unavailable"


def test_f02_activity_edges_have_level_and_coordinates(samples):
    got = _result(samples["F02"])
    assert got["visits"][0]["kind"] == "activity"
    for e in got["edges"]:
        assert e["level"] in (1, 2, 3) and e["fromTs"] < e["toTs"]
        assert e["fromLat"] != e["toLat"] or e["fromLng"] != e["toLng"]
