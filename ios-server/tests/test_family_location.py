"""位置上报：入库规则、最新位置、围栏动态、当日上限、乱序点。"""
import json

import pytest

from app.errors import CODE_BUSINESS_INVALID, FamilyError
from app.family import location
from app.family.timeutil import bjt_day_start_ms, now_ms
from tests.family_helpers import HOME, call, family_with_parent, grant, sign_in

DAY_START = bjt_day_start_ms(1_764_300_000_000)   # 任取一天：北京时间当天 0 点
NOW = DAY_START + 12 * 3_600_000                # 当天中午（毫秒）
T0 = DAY_START + 8 * 3_600_000                  # 当天 08:00


def _p(lat, ts, lng=121.47):
    return {"lat": lat, "lng": lng, "acc": 10, "ts": ts}


async def _events(db):
    return await db.all("SELECT * FROM events ORDER BY id")


async def _loc(db, user_id):
    return await db.one("SELECT * FROM member_location WHERE user_id = ?", (user_id,))


async def test_report_requires_parent_role(db):
    owner, parent, fid = await family_with_parent(db)
    with pytest.raises(FamilyError) as ei:
        await location.report_points(db, owner, {"points": [_p(31.23, T0)]}, NOW)
    assert ei.value.code == CODE_BUSINESS_INVALID
    with pytest.raises(FamilyError) as ei:
        await location.report_points(db, parent, {"points": "x"}, NOW)
    assert ei.value.code == CODE_BUSINESS_INVALID


async def test_first_report_records_state_without_events(db):
    owner, parent, fid = await family_with_parent(db)
    r = await location.report_points(db, parent, {"points": [_p(31.2301, T0)]}, NOW)
    assert r == {"accepted": 1, "changes": []}
    loc = await _loc(db, parent)
    assert (loc["lat"], loc["ts"], loc["accuracy"]) == (31.2301, T0, 10)
    assert (loc["inside_place_ids"], loc["pending_place_ids"], loc["home_since_at"]) == ("[1]", "[]", T0)
    assert await _events(db) == []


async def test_arrive_and_leave_produce_events(db):
    owner, parent, fid = await family_with_parent(db)
    await location.report_points(db, parent, {"points": [_p(31.2330, T0)]}, NOW)  # 首个点在家外
    r = await location.report_points(db, parent, {"points": [_p(31.2301, T0 + 60_000)]}, NOW)
    assert r["changes"] == []  # 第一个在内的点：待确认
    assert json.loads((await _loc(db, parent))["pending_place_ids"]) == [1]
    r = await location.report_points(db, parent, {"points": [_p(31.2301, T0 + 120_000)]}, NOW)
    assert r["changes"] == [{"placeId": 1, "action": "in", "placeName": "家", "isHome": True,
                             "ts": T0 + 120_000}]
    assert (await _loc(db, parent))["home_since_at"] == T0 + 120_000
    await location.report_points(db, parent, {"points": [_p(31.2320, T0 + 180_000)]}, NOW)  # 回差带内
    assert json.loads((await _loc(db, parent))["inside_place_ids"]) == [1]
    r = await location.report_points(db, parent, {"points": [_p(31.2330, T0 + 240_000)]}, NOW)
    assert [c["action"] for c in r["changes"]] == ["out"]
    assert (await _loc(db, parent))["home_since_at"] == 0
    events = await _events(db)
    assert [(e["actor_id"], e["subject_id"], e["type"], json.loads(e["payload"])) for e in events] == [
        (parent, parent, "place", {"placeId": 1, "placeName": "家", "action": "in", "isHome": True}),
        (parent, parent, "place", {"placeId": 1, "placeName": "家", "action": "out", "isHome": True})]
    assert [e["created_at"] for e in events] == [T0 + 120_000, T0 + 240_000]


async def test_batch_is_time_ordered_and_old_points_do_not_replay(db):
    """一批多个点按时间顺序判定；早于最新位置的点只入库、不回放状态；同一时刻只存一条。"""
    owner, parent, fid = await family_with_parent(db)
    r = await location.report_points(
        db, parent, {"points": [_p(31.2301, T0 + 120_000), _p(31.2301, T0)]}, NOW)
    assert r == {"accepted": 2, "changes": []}  # 首点在内只记状态；第二个点保持在内
    r = await location.report_points(db, parent, {"points": [_p(31.2330, T0 + 60_000)]}, NOW)
    assert r == {"accepted": 1, "changes": []}
    assert json.loads((await _loc(db, parent))["inside_place_ids"]) == [1]
    r = await location.report_points(db, parent, {"points": [_p(31.2301, T0 + 120_000)]}, NOW)
    assert r["accepted"] == 0


async def test_points_outside_today_or_invalid_are_dropped(db):
    owner, parent, fid = await family_with_parent(db)
    pts = [_p(31.2301, DAY_START - 1),                        # 昨天的一点
           _p(95, T0), _p("x", T0), {"lat": 31.23, "lng": 121.47},   # 字段不合法
           _p(31.2301, NOW + location.FUTURE_TOLERANCE_MS + 1),     # 过于超前
           _p(31.2301, T0)]
    r = await location.report_points(db, parent, {"points": pts}, NOW)
    assert r["accepted"] == 1
    assert await db.one("SELECT COUNT(*) AS n FROM location_points WHERE user_id = ?", (parent,)) == {"n": 1}
    with pytest.raises(FamilyError) as ei:
        await location.report_points(db, parent, {"points": [_p(31.2301, T0)] * 501}, NOW)
    assert ei.value.code == CODE_BUSINESS_INVALID


async def test_report_state_is_read_inside_the_transaction(db, monkeypatch):
    """围栏状态读取必须在事务里：一次上报的读-判-写原子，并发上报不会双发「到达」。"""
    owner, parent, fid = await family_with_parent(db)
    flags = []
    real_one = db.one

    async def traced(sql, params=()):
        if "FROM member_location" in sql:  # 只盯状态行的那次读取
            flags.append(db._tx_owner is not None)
        return await real_one(sql, params)

    monkeypatch.setattr(db, "one", traced)
    await location.report_points(db, parent, {"points": [_p(31.2301, T0)]}, NOW)
    assert flags == [True]


async def test_report_ignores_a_deleted_place_in_stored_state(db):
    """历史状态里已被删除的地点 id：不上报前直接丢弃——不产生事件、不再存进状态，真实地点照常判定。"""
    owner, parent, fid = await family_with_parent(db)
    await db.execute(
        "INSERT INTO member_location (user_id, lat, lng, accuracy, ts, inside_place_ids, "
        "pending_place_ids, home_since_at, inactivity_triggered_at) "
        "VALUES (?, 31.23, 121.47, 5, ?, '[1, 999]', '[998]', ?, 0)", (parent, T0, T0))
    r = await location.report_points(db, parent, {"points": [_p(31.2301, T0 + 60_000)]}, NOW)
    assert r["changes"] == []  # 死 id 不产生「离开」，真实地点保持在内也无新事件
    assert await _events(db) == []
    loc = await _loc(db, parent)
    assert json.loads(loc["inside_place_ids"]) == [1]  # 死 id 从状态里消失
    assert json.loads(loc["pending_place_ids"]) == []
    r = await location.report_points(db, parent, {"points": [_p(31.2330, T0 + 120_000)]}, NOW)
    assert [c["action"] for c in r["changes"]] == ["out"]  # 真实地点的围栏照常工作


async def test_daily_cap(db):
    owner, parent, fid = await family_with_parent(db)
    async with db.transaction():
        for i in range(location.MAX_POINTS_PER_DAY - 1):
            await db.execute("INSERT INTO location_points (user_id, ts, lat, lng, accuracy) "
                             "VALUES (?, ?, 31.23, 121.47, 5)", (parent, T0 + i))
    r = await location.report_points(
        db, parent, {"points": [_p(31.2301, T0 + 10_000), _p(31.2301, T0 + 20_000)]}, NOW)
    assert r["accepted"] == 1
    assert (await db.one("SELECT COUNT(*) AS n FROM location_points WHERE user_id = ?",
                         (parent,)))["n"] == location.MAX_POINTS_PER_DAY


def test_report_over_http(family_app):
    client, app = family_app
    owner_token, _ = sign_in(client, app, sub="owner", name={"givenName": "小明"})
    code = call(client, "/api/v1/family/create", {"role": "child", "home": HOME},
                token=owner_token).json()["result"]["family"]["inviteCode"]
    parent_token, _ = sign_in(client, app, sub="parent", name={"givenName": "妈妈"})
    grant(client, parent_token)
    call(client, "/api/v1/family/join", {"code": code, "role": "parent"}, token=parent_token)
    ts = now_ms()  # 永远在「北京时间今天」且不晚于服务器 +5 分钟，套件何时跑都不受影响
    r = call(client, "/api/v1/location/report",
             {"points": [{"lat": 31.2301, "lng": 121.47, "acc": 8, "ts": ts}]}, token=parent_token)
    assert r.json() == {"ok": True, "code": 0, "message": "", "result": {"accepted": 1}}
    assert call(client, "/api/v1/location/report", {"points": []}, token=owner_token).json()["code"] == 9028
    snap = call(client, "/api/v1/family/bootstrap", token=owner_token).json()["result"]["snapshot"]
    assert snap["members"][1]["latest"]["insidePlaceIds"] == [1]


# ---- 停留记录（测试反馈 12.22 row=25：出围栏后停留 ≥10 分钟合并为一条） ----

def _pts(spec):
    """spec: [(minutes_offset, lat, lng)] → points"""
    return [{"ts": 1_700_000_000_000 + m * 60_000, "lat": la, "lng": lo, "acc": 10.0}
            for m, la, lo in spec]


def test_detect_stops_merges_slow_points_outside_fence():
    # 0–14 分钟在同一处（每 2 分钟一点）→ 1 条停留；之后 20/22 分钟在 2km 外 → 时长不足不算
    pts = _pts([(0, 30.0, 120.0), (2, 30.0001, 120.0), (4, 30.0, 120.0001),
                (6, 30.0002, 120.0), (8, 30.0, 120.0), (10, 30.0001, 120.0001),
                (12, 30.0, 120.0), (14, 30.0001, 120.0),
                (20, 30.02, 120.0), (22, 30.0201, 120.0)])
    stops = location.detect_stops(pts)
    assert len(stops) == 1
    s = stops[0]
    assert s["pointCount"] == 8
    assert s["leaveAt"] - s["arriveAt"] == 14 * 60_000
    assert abs(s["lat"] - 30.0) < 1e-3


def test_detect_stops_skips_points_inside_fence():
    pts = _pts([(0, 30.0, 120.0), (5, 30.0, 120.0), (10, 30.0, 120.0), (15, 30.0, 120.0)])
    # 前两点在围栏内：停留从第 3 点起算，10→15 分钟不足 → 无停留
    flags = [True, True, False, False]
    assert location.detect_stops(pts, flags) == []
    # 全部在围栏内 → 无停留
    assert location.detect_stops(pts, [True] * 4) == []


def test_detect_stops_breaks_on_drift():
    # 0–9 分钟一处，10 分钟跳到 300m 外再停到 25 分钟 → 两条停留都不满足 10 分钟
    pts = _pts([(0, 30.0, 120.0), (3, 30.0, 120.0), (6, 30.0, 120.0), (9, 30.0, 120.0),
                (10, 30.003, 120.0), (15, 30.003, 120.0), (20, 30.003, 120.0), (25, 30.003, 120.0)])
    stops = location.detect_stops(pts)
    # 第二段 10→25 = 15 分钟满足
    assert len(stops) == 1
    assert stops[0]["pointCount"] == 4
    assert stops[0]["arriveAt"] - 1_700_000_000_000 == 10 * 60_000




# ---- 停留记录（测试反馈 12.22 row=25：出围栏后停留 ≥10 分钟合并为一条） ----

def _pts(spec):
    """spec: [(minutes_offset, lat, lng)] → points"""
    return [{"ts": 1_700_000_000_000 + m * 60_000, "lat": la, "lng": lo, "acc": 10.0}
            for m, la, lo in spec]


def test_detect_stops_merges_slow_points_outside_fence():
    # 0–14 分钟在同一处（每 2 分钟一点）→ 1 条停留；之后 20/22 分钟在 2km 外 → 时长不足不算
    pts = _pts([(0, 30.0, 120.0), (2, 30.0001, 120.0), (4, 30.0, 120.0001),
                (6, 30.0002, 120.0), (8, 30.0, 120.0), (10, 30.0001, 120.0001),
                (12, 30.0, 120.0), (14, 30.0001, 120.0),
                (20, 30.02, 120.0), (22, 30.0201, 120.0)])
    stops = location.detect_stops(pts)
    assert len(stops) == 1
    s = stops[0]
    assert s["pointCount"] == 8
    assert s["leaveAt"] - s["arriveAt"] == 14 * 60_000
    assert abs(s["lat"] - 30.0) < 1e-3


def test_detect_stops_skips_points_inside_fence():
    pts = _pts([(0, 30.0, 120.0), (5, 30.0, 120.0), (10, 30.0, 120.0), (15, 30.0, 120.0)])
    # 前两点在围栏内：停留从第 3 点起算，10→15 分钟不足 → 无停留
    flags = [True, True, False, False]
    assert location.detect_stops(pts, flags) == []
    # 全部在围栏内 → 无停留
    assert location.detect_stops(pts, [True] * 4) == []


def test_detect_stops_breaks_on_drift():
    # 0–9 分钟一处，10 分钟跳到 300m 外再停到 25 分钟 → 两条停留都不满足 10 分钟
    pts = _pts([(0, 30.0, 120.0), (3, 30.0, 120.0), (6, 30.0, 120.0), (9, 30.0, 120.0),
                (10, 30.003, 120.0), (15, 30.003, 120.0), (20, 30.003, 120.0), (25, 30.003, 120.0)])
    stops = location.detect_stops(pts)
    # 第二段 10→25 = 15 分钟满足
    assert len(stops) == 1
    assert stops[0]["pointCount"] == 4
    assert stops[0]["arriveAt"] - 1_700_000_000_000 == 10 * 60_000


