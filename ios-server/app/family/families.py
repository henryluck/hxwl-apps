"""家庭、成员与快照。"""
import json
from typing import Any, Optional

from app.errors import (CODE_ALREADY_IN_FAMILY, CODE_BUSINESS_INVALID, CODE_FAMILY_FULL,
                        CODE_FORBIDDEN, CODE_INVITE_CODE_INVALID, FamilyError)
from app.family import entitlement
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


async def add_log(db: Database, family_id: int, title: str, detail: str, now: int) -> None:
    """写一条家庭消息（成员与设置变动记录）。"""
    await db.execute(
        "INSERT INTO family_log (family_id, title, detail, created_at) VALUES (?, ?, ?, ?)",
        (family_id, title, detail or "", now))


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
    """成员列表（父母成员带最新位置）；按加入顺序。"""
    rows = await db.all(
        """SELECT u.id AS user_id, u.display_name, u.phone, u.avatar_key, m.role, m.joined_at,
                  l.lat, l.lng, l.accuracy, l.ts AS loc_ts, l.inside_place_ids
           FROM members m
           JOIN users u ON u.id = m.user_id
           LEFT JOIN member_location l ON l.user_id = m.user_id
           WHERE m.family_id = ?
           ORDER BY m.joined_at, m.user_id""", (family_id,))
    out = []
    for r in rows:
        latest = None
        if r["role"] == "parent" and r["lat"] is not None:
            latest = {"lat": r["lat"], "lng": r["lng"], "accuracy": r["accuracy"], "ts": r["loc_ts"],
                      "insidePlaceIds": json.loads(r["inside_place_ids"] or "[]")}
        out.append({"userId": r["user_id"], "displayName": r["display_name"], "phone": r["phone"],
                    "avatarUrl": users.avatar_url(r),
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
    """当前用户视角的家庭快照；未加入家庭返回 None。邀请码只对创建者下发。"""
    m = await get_membership(db, user_id)
    if m is None:
        return None
    fam = await get_family(db, m["family_id"])
    members = await list_members(db, fam["id"], user_id, fam["owner_user_id"])
    is_owner = fam["owner_user_id"] == user_id
    return {
        "serverTime": now,
        "me": public_user(await get_user(db, user_id)),
        "family": {
            "id": fam["id"], "name": fam["name"],
            "inviteCode": fam["invite_code"] if is_owner else "",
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


async def create_family(db: Database, user_id: int, role: Any, name: Any, home: Any, now: int) -> dict:
    """建家：创建者成为成员；默认「家」地点取入参坐标（没有则待设置）。不要求订阅。"""
    role = _role(role)
    name = _family_name(name or DEFAULT_FAMILY_NAME)
    home = home if isinstance(home, dict) else {}
    lat = coordinate(home.get("lat"), -90, 90)
    lng = coordinate(home.get("lng"), -180, 180)
    if (lat is None) != (lng is None):
        raise FamilyError(CODE_BUSINESS_INVALID, "「家」的坐标不完整")
    async with db.transaction():
        # 「已在家庭中」的判断放在事务里，和写入原子化：并发建家时后来者拿 9024，而不是撞唯一约束变 9000
        if await get_membership(db, user_id) is not None:
            raise FamilyError(CODE_ALREADY_IN_FAMILY, "你已在家庭中")
        code = await generate_invite_code(db)
        family_id = await db.execute(
            "INSERT INTO families (name, invite_code, owner_user_id, created_at) VALUES (?, ?, ?, ?)",
            (name, code, user_id, now))
        await db.execute(
            "INSERT INTO members (family_id, user_id, role, joined_at) VALUES (?, ?, ?, ?)",
            (family_id, user_id, role, now))
        await db.execute(
            "INSERT INTO places (family_id, name, address, lat, lng, radius_m, is_home, created_at) "
            "VALUES (?, '家', '', ?, ?, ?, 1, ?)",
            (family_id, lat, lng, DEFAULT_HOME_RADIUS_M, now))
        await add_log(db, family_id, f"创建了「{name}」", "家庭已建立", now)
    return await snapshot(db, user_id, now)


async def join_family(db: Database, user_id: int, code: Any, role: Any, now: int) -> dict:
    """凭邀请码加入：码有效 → 未加入其他家庭 → 未满员。订阅门控在路由层。"""
    role = _role(role)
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
        await db.execute(
            "INSERT INTO members (family_id, user_id, role, joined_at) VALUES (?, ?, ?, ?)",
            (fam["id"], user_id, role, now))
        await add_log(db, fam["id"], f"{user['display_name']}加入了家庭", fam["name"], now)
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
    name = (await get_user(db, target_id))["display_name"]
    async with db.transaction():
        await _remove_membership(db, m["family_id"], target_id)
        await add_log(db, m["family_id"], f"{name}已移出家庭", fam["name"], now)
    return await snapshot(db, owner_id, now)


async def delete_account(db: Database, user_id: int, now: int) -> None:
    """注销账号：退出家庭（创建者则转让或解散）后删除账号数据。之后该会话令牌失效。"""
    if await get_membership(db, user_id) is not None:
        await leave_family(db, user_id, now)
    await db.execute("UPDATE sos SET responder_id = NULL WHERE responder_id = ?", (user_id,))
    await db.execute("DELETE FROM users WHERE id = ?", (user_id,))
