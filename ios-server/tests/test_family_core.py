"""家庭核心：建家、查邀请码、加入、邀请码、快照。"""
import re

import pytest

from app.errors import (CODE_ALREADY_IN_FAMILY, CODE_BUSINESS_INVALID, CODE_FAMILY_FULL,
                        CODE_FORBIDDEN, CODE_INVITE_CODE_INVALID, FamilyError)
from app.family import families
from tests.family_helpers import HOME, call, grant, make_user, sign_in


async def test_create_family_makes_owner_and_home(db):
    now = 1_000_000
    uid = await make_user(db, name="小明", now=now)
    snap = await families.create_family(db, uid, "child", None, HOME, now)
    fam = snap["family"]
    assert fam["isOwner"] is True and fam["myRole"] == "child" and fam["name"] == "我的家庭"
    assert fam["memberCount"] == 1 and len(fam["inviteCode"]) == 6
    assert snap["places"] == [{"id": 1, "name": "家", "address": "", "lat": 31.23, "lng": 121.47,
                               "radius": 200, "isHome": True}]
    assert snap["members"][0]["isSelf"] is True and snap["members"][0]["latest"] is None
    assert (await families.list_log(db, fam["id"]))[0]["title"] == "创建了「我的家庭」"


async def test_create_family_without_location_leaves_home_unset(db):
    now = 1_000_000
    uid = await make_user(db, now=now)
    snap = await families.create_family(db, uid, "parent", "", None, now)
    assert snap["places"][0]["lat"] is None and snap["places"][0]["lng"] is None


async def test_create_family_rejects_bad_role_and_second_family(db):
    now = 1_000_000
    uid = await make_user(db, now=now)
    with pytest.raises(FamilyError) as ei:
        await families.create_family(db, uid, "grandma", None, None, now)
    assert ei.value.code == CODE_BUSINESS_INVALID
    await families.create_family(db, uid, "child", None, None, now)
    with pytest.raises(FamilyError) as ei:
        await families.create_family(db, uid, "child", None, None, now)
    assert ei.value.code == CODE_ALREADY_IN_FAMILY


async def test_join_family_rules(db):
    now = 1_000_000
    owner = await make_user(db, name="小明", now=now)
    snap = await families.create_family(db, owner, "child", "幸福一家", HOME, now)
    fid, code = snap["family"]["id"], snap["family"]["inviteCode"]
    with pytest.raises(FamilyError) as ei:
        await families.join_family(db, owner, code, "parent", now)  # 自己的家庭不能再加入
    assert ei.value.code == CODE_ALREADY_IN_FAMILY
    for bad in ("000000", "12ab56", None):
        with pytest.raises(FamilyError) as ei:
            await families.join_family(db, owner, bad, "parent", now)
        assert ei.value.code == CODE_INVITE_CODE_INVALID
    others = [await make_user(db, name=f"家人{i}", now=now) for i in range(5)]
    for i, uid in enumerate(others):
        snap = await families.join_family(db, uid, code, "parent" if i % 2 == 0 else "child", now + i)
    assert snap["family"]["memberCount"] == 6
    extra = await make_user(db, name="第七人", now=now)
    with pytest.raises(FamilyError) as ei:
        await families.join_family(db, extra, code, "child", now)
    assert ei.value.code == CODE_FAMILY_FULL
    with pytest.raises(FamilyError) as ei:
        await families.invite_info(db, owner)
    assert ei.value.code == CODE_FAMILY_FULL
    titles = [x["title"] for x in await families.list_log(db, fid)]
    # V4.12.2：入家即分配系统昵称（用户 + 5 位大写字母/数字，至少 1 字母 1 数字）
    assert re.fullmatch(r"用户[A-Z0-9]{5}加入了家庭", titles[0]) and titles[-1] == "创建了「幸福一家」"
    assert len({m["nickname"] for m in await families.list_members(db, fid, owner, owner)}) == 6  # 家庭内不重名


async def test_snapshot_hides_invite_code_and_gates_invite(db):
    now = 1_000_000
    owner = await make_user(db, name="小明", now=now)
    snap = await families.create_family(db, owner, "child", None, HOME, now)
    code = snap["family"]["inviteCode"]
    member = await make_user(db, name="妈妈", now=now)
    joined = await families.join_family(db, member, code, "parent", now + 1)
    assert joined["family"]["inviteCode"] == "" and joined["family"]["isOwner"] is False
    assert joined["members"][1]["latest"] is None  # 父母成员尚无位置上报
    assert await families.invite_info(db, owner) == {"code": code, "memberCount": 2}
    with pytest.raises(FamilyError) as ei:
        await families.invite_info(db, member)
    assert ei.value.code == CODE_FORBIDDEN
    assert await families.lookup(db, code) == {"familyName": "我的家庭", "memberCount": 2}


def test_create_and_join_over_http(family_app):
    client, app = family_app
    owner_token, _ = sign_in(client, app, sub="owner", name={"givenName": "小明"})
    r = call(client, "/api/v1/family/create", {"role": "child", "home": HOME}, token=owner_token)
    assert r.json()["ok"] is True
    code = r.json()["result"]["family"]["inviteCode"]
    assert call(client, "/api/v1/family/lookup", {"code": "000000"}).json()["code"] == 9023
    assert call(client, "/api/v1/family/lookup", {"code": code}).json()["result"] == {
        "familyName": "我的家庭", "memberCount": 1}
    member_token, _ = sign_in(client, app, sub="member", name={"givenName": "妈妈"})
    join = {"code": code, "role": "parent"}
    assert call(client, "/api/v1/family/join", join, token=member_token).json()["code"] == 9020
    grant(client, member_token)
    r = call(client, "/api/v1/family/join", join, token=member_token)
    assert r.json()["ok"] is True
    members = r.json()["result"]["members"]
    # V4.12.2：成员列表带系统分配的家庭昵称（不是 Apple 登录名）
    assert [m["nickname"] for m in members] == ["用户A2D34", "用户B5E6F"] or all(
        re.fullmatch(r"用户[A-Z0-9]{5}", m["nickname"]) for m in members)
    assert [m["displayName"] for m in members] == ["小明", "妈妈"]  # 账号称呼保留
    assert members[1]["role"] == "parent"
    boot = call(client, "/api/v1/family/bootstrap", token=owner_token).json()["result"]
    # bootstrap.snapshot 是家庭快照，人数在快照的 family 子对象里
    assert boot["snapshot"]["family"]["memberCount"] == 2 and boot["entitlement"]["state"] == "none"
    # 未订阅的创建者拿不到邀请码；订阅后可取；普通成员即使已订阅也无权
    assert call(client, "/api/v1/family/invite", token=owner_token).json()["code"] == 9020
    grant(client, owner_token)
    assert call(client, "/api/v1/family/invite", token=owner_token).json()["result"] == {
        "code": code, "memberCount": 2}
    assert call(client, "/api/v1/family/invite", token=member_token).json()["code"] == 9025


async def test_create_family_validates_name_and_home(db):
    now = 1_000_000
    uid = await make_user(db, now=now)
    with pytest.raises(FamilyError) as ei:  # 只给了一个坐标
        await families.create_family(db, uid, "child", None, {"lat": 31.23}, now)
    assert ei.value.code == CODE_BUSINESS_INVALID
    snap = await families.create_family(db, uid, "child", "一" * 12, None, now)  # 12 个字可以
    assert snap["family"]["name"] == "一" * 12
    other = await make_user(db, now=now)
    with pytest.raises(FamilyError) as ei:  # 13 个字不行
        await families.create_family(db, other, "child", "一" * 13, None, now)
    assert ei.value.code == CODE_BUSINESS_INVALID


async def test_join_rechecks_capacity_inside_transaction(db, monkeypatch):
    """满员判断必须在事务里再做一次：并发加入时，后来者要拿到 9026，而不是挤成第 7 人。"""
    now = 1_000_000
    owner = await make_user(db, name="小明", now=now)
    code = (await families.create_family(db, owner, "child", None, HOME, now))["family"]["inviteCode"]
    for i in range(5):
        uid = await make_user(db, name=f"家人{i}", now=now)
        await families.join_family(db, uid, code, "child", now)  # 现在 6 人
    real = families.member_count

    async def stale_outside_tx(db_, family_id):
        n = await real(db_, family_id)
        return n if db_._tx_owner is not None else n - 1  # 事务外看到的是并发者提交前的旧值

    monkeypatch.setattr(families, "member_count", stale_outside_tx)
    late = await make_user(db, name="第七人", now=now)
    with pytest.raises(FamilyError) as ei:
        await families.join_family(db, late, code, "child", now)
    assert ei.value.code == CODE_FAMILY_FULL


async def test_create_rechecks_membership_inside_transaction(db, monkeypatch):
    """「已在家庭中」的判断必须在事务里做：并发建家时后来者拿 9024，而不是撞唯一约束变成 9000。"""
    now = 1_000_000
    uid = await make_user(db, now=now)
    real = families.get_membership

    async def stale_outside_tx(db_, user_id):
        row = await real(db_, user_id)
        if db_._tx_owner is None:
            return None  # 事务外：假装还没加入
        return row or {"user_id": user_id, "family_id": 1, "role": "child", "joined_at": 1,
                       "owner_user_id": user_id}

    monkeypatch.setattr(families, "get_membership", stale_outside_tx)
    with pytest.raises(FamilyError) as ei:
        await families.create_family(db, uid, "child", None, None, now)
    assert ei.value.code == CODE_ALREADY_IN_FAMILY


async def test_join_family_dissolved_between_lookup_and_write_returns_9023(db, monkeypatch):
    """家庭在查码之后、写入之前被并发解散 → 9023（邀请码无效），不能撞外键变成 9000。"""
    now = 1_000_000
    owner = await make_user(db, name="小明", now=now)
    snap = await families.create_family(db, owner, "child", "幸福一家", HOME, now)
    fid, code = snap["family"]["id"], snap["family"]["inviteCode"]
    member = await make_user(db, name="妈妈", now=now)
    # 并发解散已提交：家庭行没了（成员等按外键级联删除），用户还在
    await db.execute("DELETE FROM families WHERE id = ?", (fid,))
    real = families._family_by_code

    async def stale_outside_tx(db_, code_):
        # 事务外直接返回解散前提交的旧快照（模拟旧实现「查码在事务外」读到的过期数据）；
        # 事务里则按当前数据查询——查不到就由 _family_by_code 自己抛 9023
        if db_._tx_owner is None:
            return {"id": fid, "name": "幸福一家", "invite_code": code, "owner_user_id": owner,
                    "inactivity_enabled": 1, "inactivity_hours": 12, "inactivity_send_msg": 1,
                    "inactivity_message": "", "created_at": now}
        return await real(db_, code_)

    monkeypatch.setattr(families, "_family_by_code", stale_outside_tx)
    with pytest.raises(FamilyError) as ei:
        await families.join_family(db, member, code, "parent", now)
    assert ei.value.code == CODE_INVITE_CODE_INVALID
    assert await db.one("SELECT * FROM members WHERE user_id = ?", (member,)) is None


async def test_list_log_pagination(db):
    """家庭消息分页：limit 截取每页条数，before 游标只返回更早的项。"""
    now = 1_000_000
    uid = await make_user(db, now=now)
    snap = await families.create_family(db, uid, "child", None, None, now)
    fid = snap["family"]["id"]
    for i in range(5):  # 与建家那条共 6 条，created_at 递增
        await db.execute(
            "INSERT INTO family_log (family_id, title, detail, created_at) VALUES (?, ?, '', ?)",
            (fid, f"第{i}条", now + i))
    page = await families.list_log(db, fid, 0, 3)
    assert [x["title"] for x in page] == ["第4条", "第3条", "第2条"]  # 最新在前
    older = await families.list_log(db, fid, page[-1]["createdAt"], 50)
    assert [x["title"] for x in older] == ["第1条", "第0条", "创建了「我的家庭」"]
    assert all(x["createdAt"] < page[-1]["createdAt"] for x in older)
    assert await families.list_log(db, fid, 0, 2) == page[:2]
