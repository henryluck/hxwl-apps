"""家庭设置与成员：个人信息、家庭名、久未出门、移出、退出、注销、家庭消息。"""
import pytest

from app.errors import CODE_BUSINESS_INVALID, CODE_FORBIDDEN, FamilyError
from app.family import families, users
from tests.family_helpers import HOME, call, grant, make_user, set_nickname, sign_in


async def _family_with_members(db, now=1_000_000):
    """3 人家庭：创建者(子女，昵称小明)、父母(昵称妈妈)、另一个子女(昵称小雨)。返回 (owner, parent, child, family_id)。"""
    owner = await make_user(db, name="小明", now=now)
    snap = await families.create_family(db, owner, "child", "幸福一家", HOME, now)
    fid, code = snap["family"]["id"], snap["family"]["inviteCode"]
    parent = await make_user(db, name="妈妈", now=now)
    child = await make_user(db, name="小雨", now=now)
    await families.join_family(db, parent, code, "parent", now + 1)
    await families.join_family(db, child, code, "child", now + 2)
    await set_nickname(db, fid, owner, "小明")
    await set_nickname(db, fid, parent, "妈妈")
    await set_nickname(db, fid, child, "小雨")
    return owner, parent, child, fid


async def test_update_me_validates_lengths(db):
    now = 1_000_000
    uid = await make_user(db, name="小明", now=now)
    user = await users.update_me(db, uid, "  妈妈 ", "138 0000 0000")
    assert user["display_name"] == "妈妈" and user["phone"] == "138 0000 0000"
    assert (await users.update_me(db, uid, None, ""))["phone"] == ""  # None 不改，空串可清空
    for bad_name, bad_phone in (("一二三四五六七八九十十一", None), ("", None), (None, "1" * 17)):
        with pytest.raises(FamilyError) as ei:
            await users.update_me(db, uid, bad_name, bad_phone)
        assert ei.value.code == CODE_BUSINESS_INVALID


async def test_update_name_owner_only(db):
    now = 1_000_000
    owner, _, child, fid = await _family_with_members(db, now)
    snap = await families.update_name(db, owner, "新名字", now)
    assert snap["family"]["name"] == "新名字"
    with pytest.raises(FamilyError) as ei:
        await families.update_name(db, child, "偷偷改", now)
    assert ei.value.code == CODE_FORBIDDEN
    with pytest.raises(FamilyError):
        await families.update_name(db, owner, "", now)
    log = await families.list_log(db, fid)
    assert (log[0]["title"], log[0]["detail"], log[0]["createdAt"]) == ("家庭名称已修改", "新名字", now)


async def test_set_inactivity_rules(db):
    now = 1_000_000
    owner, _, child, fid = await _family_with_members(db, now)
    snap = await families.set_inactivity(
        db, owner, {"enabled": True, "hours": 36, "sendMessage": True, "message": "下楼散散步吧"}, now)
    assert snap["family"]["inactivity"] == {"enabled": True, "hours": 36, "sendMessage": True,
                                            "message": "下楼散散步吧"}
    assert (await families.list_log(db, fid))[0]["detail"] == "36 小时 · 含关怀消息"
    snap = await families.set_inactivity(db, owner, {"enabled": False, "hours": 36, "sendMessage": True,
                                                     "message": ""}, now)
    assert snap["family"]["inactivity"]["enabled"] is False
    assert (await families.list_log(db, fid))[0]["detail"] == "已关闭"
    with pytest.raises(FamilyError) as ei:
        await families.set_inactivity(db, owner, {"hours": 10}, now)
    assert ei.value.code == CODE_BUSINESS_INVALID
    with pytest.raises(FamilyError) as ei:  # 开了关怀消息却没有内容
        await families.set_inactivity(db, owner, {"enabled": True, "hours": 12, "sendMessage": True,
                                                  "message": ""}, now)
    assert ei.value.code == CODE_BUSINESS_INVALID
    with pytest.raises(FamilyError) as ei:
        await families.set_inactivity(db, child, {"enabled": False}, now)
    assert ei.value.code == CODE_FORBIDDEN


async def test_remove_member_rules(db):
    now = 1_000_000
    owner, parent, child, fid = await _family_with_members(db, now)
    await db.execute("INSERT INTO member_location (user_id, lat, lng, ts) VALUES (?, 1, 2, 3)", (parent,))
    snap = await families.remove_member(db, owner, parent, now)
    assert snap["family"]["memberCount"] == 2
    assert await db.one("SELECT * FROM member_location WHERE user_id = ?", (parent,)) is None
    assert await families.get_membership(db, parent) is None
    assert (await families.list_log(db, fid))[0]["title"] == "妈妈已移出家庭"
    with pytest.raises(FamilyError) as ei:
        await families.remove_member(db, owner, owner, now)
    assert ei.value.code == CODE_BUSINESS_INVALID
    with pytest.raises(FamilyError) as ei:
        await families.remove_member(db, child, child, now)
    assert ei.value.code == CODE_FORBIDDEN
    with pytest.raises(FamilyError) as ei:
        await families.remove_member(db, owner, 999, now)
    assert ei.value.code == CODE_BUSINESS_INVALID


async def test_leave_transfers_or_dissolves(db):
    now = 1_000_000
    owner, parent, child, fid = await _family_with_members(db, now)
    last_before = (await families.list_log(db, fid))[0]["title"]  # 入家时的系统昵称快照（改名不回溯历史记录）
    await families.leave_family(db, owner, now)
    assert await families.get_membership(db, owner) is None
    assert (await families.get_family(db, fid))["owner_user_id"] == parent  # 转给最早加入的成员
    assert (await families.list_log(db, fid))[0]["title"] == last_before  # 主动退出不写家庭消息
    await families.leave_family(db, parent, now)
    await families.leave_family(db, child, now)
    assert await families.get_family(db, fid) is None  # 最后一人离开即解散
    assert await families.list_log(db, fid) == []
    with pytest.raises(FamilyError):
        await families.leave_family(db, child, now)


async def test_delete_account(db):
    now = 1_000_000
    owner, parent, child, fid = await _family_with_members(db, now)
    await db.execute(
        "INSERT INTO devices (device_id, user_id, last_seen_at) VALUES ('dev-9', ?, 1)", (child,))
    await families.delete_account(db, child, now)
    assert await users.get_user(db, child) is None
    assert await db.one("SELECT * FROM devices WHERE device_id = 'dev-9'") is None
    assert (await families.get_family(db, fid))["owner_user_id"] == owner
    await families.delete_account(db, owner, now)
    assert (await families.get_family(db, fid))["owner_user_id"] == parent


async def test_delete_account_clears_sos_responder(db):
    """注销账号时，被删用户担任响应者的 SOS 行 responder_id 置空（历史 SOS 保留）。"""
    now = 1_000_000
    owner, parent, child, fid = await _family_with_members(db, now)
    # 造一条 child 求助、parent 响应的 SOS（parent 即将被注销）
    sos_id = await db.execute(
        "INSERT INTO sos (family_id, user_id, state, responder_id, created_at) "
        "VALUES (?, ?, 'responded', ?, ?)", (fid, child, parent, now))
    await families.delete_account(db, parent, now)
    row = await db.one("SELECT responder_id, state FROM sos WHERE id = ?", (sos_id,))
    assert row == {"responder_id": None, "state": "responded"}
    assert await users.get_user(db, parent) is None


def test_settings_over_http(family_app):
    client, app = family_app
    owner_token, _ = sign_in(client, app, sub="owner", name={"givenName": "小明"})
    code = call(client, "/api/v1/family/create", {"role": "child", "home": HOME},
                token=owner_token).json()["result"]["family"]["inviteCode"]
    member_token, member_id = sign_in(client, app, sub="member", name={"givenName": "妈妈"})
    grant(client, member_token)
    r = call(client, "/api/v1/family/join", {"code": code, "role": "parent"}, token=member_token).json()["result"]
    member_name = r["me"]["nickname"]

    # 个人信息：不要求订阅
    r = call(client, "/api/v1/family/members/me", {"displayName": "母亲大人", "phone": "13800000000"},
             token=member_token)
    assert r.json()["result"]["displayName"] == "母亲大人"
    assert call(client, "/api/v1/family/members/me", {"displayName": ""},
                token=member_token).json()["code"] == 9028

    # 家庭设置：未订阅 9020；订阅后仅创建者可改
    assert call(client, "/api/v1/family/update", {"name": "新家"}, token=owner_token).json()["code"] == 9020
    grant(client, owner_token)
    assert call(client, "/api/v1/family/update", {"name": "新家"}, token=member_token).json()["code"] == 9025
    assert call(client, "/api/v1/family/update", {"name": "新家"}, token=owner_token).json()["result"][
        "family"]["name"] == "新家"
    snap = call(client, "/api/v1/family/inactivity", {"enabled": True, "hours": 8, "sendMessage": False,
                                                      "message": ""}, token=owner_token).json()["result"]
    assert snap["family"]["inactivity"] == {"enabled": True, "hours": 8, "sendMessage": False, "message": ""}

    # 家庭消息：倒序
    titles = [x["title"] for x in call(client, "/api/v1/family/log", token=member_token).json()["result"]]
    # 加入消息用系统分配的家庭昵称（用户X1Y2Z 格式）
    assert titles[:3] == ["久未出门提醒已更新", "家庭名称已修改", f"{member_name}加入了家庭"]

    # 移出成员
    snap = call(client, "/api/v1/family/members/remove", {"userId": member_id},
                token=owner_token).json()["result"]
    assert snap["family"]["memberCount"] == 1
    assert call(client, "/api/v1/family/bootstrap", token=member_token).json()["result"]["snapshot"] is None

    # 退出（创建者独自退出即解散）与注销（之后令牌失效）
    assert call(client, "/api/v1/family/leave", token=owner_token).json()["ok"] is True
    assert call(client, "/api/v1/family/bootstrap", token=owner_token).json()["result"]["snapshot"] is None
    assert call(client, "/api/v1/family/account/delete", token=member_token).json()["ok"] is True
    assert call(client, "/api/v1/family/bootstrap", token=member_token).json()["code"] == 9021


def test_log_pagination_over_http(family_app):
    """/api/v1/family/log：limit 截断每页条数（≤100），before 只返回更早的项。"""
    import asyncio

    client, app = family_app
    token, _ = sign_in(client, app, sub="log-owner")
    r = call(client, "/api/v1/family/create", {"role": "child"}, token=token)
    fid = r.json()["result"]["family"]["id"]

    async def seed():
        db = app.state.family_db
        for i in range(105):
            await db.execute(
                "INSERT INTO family_log (family_id, title, detail, created_at) VALUES (?, ?, '', ?)",
                (fid, f"日志{i}", 1_000_000 + i))

    asyncio.run(seed())

    page = call(client, "/api/v1/family/log", {"limit": 500}, token=token).json()["result"]
    assert len(page) == 100  # limit 封顶 100，超过按 100 取
    assert page[0]["createdAt"] == 1_000_000 + 104  # 最新在前
    small = call(client, "/api/v1/family/log", {"limit": 2}, token=token).json()["result"]
    assert len(small) == 2 and small[0]["createdAt"] == 1_000_000 + 104
    older = call(client, "/api/v1/family/log", {"before": page[0]["createdAt"], "limit": 500},
                 token=token).json()["result"]
    assert older[0]["createdAt"] == 1_000_000 + 103  # 游标之前那条最新的
    assert all(x["createdAt"] < page[0]["createdAt"] for x in older)
