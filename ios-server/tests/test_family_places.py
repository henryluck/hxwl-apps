"""常用地点：新建/编辑/删除规则、「家」的保护、同名校验、家庭消息、改围栏即时重算。"""
import json
import pytest

from app.errors import CODE_BUSINESS_INVALID, CODE_FORBIDDEN, FamilyError
from app.family import families, places
from tests.family_helpers import HOME, call, grant, make_user, sign_in

NEW = {"name": "父母家", "address": "人民路 1 号", "lat": 31.10, "lng": 121.20, "radius": 300}


async def _owner(db, now=1_000_000):
    uid = await make_user(db, name="小明", now=now)
    snap = await families.create_family(db, uid, "child", None, HOME, now)
    return uid, snap["family"]["id"]


async def test_save_new_place_rules(db):
    now = 1_000_000
    owner, fid = await _owner(db, now)
    for bad in ({**NEW, "lat": None}, {**NEW, "lng": "x"}, {**NEW, "radius": 150},
                {**NEW, "name": ""}, {**NEW, "name": "一" * 13}, {**NEW, "address": ""},
                {**NEW, "name": "家"}):
        with pytest.raises(FamilyError) as ei:
            await places.save_place(db, owner, bad, now)
        assert ei.value.code == CODE_BUSINESS_INVALID, bad
    snap = await places.save_place(db, owner, NEW, now)
    assert [p["name"] for p in snap["places"]] == ["家", "父母家"]
    assert snap["places"][1] == {"id": 2, "name": "父母家", "address": "人民路 1 号", "lat": 31.10,
                                 "lng": 121.20, "radius": 300, "isHome": False}
    log = await families.list_log(db, fid)
    assert (log[0]["title"], log[0]["detail"]) == ("常用地点已保存", "父母家")
    for i in range(3):  # 连「家」在内最多 5 个
        await places.save_place(db, owner, {**NEW, "name": f"地点{i}"}, now)
    with pytest.raises(FamilyError) as ei:
        await places.save_place(db, owner, {**NEW, "name": "第六个"}, now)
    assert ei.value.code == CODE_BUSINESS_INVALID
    assert len((await families.snapshot(db, owner, now))["places"]) == 5


async def test_edit_place_rules(db):
    now = 1_000_000
    owner, fid = await _owner(db, now)
    snap = await places.save_place(db, owner, NEW, now)
    pid = snap["places"][1]["id"]
    await places.save_place(db, owner, {**NEW, "name": "老家"}, now)
    with pytest.raises(FamilyError) as ei:  # 改成已有的名称
        await places.save_place(db, owner, {"id": pid, "name": "老家", "address": "x", "radius": 200}, now)
    assert ei.value.code == CODE_BUSINESS_INVALID
    snap = await places.save_place(
        db, owner, {"id": pid, "name": "爸妈家", "address": "人民路 2 号", "radius": 100}, now)
    assert snap["places"][1] == {"id": pid, "name": "爸妈家", "address": "人民路 2 号", "lat": 31.10,
                                 "lng": 121.20, "radius": 100, "isHome": False}  # 未带坐标沿用原坐标
    # 「家」：名称不可改，位置、地址、半径可改
    snap = await places.save_place(
        db, owner, {"id": 1, "name": "随便改", "address": "家地址", "lat": 31.5, "lng": 121.9,
                    "radius": 500}, now)
    assert snap["places"][0] == {"id": 1, "name": "家", "address": "家地址", "lat": 31.5, "lng": 121.9,
                                 "radius": 500, "isHome": True}
    for bad_id in (999, "abc"):
        with pytest.raises(FamilyError) as ei:
            await places.save_place(db, owner, {"id": bad_id, "name": "x", "address": "y"}, now)
        assert ei.value.code == CODE_BUSINESS_INVALID
    other = await make_user(db, name="妈妈", now=now)
    code = (await families.get_family(db, fid))["invite_code"]
    await families.join_family(db, other, code, "parent", now)
    with pytest.raises(FamilyError) as ei:
        await places.save_place(db, other, NEW, now)
    assert ei.value.code == CODE_FORBIDDEN
    with pytest.raises(FamilyError) as ei:
        await places.delete_place(db, other, pid, now)
    assert ei.value.code == CODE_FORBIDDEN


async def test_delete_place_rules(db):
    now = 1_000_000
    owner, fid = await _owner(db, now)
    snap = await places.save_place(db, owner, NEW, now)
    pid = snap["places"][1]["id"]
    await db.execute(
        "INSERT INTO member_location (user_id, lat, lng, ts, inside_place_ids) VALUES (?, 1, 2, 3, ?)",
        (owner, f"[1, {pid}]"))
    with pytest.raises(FamilyError) as ei:
        await places.delete_place(db, owner, 1, now)  # 「家」不可删除
    assert ei.value.code == CODE_BUSINESS_INVALID
    with pytest.raises(FamilyError) as ei:
        await places.delete_place(db, owner, 999, now)
    assert ei.value.code == CODE_BUSINESS_INVALID
    snap = await places.delete_place(db, owner, pid, now)
    assert [p["name"] for p in snap["places"]] == ["家"]
    row = await db.one("SELECT inside_place_ids FROM member_location WHERE user_id = ?", (owner,))
    assert row["inside_place_ids"] == "[1]"
    log = await families.list_log(db, fid)
    assert (log[0]["title"], log[0]["detail"]) == ("常用地点已删除", "父母家")


def test_places_over_http(family_app):
    client, app = family_app
    token, _ = sign_in(client, app)
    call(client, "/api/v1/family/create", {"role": "child", "home": HOME}, token=token)
    assert call(client, "/api/v1/family/places/save", NEW, token=token).json()["code"] == 9020
    assert call(client, "/api/v1/family/places/delete", {"id": 2}, token=token).json()["code"] == 9020
    grant(client, token)
    r = call(client, "/api/v1/family/places/save", NEW, token=token).json()
    assert [p["name"] for p in r["result"]["places"]] == ["家", "父母家"]
    r = call(client, "/api/v1/family/places/delete",
             {"id": r["result"]["places"][1]["id"]}, token=token)
    assert [p["name"] for p in r.json()["result"]["places"]] == ["家"]


async def test_save_rechecks_duplicate_name_inside_transaction(db, monkeypatch):
    """同名判断必须在事务里做：并发保存同名地点时，后来者拿 9028，而不是存出两个同名地点。"""
    owner, fid = await _owner(db)
    await places.save_place(db, owner, NEW, 1_000_000)  # 已有「父母家」
    real = db.one

    async def stale_outside_tx(sql, params=()):
        row = await real(sql, params)
        if "id IS NOT ?" in sql and db._tx_owner is None:
            return None  # 事务外：假装并发者还没提交
        return row

    monkeypatch.setattr(db, "one", stale_outside_tx)
    with pytest.raises(FamilyError) as ei:
        await places.save_place(db, owner, {**NEW, "address": "人民路 2 号"}, 1_000_001)
    assert ei.value.code == CODE_BUSINESS_INVALID
    assert (await real("SELECT COUNT(*) AS n FROM places WHERE family_id = ?", (fid,)))["n"] == 2


async def test_edit_without_radius_keeps_original(db):
    owner, fid = await _owner(db)
    snap = await places.save_place(db, owner, NEW, 1_000_000)  # 半径 300
    r = await places.save_place(
        db, owner, {"id": snap["places"][1]["id"], "name": "父母家", "address": "人民路 3 号"}, 1_000_001)
    assert (r["places"][1]["radius"], r["places"][1]["address"]) == (300, "人民路 3 号")


async def test_moving_fence_reconciles_members_and_notifies(db):
    """测试反馈 12.29 表 row 47：把「家」围栏挪到别处，被守护人（已上报过位置）要立刻收到离开提醒。

    之前只记「初始在外」不产生事件，而人早已在新围栏外，之后永远不会「跨越」。
    """
    from app.family import location
    from tests.family_helpers import family_with_parent

    now = 1_000_000
    owner, parent, fid = await family_with_parent(db, now)
    await location.report_points(db, parent, {"points": [{"lat": 31.2301, "lng": 121.47, "acc": 10, "ts": now}]}, now)
    row = await db.one("SELECT inside_place_ids, home_since_at FROM member_location WHERE user_id = ?", (parent,))
    assert (row["inside_place_ids"], row["home_since_at"]) == ("[1]", now)  # 在家

    # 把家挪到西安：妈妈按最新位置立刻「离开家」
    r = await places.save_place(db, owner, {"id": 1, "address": "西安", "lat": 34.34, "lng": 108.94, "radius": 200}, now + 1)
    assert r["changes"] == [{"placeId": 1, "placeName": "家", "action": "out", "isHome": True,
                             "ts": now, "userId": parent}]
    row = await db.one("SELECT inside_place_ids, home_since_at FROM member_location WHERE user_id = ?", (parent,))
    assert (row["inside_place_ids"], row["home_since_at"]) == ("[]", 0)
    events = await db.all("SELECT type, payload, created_at, actor_id FROM events ORDER BY id")
    assert len(events) == 1 and events[0]["type"] == "place" and events[0]["actor_id"] == parent
    assert json.loads(events[0]["payload"])["action"] == "out" and events[0]["created_at"] == now

    # 只改地址/名称：几何没变，不重算、不重复产生事件
    r = await places.save_place(db, owner, {"id": 1, "address": "西安雁塔"}, now + 2)
    assert r["changes"] == []
    assert len(await db.all("SELECT id FROM events")) == 1

    # 新建地点刚好套住妈妈的位置：立刻「到达」
    r = await places.save_place(db, owner, {**NEW, "name": "附近公园", "lat": 31.2301, "lng": 121.47}, now + 3)
    park_id = next(p["id"] for p in r["places"] if p["name"] == "附近公园")
    assert [(c["placeId"], c["action"]) for c in r["changes"]] == [(park_id, "in")]

    # 把家挪回妈妈身边：立刻「到家」，home_since_at = 最新位置时间
    r = await places.save_place(db, owner, {"id": 1, "lat": 31.23, "lng": 121.47, "radius": 200}, now + 4)
    assert [(c["placeId"], c["action"]) for c in r["changes"]] == [(1, "in")]
    row = await db.one("SELECT inside_place_ids, home_since_at FROM member_location WHERE user_id = ?", (parent,))
    assert (row["inside_place_ids"], row["home_since_at"]) == (json.dumps([1, park_id]), now)


async def test_reconcile_skips_members_without_location_and_children(db):
    """没上报过位置的父母成员不处理；子女成员（创建者）即使有 member_location 行也不参与。"""
    from tests.family_helpers import family_with_parent

    now = 1_000_000
    owner, parent, fid = await family_with_parent(db, now)
    await db.execute("INSERT INTO member_location (user_id, lat, lng, ts) VALUES (?, 31.23, 121.47, ?)", (owner, now))
    r = await places.save_place(db, owner, {"id": 1, "lat": 34.34, "lng": 108.94, "radius": 200}, now)
    assert r["changes"] == []
    assert await db.all("SELECT id FROM events") == []
    assert (await db.one("SELECT * FROM member_location WHERE user_id = ?", (owner,)))["inside_place_ids"] == "[]"


async def test_reconcile_clears_pending_for_touched_place(db):
    """待确认标记随重算定论：到达后 pending 清掉，之后上报点不会再重复产生一次「到达」。"""
    from app.family import location
    from tests.family_helpers import family_with_parent

    now = 1_000_000
    owner, parent, fid = await family_with_parent(db, now)
    await location.report_points(db, parent, {"points": [{"lat": 31.2330, "lng": 121.47, "acc": 10, "ts": now}]}, now)  # 首点在外
    await location.report_points(db, parent, {"points": [{"lat": 31.2301, "lng": 121.47, "acc": 10, "ts": now + 60_000}]}, now)  # 进家：待确认
    loc = await db.one("SELECT pending_place_ids FROM member_location WHERE user_id = ?", (parent,))
    assert json.loads(loc["pending_place_ids"]) == [1]

    r = await places.save_place(db, owner, {"id": 1, "lat": 31.2301, "lng": 121.47, "radius": 200}, now + 61_000)
    assert [(c["placeId"], c["action"]) for c in r["changes"]] == [(1, "in")]
    loc = await db.one("SELECT inside_place_ids, pending_place_ids FROM member_location WHERE user_id = ?", (parent,))
    assert (json.loads(loc["inside_place_ids"]), json.loads(loc["pending_place_ids"])) == ([1], [])
    r = await location.report_points(db, parent, {"points": [{"lat": 31.2301, "lng": 121.47, "acc": 10, "ts": now + 120_000}]}, now)
    assert r["changes"] == []  # 已到达过，不再重复
