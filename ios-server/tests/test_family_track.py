"""今日轨迹：只看父母成员、只含当天、30 分钟分段、最新位置所在地点。"""
import pytest

from app.errors import CODE_BUSINESS_INVALID, FamilyError
from app.family import location
from app.family.timeutil import bjt_day_start_ms
from tests.family_helpers import HOME, call, family_with_parent, grant, sign_in

DAY_START = bjt_day_start_ms(1_764_300_000_000)
NOW = DAY_START + 12 * 3_600_000
T0 = DAY_START + 8 * 3_600_000


def _p(ts, lat=31.2301):
    return {"lat": lat, "lng": 121.47, "acc": 10, "ts": ts}


async def test_split_segments_on_thirty_minute_gap():
    pts = [{"ts": 0}, {"ts": 30 * 60_000}, {"ts": 3 * 3_600_000 + 1}, {"ts": 6 * 3_600_000}]
    # 间隔恰好 30 分钟并入同一段；一旦超过 30 分钟（哪怕 1 毫秒）即分段
    assert [len(s) for s in location.split_segments(pts)] == [2, 1, 1]
    assert location.split_segments([]) == []


async def test_track_only_for_parent_members(db):
    owner, parent, fid = await family_with_parent(db)
    for bad in (owner, 999):
        with pytest.raises(FamilyError) as ei:
            await location.track(db, owner, bad, NOW)
        assert ei.value.code == CODE_BUSINESS_INVALID
    assert await location.track(db, owner, parent, NOW) == {
        "latest": None, "points": [], "segments": [], "stops": [], "serverTime": NOW,
        "sections": [], "strokes": [], "breaks": [], "rejected": 0}


async def test_track_returns_today_points_and_segments(db):
    owner, parent, fid = await family_with_parent(db)
    await location.report_points(db, parent, {"points": [_p(DAY_START - 60_000)]}, DAY_START - 60_000)
    later = T0 + 60_000 + 31 * 60_000
    await location.report_points(db, parent, {"points": [_p(T0), _p(T0 + 60_000), _p(later)]}, NOW)
    r = await location.track(db, owner, parent, NOW)
    assert [p["ts"] for p in r["points"]] == [T0, T0 + 60_000, later]  # 昨天的点不在今日轨迹里
    assert [len(s) for s in r["segments"]] == [2, 1]
    assert r["segments"][0][0] == {"ts": T0, "lat": 31.2301, "lng": 121.47, "acc": 10}
    assert r["latest"]["ts"] == later and r["latest"]["placeName"] == "家"
    assert r["serverTime"] == NOW


def test_track_over_http(family_app):
    client, app = family_app
    owner_token, _ = sign_in(client, app, sub="owner", name={"givenName": "小明"})
    code = call(client, "/api/v1/family/create", {"role": "child", "home": HOME},
                token=owner_token).json()["result"]["family"]["inviteCode"]
    parent_token, parent_id = sign_in(client, app, sub="parent", name={"givenName": "妈妈"})
    grant(client, parent_token)
    call(client, "/api/v1/family/join", {"code": code, "role": "parent"}, token=parent_token)
    assert call(client, "/api/v1/location/track", {"userId": parent_id},
                token=owner_token).json()["code"] == 9020  # 查看轨迹需要订阅
    grant(client, owner_token)
    r = call(client, "/api/v1/location/track", {"userId": parent_id}, token=owner_token).json()
    assert r["ok"] is True and r["result"]["points"] == [] and r["result"]["latest"] is None


async def test_track_returns_v4123_projection(db):
    """V4.12.3：track 返回 sections / strokes / breaks，与 points 同源；stops 由 stay 段派生。"""
    owner, parent, fid = await family_with_parent(db)
    # 在家停留 16 分钟（4 点，每 ~5 分钟一点，motion=quiet）→ 1 段 stay、0 条边
    pts = [{"lat": 31.2301, "lng": 121.47, "acc": 8, "ts": T0 + i * 5 * 60_000, "motion": "quiet"}
           for i in range(4)]
    await location.report_points(db, parent, {"points": pts}, NOW)
    r = await location.track(db, owner, parent, NOW)
    assert [s["kind"] for s in r["sections"]] == ["stay"]
    assert r["sections"][0]["durationMs"] == 15 * 60_000
    assert r["strokes"] == [] and r["breaks"] == []
    assert r["stops"][0]["arriveAt"] == T0 and r["stops"][0]["pointCount"] == 4
    assert [p["ts"] for p in r["points"]] == [p["ts"] for p in pts]


async def test_report_stores_motion_and_track_prefers_it(db):
    """report 的 motion 落库；track 用 motion 判相邻关系（小位移 + motion=moving 仍是 move）。"""
    owner, parent, fid = await family_with_parent(db)
    # 位移仅 ~5 m，但 motion=moving → move 段 + 2 条边（坐标推断会判 quiet，motion 优先）
    pts = [{"lat": 31.2301 + i * 0.00005, "lng": 121.47, "acc": 8, "ts": T0 + i * 60_000,
            "motion": "moving"} for i in range(3)]
    await location.report_points(db, parent, {"points": pts}, NOW)
    r = await location.track(db, owner, parent, NOW)
    assert [s["kind"] for s in r["sections"]] == ["move"] and len(r["strokes"]) == 2
    row = await db.one("SELECT motion FROM location_points WHERE user_id = ? AND ts = ?",
                       (parent, T0))
    assert row["motion"] == "moving"


async def test_report_invalid_motion_normalized_to_empty(db):
    owner, parent, fid = await family_with_parent(db)
    await location.report_points(db, parent, {"points": [{**_p(T0), "motion": "flying"}]}, NOW)
    row = await db.one("SELECT motion FROM location_points WHERE user_id = ?", (parent,))
    assert row["motion"] == ""


async def test_track_returns_v4123_projection(db):
    """V4.12.3：track 返回 sections / strokes / breaks，与 points 同源；stops 由 stay 段派生。"""
    owner, parent, fid = await family_with_parent(db)
    # 在家停留 16 分钟（4 点，每 ~5 分钟一点，motion=quiet）→ 1 段 stay、0 条边
    pts = [{"lat": 31.2301, "lng": 121.47, "acc": 8, "ts": T0 + i * 5 * 60_000, "motion": "quiet"}
           for i in range(4)]
    await location.report_points(db, parent, {"points": pts}, NOW)
    r = await location.track(db, owner, parent, NOW)
    assert [s["kind"] for s in r["sections"]] == ["stay"]
    assert r["sections"][0]["durationMs"] == 15 * 60_000
    assert r["strokes"] == [] and r["breaks"] == []
    assert r["stops"][0]["arriveAt"] == T0 and r["stops"][0]["pointCount"] == 4
    assert [p["ts"] for p in r["points"]] == [p["ts"] for p in pts]


async def test_report_stores_motion_and_track_prefers_it(db):
    """report 的 motion 落库；track 用 motion 判相邻关系（小位移 + motion=moving 仍是 move）。"""
    owner, parent, fid = await family_with_parent(db)
    # 位移仅 ~5 m，但 motion=moving → move 段 + 2 条边（坐标推断会判 quiet，motion 优先）
    pts = [{"lat": 31.2301 + i * 0.00005, "lng": 121.47, "acc": 8, "ts": T0 + i * 60_000,
            "motion": "moving"} for i in range(3)]
    await location.report_points(db, parent, {"points": pts}, NOW)
    r = await location.track(db, owner, parent, NOW)
    assert [s["kind"] for s in r["sections"]] == ["move"] and len(r["strokes"]) == 2
    row = await db.one("SELECT motion FROM location_points WHERE user_id = ? AND ts = ?",
                       (parent, T0))
    assert row["motion"] == "moving"


async def test_report_invalid_motion_normalized_to_empty(db):
    owner, parent, fid = await family_with_parent(db)
    await location.report_points(db, parent, {"points": [{**_p(T0), "motion": "flying"}]}, NOW)
    row = await db.one("SELECT motion FROM location_points WHERE user_id = ?", (parent,))
    assert row["motion"] == ""
