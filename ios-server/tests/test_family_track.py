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
        "sections": [], "strokes": [], "breaks": [], "rejected": 0,
        "visits": [], "itineraryStatus": "unavailable", "itineraryEdges": [], "itineraryBreaks": 0}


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
    """report 的 motion 落库；track 用 motion 判相邻关系，但仍过坐标合理性校验。

    2026-12-26 口径修正（轨迹「太密」回归）：位移 ~5 m、精度 8 m 时，位移远小于两点精度
    之和 16 m，属定位抖动量级——即使 motion=moving 也不画边，归入同一段 observation。
    真实移动（位移 > 精度之和）才采信 motion。"""
    owner, parent, fid = await family_with_parent(db)
    pts = [{"lat": 31.2301 + i * 0.00005, "lng": 121.47, "acc": 8, "ts": T0 + i * 60_000,
            "motion": "moving"} for i in range(3)]
    await location.report_points(db, parent, {"points": pts}, NOW)
    r = await location.track(db, owner, parent, NOW)
    assert [s["kind"] for s in r["sections"]] == ["observation"]
    assert r["strokes"] == [] and r["breaks"] == []
    row = await db.one("SELECT motion FROM location_points WHERE user_id = ? AND ts = ?",
                       (parent, T0))
    assert row["motion"] == "moving"


async def test_motion_moving_with_real_displacement_draws_edges(db):
    """位移明显超出精度之和（~80 m，精度 8 m）：motion=moving 采信，正常出边。"""
    owner, parent, fid = await family_with_parent(db)
    pts = [{"lat": 31.2301 + i * 0.0008, "lng": 121.47, "acc": 8, "ts": T0 + i * 60_000,
            "motion": "moving"} for i in range(3)]
    await location.report_points(db, parent, {"points": pts}, NOW)
    r = await location.track(db, owner, parent, NOW)
    assert [s["kind"] for s in r["sections"]] == ["move"] and len(r["strokes"]) == 2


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


async def test_report_invalid_motion_normalized_to_empty(db):
    owner, parent, fid = await family_with_parent(db)
    await location.report_points(db, parent, {"points": [{**_p(T0), "motion": "flying"}]}, NOW)
    row = await db.one("SELECT motion FROM location_points WHERE user_id = ?", (parent,))
    assert row["motion"] == ""


# ---- V4.12.6 今日行程 · 地点汇总（visits / itineraryEdges）----

async def _family_with_park(db, now):
    """家（HOME, 200 m）+ 清溪公园（HOME 以北 ~360 m，150 m 半径）。"""
    from app.family import places as places_mod
    owner, parent, fid = await family_with_parent(db, now=now)
    park = {"name": "清溪公园", "address": "文欣路 1 号", "lat": HOME["lat"] + 360 / 111_194.9,
            "lng": HOME["lng"], "radius": 200}
    await places_mod.save_place(db, owner, park, now)
    return owner, parent, fid


def _m(north_m: float, ts: int, motion: str = "", acc: float = 8.0) -> dict:
    """HOME 以北 north_m 米的点（经度不变）。"""
    return {"lat": HOME["lat"] + north_m / 111_194.9, "lng": HOME["lng"], "acc": acc,
            "ts": ts, "motion": motion}


async def test_track_v4126_home_stay_merged_and_named(db):
    """在家 28 分钟零星走动（都 ≤ 80 m）→ 一条「家」stay，不出现位置记录 / 移动行。"""
    owner, parent, fid = await family_with_parent(db, now=NOW)
    pts = [_m(0, T0 + i * 2 * 60_000, "quiet", acc=10) for i in range(15)]
    for i in (4, 5, 9):
        pts[i] = _m(50, T0 + i * 2 * 60_000, "quiet", acc=10)
    await location.report_points(db, parent, {"points": pts}, NOW)
    r = await location.track(db, owner, parent, NOW)
    assert r["itineraryStatus"] == "ok"
    assert [(v["kind"], v["name"]) for v in r["visits"]] == [("stay", "家")]
    v = r["visits"][0]
    assert v["start"] == T0 and v["end"] == T0 + 28 * 60_000 and v["durationMs"] == 28 * 60_000
    assert v["lat"] == pts[0]["lat"] and v["lng"] == pts[0]["lng"]   # 固定锚点 = 首个可靠点
    assert r["itineraryEdges"] == [] and r["itineraryBreaks"] == 0


async def test_track_v4126_park_visit_split_from_home(db):
    """家 → 清溪公园（≥ 10 分钟）→ 家：三条 stay，倒序；家—公园往返边保留且重复加深。"""
    owner, parent, fid = await _family_with_park(db, NOW)
    home = [_m(0, T0 + i * 5 * 60_000, "quiet", acc=10) for i in range(3)]                 # 0–10 min
    road = [_m(120, T0 + 12 * 60_000, "moving"), _m(240, T0 + 14 * 60_000, "moving")]
    park = [_m(360, T0 + i * 5 * 60_000, "quiet", acc=10) for i in range(4, 8)]           # 20–35 min
    back = [_m(240, T0 + 37 * 60_000, "moving"), _m(120, T0 + 39 * 60_000, "moving")]
    home2 = [_m(0, T0 + i * 60_000, "quiet", acc=10) for i in (41, 44, 47, 51)]
    await location.report_points(db, parent, {"points": home + road + park + back + home2}, NOW)
    r = await location.track(db, owner, parent, NOW)
    summary = [(v["kind"], v["name"]) for v in r["visits"]]
    assert summary == [("stay", "家"), ("stay", "清溪公园"), ("stay", "家")], summary
    assert r["visits"][0]["start"] >= r["visits"][1]["end"] >= r["visits"][2]["start"]
    # 确认离开后从首个越界点重放：公园段锚落在路上 240 m 点（14 min），场所名取段内首个 placeName；
    # 家的首段截至 12 min（12 min 点仍在家 200 m 围栏内，属最后可信归属点）
    assert r["visits"][1]["start"] == T0 + 14 * 60_000 and r["visits"][1]["end"] == T0 + 37 * 60_000
    assert r["visits"][2]["start"] == T0 and r["visits"][2]["end"] == T0 + 12 * 60_000
    # 回家段：确认离开公园后从首个越界点重放，锚落在 39 min 的 120 m 点（仍在家 200 m 围栏内）
    assert r["visits"][0]["start"] == T0 + 39 * 60_000 and r["visits"][0]["end"] == T0 + 51 * 60_000
    # 回家段：确认离开公园后从首个越界点重放，锚落在 39 min 的 120 m 点（仍在家 200 m 围栏内）
    assert r["visits"][0]["start"] == T0 + 39 * 60_000 and r["visits"][0]["end"] == T0 + 51 * 60_000
    # 去程 12→14（level 1）、回程 37→39 端点与去程某条边重合 → 同一无向边 level 2；
    # 14→20 / 39→41 因 hidden（未证实的越界候选）/非 moving 不画
    assert sorted(e["level"] for e in r["itineraryEdges"]) == [1, 2]
    assert all(e["fromTs"] < e["toTs"] for e in r["itineraryEdges"])


async def test_track_v4126_short_stop_not_listed(db):
    """中途 5 分钟短暂停靠不满 10 分钟 → 不单列，只有家（前段）。"""
    owner, parent, fid = await family_with_parent(db, now=NOW)
    pts = ([_m(0, T0 + i * 5 * 60_000, "quiet", acc=10) for i in range(3)]                    # 家 0–10
           + [_m(400, T0 + 12 * 60_000, "quiet"), _m(400, T0 + 17 * 60_000, "quiet")]        # 路口 12–17
           + [_m(0, T0 + i * 60_000, "quiet", acc=10) for i in (23, 25, 27)])                # 家 23–27
    await location.report_points(db, parent, {"points": pts}, NOW)
    r = await location.track(db, owner, parent, NOW)
    summary = [(v["kind"], v["name"], v["durationMs"]) for v in r["visits"]]
    # 家 0–10 成行；路口 12–17 只有 5 分钟、回家 23–27 只有 4 分钟 → 都不成行；
    # 17 分确认离开（12→17 ≥ 3 min 且都 > 120 m）→ 家的停留截至最后归属点 10 分，不补到 17
    assert summary == [("stay", "家", 10 * 60_000)], summary


async def test_track_v4126_no_visits_but_latest_kept(db):
    """有定位、无合格行程：visits 为空、status=ok，latest 照常返回。"""
    owner, parent, fid = await family_with_parent(db, now=NOW)
    await location.report_points(db, parent, {"points": [_m(0, T0, "quiet"), _m(30, T0 + 3 * 60_000, "quiet")]}, NOW)
    r = await location.track(db, owner, parent, NOW)
    assert r["itineraryStatus"] == "ok" and r["visits"] == []
    assert r["latest"] is not None and r["latest"]["placeName"] == "家"


async def test_track_v4126_location_disabled_is_unavailable(db):
    """父母关闭定位 → latest=nil 且 itineraryStatus=unavailable（客户端走无位置提示卡）。"""
    owner, parent, fid = await family_with_parent(db, now=NOW)
    await location.report_points(db, parent, {"points": [_m(0, T0 + i * 5 * 60_000, "quiet") for i in range(3)]}, NOW)
    await location.set_location_status(db, parent, {"enabled": False}, NOW)
    r = await location.track(db, owner, parent, NOW)
    assert r["latest"] is None and r["itineraryStatus"] == "unavailable" and r["visits"] == []


async def test_track_v4126_unknown_motion_cuts(db):
    """拿不准的相邻关系（unknown）→ 断开不跨缺口拼接；breaks 计数、停留各自成段。"""
    owner, parent, fid = await family_with_parent(db, now=NOW)
    # 前 3 点静止在家；第 4 点 motion 缺失、位移 60 m（介于 25 m 与精度之间 → unknown）
    pts = [_m(0, T0 + i * 5 * 60_000, "quiet", acc=10) for i in range(3)]
    pts += [_m(15, T0 + 15 * 60_000, "", acc=10)]
    pts += [_m(15, T0 + i * 60_000, "quiet", acc=10) for i in (20, 25, 30, 35)]
    await location.report_points(db, parent, {"points": pts}, NOW)
    r = await location.track(db, owner, parent, NOW)
    assert r["itineraryBreaks"] == 1
    # 断口两侧各自计时：前段 0–10（unknown 不连接，前段在第 4 点之前收尾），
    # 后段 15–35 各点距后段锚 0 m 且 siteID=家 → 20 分钟
    summary = [(v["name"], v["durationMs"]) for v in r["visits"]]
    assert summary == [("家", 20 * 60_000), ("家", 10 * 60_000)], summary
