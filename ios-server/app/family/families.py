"""家庭、成员与快照。"""
import json
from typing import Any, Optional

from app.errors import (CODE_ALREADY_IN_FAMILY, CODE_BUSINESS_INVALID, CODE_FAMILY_FULL,
                        CODE_FORBIDDEN, CODE_INVITE_CODE_INVALID, FamilyError)
from app.family import entitlement, profile_rules
from app.family.db import Database
from app.family.invite import CODE_RE, generate_invite_code
from app.family.users import get_user, public as public_user
from app.family import users

MAX_MEMBERS = 6
MAX_PLACES = 5
ALLOWED_RADII = (100, 200, 300, 500)
ALLOWED_INACTIVITY_HOURS = (8, 12, 24, 36)
DEFAULT_FAMILY_NAME = "我的家庭"
DEFAULT_HOME_RADIUS_M = 200
LEGACY_NAME = "家人"  # 匿名建号时的账号占位称呼（不是家庭昵称）


async def get_family(db: Database, family_id: int) -> Optional[dict]:
    return await db.one("SELECT * FROM families WHERE id = ?", (family_id,))


async def member_count(db: Database, family_id: int) -> int:
    row = await db.one("SELECT COUNT(*) AS n FROM members WHERE family_id = ?", (family_id,))
    return row["n"]


async def get_membership(db: Database, user_id: int) -> Optional[dict]:
    """用户 → 家庭成员关系（含家庭 id、角色、创建者 id）；未加入家庭返回 None。"""
    return await db.one(
        """SELECT m.user_id, m.family_id, m.role, m.joined_at, f.owner_user_id
           FROM members m JOIN families f ON f.id = m.family_id
           WHERE m.user_id = ?""", (user_id,))


async def _active_members(db: Database, family_id: int) -> list:
    """当前家庭有效成员的资料行（昵称/头像占用判定用）。"""
    return await db.all(
        "SELECT user_id, role, nickname, nickname_key, avatar_id, placeholder_slot FROM members "
        "WHERE family_id = ?", (family_id,))


async def assign_profile(db: Database, family_id: int, user_id: int, role: str, group: Any,
                         now: int, rng=None) -> dict:
    """为新成员分配家庭昵称与系统头像（建家/入家事务内调用）。

    昵称按 user-code-v1 生成、家庭内去重；头像按可信 group 在同类池随机、家庭内避重；
    分类缺失或同类耗尽走文字占位（不阻塞入家）。两者相互独立。
    """
    active = await _active_members(db, family_id)
    taken_names = {m["nickname_key"] for m in active if m["nickname_key"]}
    name = profile_rules.next_name(taken_names, rng)
    taken_avatars = {m["avatar_id"] for m in active if m["avatar_id"]}
    avatar = profile_rules.pick_avatar_with_fallback(
        profile_rules.map_group(role, group if isinstance(group, str) else None),
        taken_avatars, active, rng)
    await db.execute(
        """INSERT INTO members (family_id, user_id, role, joined_at, nickname, nickname_key,
                                 nickname_source, nickname_rule_version, nickname_revision,
                                 avatar_group, avatar_id, avatar_source, placeholder_slot)
           VALUES (?, ?, ?, ?, ?, ?, 'generated', ?, 1, ?, ?, ?, ?)""",
        (family_id, user_id, role, now, name["nickname"], name["nicknameKey"],
         profile_rules.NICKNAME_RULE_VERSION, avatar["avatarGroup"] or "", avatar["avatarId"] or "",
         avatar["avatarSource"], avatar.get("placeholderSlot") or 0))
    return {"nickname": name["nickname"], **avatar}


async def add_log(db: Database, family_id: int, title: str, detail: str, now: int) -> None:
    """写一条家庭消息（成员与设置变动记录），同时 families.version +1（V6）。

    version 是「删除家庭」确认窗的乐观并发令牌（开发规格 04 G 组 RELOAD）：凡是改变
    成员名单 / 资料 / 规则的操作都经本函数写家庭消息，所以在此处统一 +1 等价于
    「客户端看到确认窗后家庭发生过任何变更」。调用方须在事务内（既有约定不变）。
    """
    await db.execute(
        "INSERT INTO family_log (family_id, title, detail, created_at) VALUES (?, ?, ?, ?)",
        (family_id, title, detail or "", now))
    await db.execute("UPDATE families SET version = version + 1 WHERE id = ?", (family_id,))


async def list_log(db: Database, family_id: int, before: int = 0, limit: int = 50) -> list:
    """家庭消息，按写入顺序倒序（后写的在前）。before 为游标（created_at 毫秒），0 表示从头。"""
    if before:
        rows = await db.all(
            "SELECT id, title, detail, created_at FROM family_log "
            "WHERE family_id = ? AND created_at < ? ORDER BY id DESC LIMIT ?",
            (family_id, before, limit))
    else:
        rows = await db.all(
            "SELECT id, title, detail, created_at FROM family_log WHERE family_id = ? "
            "ORDER BY id DESC LIMIT ?", (family_id, limit))
    return [{"id": r["id"], "title": r["title"], "detail": r["detail"], "createdAt": r["created_at"]}
            for r in rows]


async def list_members(db: Database, family_id: int, viewer_id: int, owner_user_id: int) -> list:
    """成员列表（父母成员带最新位置）；按加入顺序。

    每个成员带：家庭昵称 nickname（V4.12.2：系统生成或本人手改，家庭内唯一；老数据迁移前
    回落 displayName）、系统头像 avatarId（素材池 ID，客户端按 imageset 名加载；自选照片
    仍走 avatarUrl）、avatarSource（catalog/placeholder）与 placeholderSlot。
    """
    rows = await db.all(
        """SELECT u.id AS user_id, u.display_name, u.phone, u.avatar_key, m.role, m.joined_at,
                  m.nickname, m.nickname_source, m.nickname_revision,
                  m.avatar_group, m.avatar_id, m.avatar_source, m.placeholder_slot,
                  l.lat, l.lng, l.accuracy, l.ts AS loc_ts, l.inside_place_ids,
                  COALESCE(s.enabled, 1) AS loc_enabled
           FROM members m
           JOIN users u ON u.id = m.user_id
           LEFT JOIN member_location l ON l.user_id = m.user_id
           LEFT JOIN member_location_status s ON s.user_id = m.user_id
           WHERE m.family_id = ?
           ORDER BY m.joined_at, m.user_id""", (family_id,))
    out = []
    for r in rows:
        latest = None
        # 表 row 60：父母关闭定位（location/status 上报 enabled=0）→ latest 视为 nil，
        # 子女端统一落「暂时无法获取位置」提示卡（与关定位/失联/断网同口径）
        if r["role"] == "parent" and r["lat"] is not None and r["loc_enabled"]:
            latest = {"lat": r["lat"], "lng": r["lng"], "accuracy": r["accuracy"], "ts": r["loc_ts"],
                      "insidePlaceIds": json.loads(r["inside_place_ids"] or "[]")}
        out.append({"userId": r["user_id"], "displayName": r["display_name"], "phone": r["phone"],
                    "avatarUrl": users.avatar_url(r),
                    "nickname": r["nickname"] or r["display_name"],
                    "nicknameRevision": r["nickname_revision"],
                    "avatarId": r["avatar_id"] or None, "avatarGroup": r["avatar_group"] or "",
                    "avatarSource": r["avatar_source"] or "",
                    "placeholderSlot": r["placeholder_slot"] or 0,
                    "role": r["role"], "joinedAt": r["joined_at"],
                    "isOwner": r["user_id"] == owner_user_id, "isSelf": r["user_id"] == viewer_id,
                    "latest": latest})
    return out


async def list_places(db: Database, family_id: int) -> list:
    rows = await db.all(
        "SELECT id, name, address, lat, lng, radius_m, is_home FROM places "
        "WHERE family_id = ? ORDER BY is_home DESC, id", (family_id,))
    return [{"id": r["id"], "name": r["name"], "address": r["address"], "lat": r["lat"],
             "lng": r["lng"], "radius": r["radius_m"], "isHome": bool(r["is_home"])} for r in rows]


async def snapshot(db: Database, user_id: int, now: int) -> Optional[dict]:
    """当前用户视角的家庭快照；未加入家庭返回 None。邀请码只对创建者下发。

    me 在 users.public 基础上补家庭内资料：nickname（家庭昵称）、nicknameRevision、
    avatarId / avatarSource / placeholderSlot（系统头像分配结果）。
    """
    m = await get_membership(db, user_id)
    if m is None:
        return None
    fam = await get_family(db, m["family_id"])
    members = await list_members(db, fam["id"], user_id, fam["owner_user_id"])
    is_owner = fam["owner_user_id"] == user_id
    me = public_user(await get_user(db, user_id))
    mine = next((x for x in members if x["userId"] == user_id), None)
    if mine is not None:
        me.update(nickname=mine["nickname"], nicknameRevision=mine["nicknameRevision"],
                  avatarId=mine["avatarId"], avatarGroup=mine["avatarGroup"],
                  avatarSource=mine["avatarSource"], placeholderSlot=mine["placeholderSlot"])
    return {
        "serverTime": now,
        "me": me,
        "family": {
            "id": fam["id"], "name": fam["name"],
            "inviteCode": fam["invite_code"] if is_owner else "",
            "version": fam["version"],
            "memberCount": len(members), "isOwner": is_owner, "myRole": m["role"],
            "createdAt": fam["created_at"],
            "inactivity": {"enabled": bool(fam["inactivity_enabled"]),
                           "hours": fam["inactivity_hours"],
                           "sendMessage": bool(fam["inactivity_send_msg"]),
                           "message": fam["inactivity_message"]},
        },
        "places": await list_places(db, fam["id"]),
        "members": members,
    }


async def bootstrap(db: Database, user_id: int, now: int) -> dict:
    """启动引导：用户、家庭快照、待响应 SOS（不要求订阅）。"""
    user = await get_user(db, user_id)
    fam = await snapshot(db, user_id, now)
    pending = []
    if fam is not None:
        from app.family import sos  # 延迟导入：sos 依赖本模块，避免循环导入
        pending = [sos.to_public(r, user_id) for r in await sos.pending(db, fam["family"]["id"])]
    return {"user": public_user(user), "snapshot": fam, "pendingSos": pending,
            "entitlement": await entitlement.state(db, user_id, now)}


def _role(value: Any) -> str:
    if value not in ("parent", "child"):
        raise FamilyError(CODE_BUSINESS_INVALID, "请选择家庭身份")
    return value


def _family_name(value: Any) -> str:
    name = str(value or "").strip()
    if not 1 <= len(name) <= 12:
        raise FamilyError(CODE_BUSINESS_INVALID, "家庭名称需为 1–12 个字")
    return name


def coordinate(value: Any, lo: float, hi: float) -> Optional[float]:
    """经纬度取值：必须是 [lo, hi] 内的数字，否则视为缺失。"""
    try:
        v = float(value)
    except (TypeError, ValueError):
        return None
    return v if lo <= v <= hi else None


async def require_membership(db: Database, user_id: int) -> dict:
    """未加入家庭抛 9028。"""
    m = await get_membership(db, user_id)
    if m is None:
        raise FamilyError(CODE_BUSINESS_INVALID, "请先创建或加入家庭")
    return m


def require_owner(m: dict) -> None:
    """非家庭创建者抛 9025。"""
    if m["owner_user_id"] != m["user_id"]:
        raise FamilyError(CODE_FORBIDDEN, "仅家庭创建者可操作")


async def _family_by_code(db: Database, code: Any) -> dict:
    if not isinstance(code, str) or not CODE_RE.match(code):
        raise FamilyError(CODE_INVITE_CODE_INVALID, "邀请码无效，请核对后重试")
    fam = await db.one("SELECT * FROM families WHERE invite_code = ?", (code,))
    if fam is None:
        raise FamilyError(CODE_INVITE_CODE_INVALID, "邀请码无效，请核对后重试")
    return fam


async def lookup(db: Database, code: Any) -> dict:
    """凭邀请码查家庭名与人数（登录前校验用，不暴露其他信息）。"""
    fam = await _family_by_code(db, code)
    return {"familyName": fam["name"], "memberCount": await member_count(db, fam["id"])}


def _group(value: Any) -> Optional[str]:
    """头像四类：mother / father / son / daughter；缺失或非法按 None（走文字占位）。"""
    return value if isinstance(value, str) and value in profile_rules.AVATAR_GROUPS else None


async def create_family(db: Database, user_id: int, role: Any, name: Any, home: Any, now: int,
                        group: Any = None, rng=None) -> dict:
    """建家：创建者成为成员；默认「家」地点取入参坐标（没有则待设置）。不要求订阅。

    建家成功即在同一事务内分配家庭昵称与系统头像（V4.12.2）。group 为四类头像分类
    （mother/father/son/daughter），与 role 不匹配时按缺失走文字占位。rng 仅供测试注入。
    """
    role = _role(role)
    name = _family_name(name or DEFAULT_FAMILY_NAME)
    home = home if isinstance(home, dict) else {}
    lat = coordinate(home.get("lat"), -90, 90)
    lng = coordinate(home.get("lng"), -180, 180)
    if (lat is None) != (lng is None):
        raise FamilyError(CODE_BUSINESS_INVALID, "「家」的坐标不完整")
    group = _group(group)
    async with db.transaction():
        # 「已在家庭中」的判断放在事务里，和写入原子化：并发建家时后来者拿 9024，而不是撞唯一约束变 9000
        if await get_membership(db, user_id) is not None:
            raise FamilyError(CODE_ALREADY_IN_FAMILY, "你已在家庭中")
        code = await generate_invite_code(db)
        family_id = await db.execute(
            "INSERT INTO families (name, invite_code, owner_user_id, created_at) VALUES (?, ?, ?, ?)",
            (name, code, user_id, now))
        await assign_profile(db, family_id, user_id, role, group, now, rng)
        await db.execute(
            "INSERT INTO places (family_id, name, address, lat, lng, radius_m, is_home, created_at) "
            "VALUES (?, '家', '', ?, ?, ?, 1, ?)",
            (family_id, lat, lng, DEFAULT_HOME_RADIUS_M, now))
        await add_log(db, family_id, f"创建了「{name}」", "家庭已建立", now)
    return await snapshot(db, user_id, now)


async def join_family(db: Database, user_id: int, code: Any, role: Any, now: int,
                      group: Any = None, rng=None) -> dict:
    """凭邀请码加入：码有效 → 未加入其他家庭 → 未满员。订阅门控在路由层。

    加入成功即在同一事务内分配家庭昵称与系统头像（V4.12.2）。rng 仅供测试注入。
    """
    role = _role(role)
    group = _group(group)
    user = await get_user(db, user_id)
    async with db.transaction():
        # 邀请码查询放进事务：家庭在查码后、写入前被并发解散时，这里按当前数据回答 9023，
        # 而不是拿事务外的旧快照去插成员、撞外键变成 9000
        fam = await _family_by_code(db, code)
        # 「已在家庭」与「满员」判断放在事务里、写入前重做：并发加入时后来者拿 9024/9026，
        # 而不是都通过事务外的旧值检查把家庭挤超 6 人上限
        current = await get_membership(db, user_id)
        if current is not None:
            if current["family_id"] == fam["id"]:
                raise FamilyError(CODE_ALREADY_IN_FAMILY, "你已在这个家庭中")
            raise FamilyError(CODE_ALREADY_IN_FAMILY, "你已加入其他家庭，请先退出当前家庭")
        if await member_count(db, fam["id"]) >= MAX_MEMBERS:
            raise FamilyError(CODE_FAMILY_FULL, "家庭成员已满（最多 6 人）")
        profile = await assign_profile(db, fam["id"], user_id, role, group, now, rng)
        await add_log(db, fam["id"], f"{profile['nickname']}加入了家庭", fam["name"], now)
    return await snapshot(db, user_id, now)


async def invite_info(db: Database, user_id: int) -> dict:
    """邀请码与当前人数：仅创建者，且家庭未满。订阅门控在路由层。"""
    m = await require_membership(db, user_id)
    require_owner(m)
    n = await member_count(db, m["family_id"])
    if n >= MAX_MEMBERS:
        raise FamilyError(CODE_FAMILY_FULL, "家庭成员已满（最多 6 人）")
    fam = await get_family(db, m["family_id"])
    return {"code": fam["invite_code"], "memberCount": n}


def inactivity_summary(enabled: bool, hours: int, send: bool) -> str:
    """久未出门设置的摘要文案（家庭消息用）。"""
    if not enabled:
        return "已关闭"
    return f"{hours} 小时" + (" · 含关怀消息" if send else "")


async def update_name(db: Database, user_id: int, name: Any, now: int) -> dict:
    """改家庭名：仅创建者；写家庭消息。"""
    m = await require_membership(db, user_id)
    require_owner(m)
    new_name = _family_name(name)
    await db.execute("UPDATE families SET name = ? WHERE id = ?", (new_name, m["family_id"]))
    await add_log(db, m["family_id"], "家庭名称已修改", new_name, now)
    return await snapshot(db, user_id, now)


_NAME_ERRORS = {
    profile_rules.RuleError.INVALID_NAME: "请输入有效昵称",
    profile_rules.RuleError.TOO_LONG: "昵称最多 10 个字",
    profile_rules.RuleError.NAME_TAKEN: "家庭中已有这个昵称，请换一个",
}


async def rename_nickname(db: Database, user_id: int, payload: Any, now: int) -> dict:
    """本人改家庭昵称（V4.12.2）：免费、仅本人、家庭内不重名、同值无事件。

    请求 {nickname, expectedRevision}。expectedRevision 与当前不一致 → 9028 提示刷新
    （客户端先读最新再由本人决定是否重试）。成功 source=manual、revision+1，写 F09 家庭消息
    （首次系统分配不写）。历史消息正文与事件快照保持原值。
    """
    m = await require_membership(db, user_id)
    p = payload if isinstance(payload, dict) else {}
    row = await db.one("SELECT nickname, nickname_key, nickname_revision FROM members "
                       "WHERE family_id = ? AND user_id = ?", (m["family_id"], user_id))
    expected = p.get("expectedRevision")
    if expected is not None and str(expected) != str(row["nickname_revision"]):
        raise FamilyError(CODE_BUSINESS_INVALID, "昵称已在其他设备修改，请刷新后重试")
    raw = p.get("nickname")
    current_key = row["nickname_key"] or profile_rules.name_key(row["nickname"])
    if isinstance(raw, str) and profile_rules.name_key(raw) == current_key:
        return await snapshot(db, user_id, now)  # 同值直接成功，不改版本、不记消息
    others = await _active_members(db, m["family_id"])
    taken = {x["nickname_key"] or profile_rules.name_key(x["nickname"]) for x in others
             if x["user_id"] != user_id}
    try:
        data = profile_rules.validate_name(raw, taken, reject_duplicate=True)
    except profile_rules.RuleError as e:
        raise FamilyError(CODE_BUSINESS_INVALID, _NAME_ERRORS.get(e.code, "请输入有效昵称")) from None
    async with db.transaction():
        changed = await db.execute_rowcount(
            "UPDATE members SET nickname = ?, nickname_key = ?, nickname_source = 'manual', "
            "nickname_revision = nickname_revision + 1 "
            "WHERE family_id = ? AND user_id = ? AND nickname_revision = ?",
            (data["nickname"], data["nicknameKey"], m["family_id"], user_id, row["nickname_revision"]))
        if not changed:
            raise FamilyError(CODE_BUSINESS_INVALID, "昵称已在其他设备修改，请刷新后重试")
        await add_log(db, m["family_id"], f"{row['nickname']}将家庭昵称修改为「{data['nickname']}」",
                      "成员改名", now)
    return await snapshot(db, user_id, now)


async def set_inactivity(db: Database, user_id: int, payload: Any, now: int) -> dict:
    """久未出门提醒设置：仅创建者。"""
    m = await require_membership(db, user_id)
    require_owner(m)
    p = payload if isinstance(payload, dict) else {}
    enabled = bool(p.get("enabled", True))
    try:
        hours = int(p.get("hours", 12))
    except (TypeError, ValueError):
        hours = 0
    if hours not in ALLOWED_INACTIVITY_HOURS:
        raise FamilyError(CODE_BUSINESS_INVALID, "提醒时长仅支持 8/12/24/36 小时")
    send = bool(p.get("sendMessage", True))
    message = str(p.get("message") or "").strip()
    if len(message) > 80:
        raise FamilyError(CODE_BUSINESS_INVALID, "关怀消息不能超过 80 字")
    if enabled and send and not message:
        raise FamilyError(CODE_BUSINESS_INVALID, "开启关怀消息后，请填写自定义关怀消息内容")
    await db.execute(
        "UPDATE families SET inactivity_enabled = ?, inactivity_hours = ?, inactivity_send_msg = ?, "
        "inactivity_message = ? WHERE id = ?",
        (int(enabled), hours, int(send), message, m["family_id"]))
    await add_log(db, m["family_id"], "久未出门提醒已更新", inactivity_summary(enabled, hours, send), now)
    return await snapshot(db, user_id, now)


async def _remove_membership(db: Database, family_id: int, user_id: int) -> None:
    """移除成员关系与其位置数据（问候、SOS 等历史保留）。"""
    await db.execute("DELETE FROM member_location WHERE user_id = ?", (user_id,))
    await db.execute("DELETE FROM member_location_status WHERE user_id = ?", (user_id,))
    await db.execute("DELETE FROM location_points WHERE user_id = ?", (user_id,))
    await db.execute("DELETE FROM members WHERE family_id = ? AND user_id = ?", (family_id, user_id))


async def _transfer_or_dissolve(db: Database, family_id: int) -> bool:
    """创建者离开后：还有成员则转给最早加入的成员，否则解散。返回家庭是否仍存在。"""
    nxt = await db.one(
        "SELECT user_id FROM members WHERE family_id = ? ORDER BY joined_at, user_id LIMIT 1",
        (family_id,))
    if nxt is None:
        await db.execute("DELETE FROM families WHERE id = ?", (family_id,))
        return False
    await db.execute("UPDATE families SET owner_user_id = ? WHERE id = ?",
                     (nxt["user_id"], family_id))
    return True


async def leave_family(db: Database, user_id: int, now: int) -> None:
    """退出家庭；创建者退出时转让或解散。不要求订阅。主动退出不写家庭消息（原型只记录移出）。"""
    m = await require_membership(db, user_id)
    fam = await get_family(db, m["family_id"])
    async with db.transaction():
        await _remove_membership(db, m["family_id"], user_id)
        if fam["owner_user_id"] == user_id:
            await _transfer_or_dissolve(db, m["family_id"])


async def remove_member(db: Database, owner_id: int, target_id: Any, now: int) -> dict:
    """创建者移出成员。订阅门控在路由层。"""
    m = await require_membership(db, owner_id)
    require_owner(m)
    try:
        target_id = int(target_id)
    except (TypeError, ValueError):
        raise FamilyError(CODE_BUSINESS_INVALID, "该成员不在家庭中") from None
    if target_id == owner_id:
        raise FamilyError(CODE_BUSINESS_INVALID, "不能移出自己")
    target = await db.one("SELECT * FROM members WHERE family_id = ? AND user_id = ?",
                          (m["family_id"], target_id))
    if target is None:
        raise FamilyError(CODE_BUSINESS_INVALID, "该成员不在家庭中")
    fam = await get_family(db, m["family_id"])
    name = target["nickname"] or (await get_user(db, target_id))["display_name"]
    async with db.transaction():
        await _remove_membership(db, m["family_id"], target_id)
        await add_log(db, m["family_id"], f"{name}已移出家庭", fam["name"], now)
    return await snapshot(db, owner_id, now)


DELETE_DENIED = "DENIED"
DELETE_BLOCKED = "MEMBERS_REMAIN"
DELETE_RELOAD = "RELOAD"
DELETE_DELETED = "DELETED"


async def delete_family(db: Database, user_id: int, family_id: Any, expected_version: Any,
                        idempotency_key: Any, now: int) -> dict:
    """创建者删除仅剩本人的家庭（V4.12.5 G 组，对齐 guard.cjs deleteState/confirmDelete）。

    返回 {"result": DENIED | MEMBERS_REMAIN | RELOAD | DELETED, ...}，不抛业务错——
    四种结果都是正常协议回包，客户端据此分流：
      DENIED          不属于该家庭 / 不是创建者 / familyId 与当前家庭不一致（不可变 ID 校验）
      MEMBERS_REMAIN  仍有其他成员（成员数未知时由调用方先拉名单，这里按实际计数判定）
      RELOAD          expectedVersion 与当前不一致（确认窗打开后家庭有变更，需重新确认）
      DELETED         事务内：解除本人成员关系 → 清位置 → 删家庭（外键级联清 members/places/
                      messages/sos/events/family_log）→ 记 family_deletions 幂等键。
                      邀请码随 families 行消失自然失效（lookup/join 走 9023）。
                      Apple 订阅、entitlements、users 行一律不动。
    幂等：同 (family_id, idempotency_key) 重复提交返回同样的 DELETED，不再触发任何清理
    或消息；旧 familyId 不可能命中新家庭（主键不同）。
    与加入串行化：加入流程在事务内重读 families 行（见 join_family），删除先提交则加入失败；
    加入先提交则本函数在事务内重查成员数拿到 MEMBERS_REMAIN。
    """
    key = str(idempotency_key or "").strip()[:64]
    try:
        family_id = int(family_id)
    except (TypeError, ValueError):
        return {"result": DELETE_DENIED}
    # 幂等重放：家庭已删且同一请求键 → 原样成功（不校验 token 之外的任何东西）
    if key:
        prior = await db.one("SELECT family_id FROM family_deletions WHERE family_id = ? "
                             "AND idempotency_key = ?", (family_id, key))
        if prior is not None:
            return {"result": DELETE_DELETED, "home": "guest", "billingMutation": False}
    m = await get_membership(db, user_id)
    if m is None or m["family_id"] != family_id or m["owner_user_id"] != user_id:
        return {"result": DELETE_DENIED}
    fam = await get_family(db, family_id)
    if fam is None or fam["owner_user_id"] != user_id:
        return {"result": DELETE_DENIED}
    try:
        expected = int(expected_version)
    except (TypeError, ValueError):
        expected = None
    if expected is None or expected != fam["version"]:
        return {"result": DELETE_RELOAD, "version": fam["version"]}
    async with db.transaction():
        # 事务内重查：创建者、版本、人数——与加入 / 移除成员的写入串行化
        fam = await db.one("SELECT owner_user_id, version FROM families WHERE id = ?", (family_id,))
        if fam is None:
            return {"result": DELETE_DENIED}
        if fam["owner_user_id"] != user_id:
            return {"result": DELETE_DENIED}
        if fam["version"] != expected:
            return {"result": DELETE_RELOAD, "version": fam["version"]}
        count = await member_count(db, family_id)
        if count > 1:
            return {"result": DELETE_BLOCKED, "memberCount": count}
        await _remove_membership(db, family_id, user_id)
        await db.execute("DELETE FROM families WHERE id = ?", (family_id,))
        await db.execute("INSERT INTO family_deletions (family_id, deleted_at, idempotency_key) "
                         "VALUES (?, ?, ?)", (family_id, now, key))
    return {"result": DELETE_DELETED, "home": "guest", "billingMutation": False}
