"""V4.12.2 成员资料：家庭昵称（user-code-v1）与系统头像分配、本人改名。"""
import re

import pytest

from app.errors import CODE_BUSINESS_INVALID, FamilyError
from app.family import families, profile_rules
from tests.family_helpers import HOME, call, family_with_parent, grant, make_user, rename_nickname, sign_in


# ———————————————— 昵称规则（纯函数） ————————————————

def test_next_name_format():
    taken = set()
    for _ in range(200):
        n = profile_rules.next_name(taken)
        assert re.fullmatch(r"用户(?=.*[A-Z])(?=.*\d)[A-Z0-9]{5}", n["nickname"])
        assert n["nicknameKey"] == n["nickname"].lower()
        taken.add(n["nicknameKey"])


def _rng_for(code: str):
    """返回一个恒定产出 code 的 rng（每 5 次一个周期）。"""
    idx = [profile_rules.NICKNAME_ALPHABET.index(c) / 36 + 0.001 for c in code]
    it = iter(idx * 100)
    return lambda: next(it)


def test_next_name_dedupes_within_family_and_retry_limit():
    # 恒定抽到 AAAAA：不满足「至少 1 数字」，32 轮全部无效 → 放弃
    with pytest.raises(profile_rules.RuleError) as ei:
        profile_rules.next_name(set(), _rng_for("AAAAA"))
    assert ei.value.code == profile_rules.RuleError.NAME_RETRY_LIMIT
    # 恒定抽到 AAAA1：有效
    fixed = profile_rules.next_name(set(), _rng_for("AAAA1"))
    assert fixed["nickname"] == "用户AAAA1"
    # 该码已被占用：恒定随机源下 32 轮都撞，放弃
    with pytest.raises(profile_rules.RuleError) as ei:
        profile_rules.next_name({fixed["nicknameKey"]}, _rng_for("AAAA1"))
    assert ei.value.code == profile_rules.RuleError.NAME_RETRY_LIMIT
    # 真实随机源下 6 人家庭几乎不会撞；200 次全部得到唯一值
    taken, names = set(), set()
    for _ in range(200):
        n = profile_rules.next_name(taken)
        taken.add(n["nicknameKey"])
        names.add(n["nickname"])
    assert len(names) == 200


def test_validate_name_rules():
    ok = profile_rules.validate_name("  小明 ", set())
    assert ok == {"nickname": "小明", "nicknameKey": "小明"}
    assert profile_rules.validate_name("ＡＢＣ１２３", set())["nicknameKey"] == "abc123"  # NFKC + 小写
    assert profile_rules.validate_name("一" * 10, set())["nickname"] == "一" * 10
    for bad in ("", "   ", None, 123, "a\nb", "a\u200bb", "\u202eabc"):
        with pytest.raises(profile_rules.RuleError) as ei:
            profile_rules.validate_name(bad, set())
        assert ei.value.code == profile_rules.RuleError.INVALID_NAME
    with pytest.raises(profile_rules.RuleError) as ei:
        profile_rules.validate_name("一" * 11, set())
    assert ei.value.code == profile_rules.RuleError.TOO_LONG
    with pytest.raises(profile_rules.RuleError) as ei:  # 大小写、全半角不敏感的重名
        profile_rules.validate_name("ABC", {"abc"})
    assert ei.value.code == profile_rules.RuleError.NAME_TAKEN
    assert profile_rules.validate_name("ABC", {"abc"}, reject_duplicate=False)["nickname"] == "ABC"


# ———————————————— 头像规则（纯函数） ————————————————

def test_pick_avatar_avoids_taken_and_raises_when_exhausted():
    taken = set()
    for _ in range(3):
        a = profile_rules.pick_avatar("mother", taken)
        assert a["avatarSource"] == "catalog" and a["avatarGroup"] == "mother"
        assert a["avatarId"] in profile_rules.AVATARS["mother"] and a["avatarId"] not in taken
        taken.add(a["avatarId"])
    with pytest.raises(profile_rules.RuleError) as ei:
        profile_rules.pick_avatar("mother", taken)
    assert ei.value.code == profile_rules.RuleError.GROUP_EXHAUSTED
    with pytest.raises(profile_rules.RuleError) as ei:
        profile_rules.pick_avatar(None, set())
    assert ei.value.code == profile_rules.RuleError.GROUP_UNKNOWN


def test_pick_avatar_with_fallback_uses_placeholder():
    """分类缺失 / 同类耗尽 → 文字占位，序号取本家庭 1–6 首个空闲位。"""
    active = [{"placeholderSlot": 1}, {"placeholderSlot": 2}, {"placeholderSlot": 4}]
    r = profile_rules.pick_avatar_with_fallback(None, set(), active)
    assert (r["avatarSource"], r["avatarId"], r["placeholderSlot"], r["avatarReason"]) == (
        "placeholder", None, 3, profile_rules.RuleError.GROUP_UNKNOWN)
    r = profile_rules.pick_avatar_with_fallback("son", set(profile_rules.AVATARS["son"]), active)
    assert (r["avatarSource"], r["placeholderSlot"], r["avatarReason"]) == (
        "placeholder", 3, profile_rules.RuleError.GROUP_EXHAUSTED)


def test_map_group_requires_role_match():
    assert profile_rules.map_group("parent", "mother") == "mother"
    assert profile_rules.map_group("parent", "father") == "father"
    assert profile_rules.map_group("child", "son") == "son"
    assert profile_rules.map_group("child", "daughter") == "daughter"
    assert profile_rules.map_group("child", "mother") is None  # 不匹配：不猜性别，走占位
    assert profile_rules.map_group("parent", "") is None
    assert profile_rules.map_group("parent", None) is None
    assert profile_rules.map_group("parent", "grandma") is None


# ———————————————— 业务层：建家 / 入家分配 ————————————————

async def test_create_and_join_assign_unique_nickname_and_avatar(db):
    owner = await make_user(db, name="小明", now=1)
    snap = await families.create_family(db, owner, "child", None, HOME, 1, group="son")
    me = snap["me"]
    assert re.fullmatch(r"用户[A-Z0-9]{5}", me["nickname"])
    assert (me["avatarSource"], me["avatarGroup"], me["nicknameRevision"]) == ("catalog", "son", 1)
    assert me["avatarId"] in profile_rules.AVATARS["son"]
    code = snap["family"]["inviteCode"]
    fid = snap["family"]["id"]
    # 再进 5 人：前 4 个是 son，后 1 个是 father。son 池 3 张：创建者 + i=0,1 各一张；
    # i=2、i=3 是第 4、5 个 son → 文字占位，序号 1、2；father 池独立不受影响。昵称全不重复。
    ids = []
    for i in range(5):
        uid = await make_user(db, name=f"家人{i}", now=10 + i)
        s = await families.join_family(db, uid, code, "child" if i < 4 else "parent", 20 + i,
                                       group="son" if i < 4 else "father")
        assert s["me"]["nickname"].startswith("用户")
        ids.append((s["me"]["nickname"], s["me"]["avatarId"], s["me"]["avatarSource"], s["me"]["placeholderSlot"]))
    names = [me["nickname"]] + [x[0] for x in ids]
    assert len(set(names)) == 6  # 家庭内昵称不重复
    assert len({me["avatarId"], ids[0][1], ids[1][1]}) == 3  # 前 3 个 son 各不同
    assert ids[2][1] is None and ids[2][2] == "placeholder" and ids[2][3] == 1  # 第 4 个 son 占位
    assert ids[3][1] is None and ids[3][3] == 2  # 第 5 个 son 占位
    assert ids[4][1] in profile_rules.AVATARS["father"]  # father 池独立
    members = await families.list_members(db, fid, owner, owner)
    assert all(m["nickname"] for m in members)
    assert [m["nicknameRevision"] for m in members] == [1] * 6


async def test_join_without_group_or_mismatch_uses_placeholder(db):
    owner = await make_user(db, now=1)
    snap = await families.create_family(db, owner, "child", None, HOME, 1)  # 没传 group
    assert snap["me"]["avatarSource"] == "placeholder" and snap["me"]["placeholderSlot"] == 1
    code = snap["family"]["inviteCode"]
    u2 = await make_user(db, now=2)
    s2 = await families.join_family(db, u2, code, "parent", 3, group="son")  # role 与 group 不匹配
    assert (s2["me"]["avatarSource"], s2["me"]["placeholderSlot"]) == ("placeholder", 2)
    u3 = await make_user(db, now=3)
    s3 = await families.join_family(db, u3, code, "parent", 4, group="father")
    assert s3["me"]["avatarId"] in profile_rules.AVATARS["father"]


async def test_different_families_may_share_nickname(db):
    a = await make_user(db, now=1)
    b = await make_user(db, now=2)
    sa = await families.create_family(db, a, "child", None, HOME, 1, group="son", rng=_rng_for("AAAA1"))
    sb = await families.create_family(db, b, "child", None, HOME, 2, group="son", rng=_rng_for("AAAA1"))
    assert sa["me"]["nickname"] == sb["me"]["nickname"] == "用户AAAA1"  # 不同家庭允许重名


async def test_snapshot_me_and_members_carry_profile(db):
    owner, parent, fid = await family_with_parent(db)
    snap = await families.snapshot(db, owner, 1)
    assert snap["me"]["nickname"] == "小明" and snap["me"]["nicknameRevision"] == 1
    assert snap["me"]["avatarId"] in profile_rules.AVATARS["son"]
    by_id = {m["userId"]: m for m in snap["members"]}
    assert by_id[parent]["nickname"] == "妈妈" and by_id[parent]["avatarGroup"] == "mother"
    assert by_id[owner]["displayName"] == "小明"  # 账号称呼保留


# ———————————————— 业务层：本人改名 ————————————————

async def test_rename_nickname_rules(db):
    owner, parent, fid = await family_with_parent(db)
    snap = await families.rename_nickname(db, parent, {"nickname": "母亲大人"}, 10)
    me = snap["me"]
    assert (me["nickname"], me["nicknameRevision"], me["avatarId"]) == ("母亲大人", 2, me["avatarId"])  # 头像不变
    row = await db.one("SELECT nickname_source, nickname_key FROM members WHERE user_id = ?", (parent,))
    assert (row["nickname_source"], row["nickname_key"]) == ("manual", "母亲大人")
    log = await families.list_log(db, fid)
    assert (log[0]["title"], log[0]["detail"]) == ("妈妈将家庭昵称修改为「母亲大人」", "成员改名")
    # 同值：直接成功、不加版本、不记消息
    snap = await families.rename_nickname(db, parent, {"nickname": " 母亲大人 "}, 11)
    assert snap["me"]["nicknameRevision"] == 2 and len(await families.list_log(db, fid)) == len(log)
    # 重名（大小写不敏感）
    await families.rename_nickname(db, owner, {"nickname": "Leo"}, 12)
    with pytest.raises(FamilyError) as ei:
        await families.rename_nickname(db, parent, {"nickname": "leo"}, 13)
    assert ei.value.code == CODE_BUSINESS_INVALID and "已有这个昵称" in ei.value.msg
    for bad in ("", "   ", "一" * 11, None):
        with pytest.raises(FamilyError):
            await families.rename_nickname(db, parent, {"nickname": bad}, 14)
    # 版本冲突
    with pytest.raises(FamilyError) as ei:
        await families.rename_nickname(db, parent, {"nickname": "爸爸", "expectedRevision": 1}, 15)
    assert "其他设备" in ei.value.msg
    # 不在家庭中
    loner = await make_user(db, now=1)
    with pytest.raises(FamilyError):
        await families.rename_nickname(db, loner, {"nickname": "x"}, 16)
    # 退出后重新入家：重新分配（不复用旧手改名）
    await families.leave_family(db, parent, 20)
    code = (await families.get_family(db, fid))["invite_code"]
    s = await families.join_family(db, parent, code, "parent", 21, group="mother")
    assert re.fullmatch(r"用户[A-Z0-9]{5}", s["me"]["nickname"]) and s["me"]["nicknameRevision"] == 1


async def test_rename_does_not_rewrite_history(db):
    """改名不回溯：之前写的家庭消息保持原昵称。"""
    owner, parent, fid = await family_with_parent(db)
    before = [x["title"] for x in await families.list_log(db, fid)]
    await families.rename_nickname(db, parent, {"nickname": "老妈"}, 10)
    after = [x["title"] for x in await families.list_log(db, fid)]
    assert after[1:] == before  # 旧记录不变，只在最前面新增一条


# ———————————————— HTTP ————————————————

def test_nickname_over_http(family_app):
    client, app = family_app
    owner_token, owner_id = sign_in(client, app, sub="owner", name={"givenName": "小明"})
    code = call(client, "/api/v1/family/create", {"role": "child", "home": HOME, "group": "son"},
                token=owner_token).json()["result"]["family"]["inviteCode"]
    member_token, member_id = sign_in(client, app, sub="member", name={"givenName": "妈妈"})
    grant(client, member_token)
    r = call(client, "/api/v1/family/join", {"code": code, "role": "parent", "group": "mother"},
             token=member_token).json()["result"]
    assert r["me"]["avatarId"] in profile_rules.AVATARS["mother"]
    # 改名不要求订阅；建家者未订阅也能改
    me = call(client, "/api/v1/family/members/me/nickname", {"nickname": "大宝", "expectedRevision": 1},
              token=owner_token).json()["result"]["me"]
    assert (me["nickname"], me["nicknameRevision"]) == ("大宝", 2)
    body = call(client, "/api/v1/family/members/me/nickname", {"nickname": "大宝"}, token=member_token).json()
    assert body["code"] == 9028 and "已有这个昵称" in body["message"]
    # 缺少 nickname 字段
    assert call(client, "/api/v1/family/members/me/nickname", {}, token=member_token).json()["code"] == 9028
    # 成员列表与 bootstrap 同步
    boot = call(client, "/api/v1/family/bootstrap", token=owner_token).json()["result"]
    assert boot["snapshot"]["me"]["nickname"] == "大宝"
    assert {m["nickname"] for m in boot["snapshot"]["members"]} >= {"大宝"}
    assert all(m["avatarId"] for m in boot["snapshot"]["members"])
