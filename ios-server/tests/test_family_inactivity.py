"""久未出门：四条件、每段在家只提醒一次、关怀消息以创建者名义发出。"""
import json

from app.family import families, inactivity, location
from app.family.timeutil import bjt_day_start_ms
from tests.family_helpers import family_with_parent

DAY_START = bjt_day_start_ms(1_764_300_000_000)
T0 = DAY_START + 8 * 3_600_000  # 当天 08:00
H = 3_600_000
DAY_MS = 86_400_000


def _pt(ts, lat=31.2301):
    return {"lat": lat, "lng": 121.47, "acc": 5, "ts": ts}


async def _armed(db, now):
    """8 小时阈值、开启关怀消息的家庭。"""
    owner, parent, fid = await family_with_parent(db)
    await families.set_inactivity(
        db, owner, {"enabled": True, "hours": 8, "sendMessage": True, "message": "下楼散散步吧"}, now)
    return owner, parent, fid


async def test_triggers_once_per_home_stay_and_sends_care(db):
    owner, parent, fid = await _armed(db, T0)
    calls = []

    async def notify(*args, **kwargs):
        calls.append((args, kwargs))

    now = T0 + 9 * H  # 17:00 检查：08:40 起一直在家（已超 8 小时），每小时一个点，最后一个点在 30 分钟内
    await location.report_points(db, parent, {"points": [_pt(T0 + 40 * 60_000 + i * H) for i in range(9)]}, now)
    assert await inactivity.check_family(db, fid, now, notify) == [parent]
    first, second = calls[0][1], calls[1][1]
    assert (first["roles"], first["exclude"], first["title"], first["body"]) == (
        ("child",), (parent,), "久未出门提醒", "家人较长时间未记录到外出，建议联系了解近况。")
    assert (second["only"], second["title"], second["body"]) == (
        (parent,), "收到一份关心", "家人想了解你的近况，方便时回复一下吧。")
    assert (first["data"]["code"], second["data"]["code"]) == ("L05", "M05")
    events = await db.all("SELECT * FROM events WHERE type = 'inactivity'")
    payload = json.loads(events[0]["payload"])
    assert (events[0]["actor_id"], events[0]["subject_id"], payload["hours"]) == (0, parent, 8)
    care = await db.one("SELECT * FROM messages WHERE id = ?", (payload["careMessageId"],))
    assert (care["sender_id"], care["recipient_id"], care["kind"], care["origin"], care["body"]) == (
        owner, parent, "greet", "auto_care", "下楼散散步吧")
    assert await inactivity.check_family(db, fid, now + 60_000, notify) == []  # 这段在家只提醒一次
    assert len(await db.all("SELECT * FROM events WHERE type = 'inactivity'")) == 1
    loc = await db.one("SELECT inactivity_triggered_at FROM member_location WHERE user_id = ?", (parent,))
    assert loc["inactivity_triggered_at"] == now


async def test_needs_reliable_location(db):
    owner, parent, fid = await _armed(db, T0)
    now = T0 + 9 * H
    assert await inactivity.check_family(db, fid, now) == []  # 从未上报位置
    await location.report_points(db, parent, {"points": [_pt(T0 + i * H) for i in range(7)]}, now)
    assert await inactivity.check_family(db, fid, now) == []  # 最后一次上报在 14:00，已超过 30 分钟


async def test_never_triggers_when_not_at_home(db):
    owner, parent, fid = await _armed(db, T0)
    now = T0 + 9 * H
    await location.report_points(db, parent,
                                 {"points": [_pt(T0 + 40 * 60_000 + i * H, lat=31.2330) for i in range(9)]}, now)
    assert await inactivity.check_family(db, fid, now) == []  # 定位可靠（最后一个点 20 分钟前），但一整天都在家外


async def test_home_stay_restarts_after_an_outing(db):
    owner, parent, fid = await _armed(db, T0)
    now = T0 + 9 * H
    # 08:00 在家 → 10:00 离开 → 12:00、12:05 回来，之后每半小时一个点
    pts = [_pt(T0), _pt(T0 + 2 * H, lat=31.2330), _pt(T0 + 4 * H), _pt(T0 + 4 * H + 300_000)]
    pts += [_pt(T0 + 5 * H + 300_000 + i * 1_800_000) for i in range(8)]  # 13:05–16:35（最后一个点 25 分钟前）
    await location.report_points(db, parent, {"points": pts}, now)
    assert await inactivity.check_family(db, fid, now) == []  # 定位可靠，但这段在家从 12:05 算起不到 8 小时


async def test_triggers_again_after_a_new_long_stay(db):
    owner, parent, fid = await _armed(db, T0)
    await location.report_points(db, parent,
                                 {"points": [_pt(T0 + 40 * 60_000 + i * H) for i in range(9)]}, T0 + 9 * H)
    assert await inactivity.check_family(db, fid, T0 + 9 * H) == [parent]  # 17:00 第一次
    # 17:10 离开，17:20、17:25 回来；此后每半小时一个点直到次日凌晨
    evening = [_pt(T0 + 9 * H + 600_000, lat=31.2330), _pt(T0 + 9 * H + 1_200_000), _pt(T0 + 9 * H + 1_500_000)]
    ts = T0 + 9 * H + 1_800_000
    while ts <= DAY_START + DAY_MS - 300_000:  # 到当天 23:55
        evening.append(_pt(ts))
        ts += 1_800_000
    await location.report_points(db, parent, {"points": evening}, DAY_START + DAY_MS - 60_000)
    night = [_pt(DAY_START + DAY_MS + i * 1_800_000) for i in range(6)]  # 次日 00:00–02:30
    now = DAY_START + DAY_MS + 5 * 1_800_000 + 300_000  # 次日 02:35（最后一个点 5 分钟前；这段在家从昨天 17:25 起已超 8 小时）
    await location.report_points(db, parent, {"points": night}, now)
    assert await inactivity.check_family(db, fid, now) == [parent]  # 新的一段在家（17:25 起）再次提醒
    assert len(await db.all("SELECT * FROM events WHERE type = 'inactivity'")) == 2


async def test_never_triggers_when_home_has_no_coordinates(db):
    owner, parent, fid = await _armed(db, T0)
    now = T0 + 9 * H
    await location.report_points(db, parent, {"points": [_pt(T0 + 40 * 60_000 + i * H) for i in range(9)]}, now)
    await db.execute("UPDATE places SET lat = NULL, lng = NULL WHERE family_id = ? AND is_home = 1", (fid,))
    # 其余条件都满足（定位可靠、这段在家已超 8 小时），但「家」没有坐标就不触发
    assert await inactivity.check_family(db, fid, now) == []
    assert await db.all("SELECT * FROM events WHERE type = 'inactivity'") == []


async def test_no_care_message_when_disabled_or_empty(db):
    calls = []

    async def notify(*args, **kwargs):
        calls.append((args, kwargs))

    # 关怀消息开关关闭
    owner, parent, fid = await family_with_parent(db)
    await families.set_inactivity(db, owner, {"enabled": True, "hours": 8, "sendMessage": False,
                                              "message": "下楼散散步吧"}, T0)
    now = T0 + 9 * H
    await location.report_points(db, parent, {"points": [_pt(T0 + 40 * 60_000 + i * H) for i in range(9)]}, now)
    assert await inactivity.check_family(db, fid, now, notify) == [parent]
    # 关怀消息内容为空（设置接口拒绝空文案，直接改库模拟这种状态）
    owner2, parent2, fid2 = await family_with_parent(db)
    await families.set_inactivity(db, owner2, {"enabled": True, "hours": 8, "sendMessage": True,
                                               "message": "下楼散散步吧"}, T0)
    await db.execute("UPDATE families SET inactivity_message = '' WHERE id = ?", (fid2,))
    await location.report_points(db, parent2, {"points": [_pt(T0 + 40 * 60_000 + i * H) for i in range(9)]}, now)
    assert await inactivity.check_family(db, fid2, now, notify) == [parent2]
    assert await db.all("SELECT * FROM messages WHERE origin = 'auto_care'") == []  # 两种情况都不发关怀消息
    assert len(calls) == 2  # 只有两条「久未出门提醒」（发给孩子），没有发给父母的问候通知
    assert all("roles" in kw for _, kw in calls) and all("only" not in kw for _, kw in calls)
    events = await db.all("SELECT * FROM events WHERE type = 'inactivity'")
    assert len(events) == 2
    for ev in events:
        assert json.loads(ev["payload"])["careMessageId"] is None  # 代码以 null 表示没有关怀消息


async def test_check_all_isolates_a_failing_family(db, monkeypatch):
    owner1, parent1, fid1 = await _armed(db, T0)
    owner2, parent2, fid2 = await _armed(db, T0)
    now = T0 + 9 * H
    await location.report_points(db, parent2,
                                 {"points": [_pt(T0 + 40 * 60_000 + i * H) for i in range(9)]}, now)
    real = inactivity.check_family

    async def flaky(db_, family_id, now_, notify=None):
        if family_id == fid1:
            raise RuntimeError("推送回调失败")
        return await real(db_, family_id, now_, notify)

    monkeypatch.setattr(inactivity, "check_family", flaky)
    assert await inactivity.check_all(db, now) == {fid2: [parent2]}  # 第一个家庭失败，第二个照常触发
    events = await db.all("SELECT * FROM events WHERE type = 'inactivity' AND family_id = ?", (fid2,))
    assert len(events) == 1


async def test_trigger_rechecks_the_latch_inside_the_transaction(db, monkeypatch):
    """事务里复查闩锁：预读快照过期（另一 worker 恰好已提醒）时不重复触发、不重复推送。"""
    owner, parent, fid = await _armed(db, T0)
    now = T0 + 9 * H
    await location.report_points(db, parent, {"points": [_pt(T0 + 40 * 60_000 + i * H) for i in range(9)]}, now)
    calls = []

    async def notify(*args, **kwargs):
        calls.append((args, kwargs))

    assert await inactivity.check_family(db, fid, now, notify) == [parent]  # 第一次正常触发
    events_before = len(await db.all("SELECT * FROM events WHERE type = 'inactivity'"))
    care_before = len(await db.all("SELECT * FROM messages WHERE origin = 'auto_care'"))
    # 只伪造事务前的预读（返回过期快照，④ 看似成立）；事务里的复查读的是库里真实行（已触发）
    real_all = db.all

    async def stale_all(sql, params=()):
        rows = await real_all(sql, params)
        if "FROM members m JOIN member_location" in sql:
            rows = [dict(r, inactivity_triggered_at=0) for r in rows]
        return rows

    monkeypatch.setattr(db, "all", stale_all)
    assert await inactivity.check_family(db, fid, now, notify) == []
    assert len(calls) == 2  # 只有第一次触发的两条推送（提醒 + 关怀问候），没有重复
    assert len(await db.all("SELECT * FROM events WHERE type = 'inactivity'")) == events_before
    assert len(await db.all("SELECT * FROM messages WHERE origin = 'auto_care'")) == care_before


async def test_trigger_writes_run_inside_a_transaction(db, monkeypatch):
    owner, parent, fid = await _armed(db, T0)
    now = T0 + 9 * H
    await location.report_points(db, parent, {"points": [_pt(T0 + 40 * 60_000 + i * H) for i in range(9)]}, now)
    inside = {}
    real_execute = db.execute

    async def traced(sql, params=()):
        if "INSERT INTO events" in sql:
            inside["events"] = db._tx_owner is not None
        elif sql.startswith("UPDATE member_location"):
            inside["latch"] = db._tx_owner is not None
        return await real_execute(sql, params)

    monkeypatch.setattr(db, "execute", traced)
    assert await inactivity.check_family(db, fid, now) == [parent]
    assert inside == {"events": True, "latch": True}  # 事件与闩锁写入必须与关怀消息在同一事务里
