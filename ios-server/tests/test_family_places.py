"""常用地点：新建/编辑/删除规则、「家」的保护、同名校验、家庭消息。"""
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
