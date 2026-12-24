"""SOS 求助：父母长按发起，其他成员响应。不支持撤回；位置只认发起时拿到的那一个。"""
from typing import Any

from app.errors import CODE_BUSINESS_INVALID, CODE_SOS_NOT_PENDING, FamilyError
from app.family import families, users
from app.family.db import Database

_SELECT = ("SELECT s.*, COALESCE(NULLIF(ss.nickname, ''), su.display_name) AS user_name, "
           "su.avatar_key AS user_avatar_key, ss.avatar_id AS user_avatar_id, ss.placeholder_slot AS user_slot, "
           "COALESCE(NULLIF(rr.nickname, ''), ru.display_name) AS responder_name "
           "FROM sos s JOIN users su ON su.id = s.user_id "
           "LEFT JOIN users ru ON ru.id = s.responder_id "
           "LEFT JOIN members ss ON ss.user_id = s.user_id AND ss.family_id = s.family_id "
           "LEFT JOIN members rr ON rr.user_id = s.responder_id AND rr.family_id = s.family_id ")


def to_public(row: dict, viewer_id: int) -> dict:
    """求助的对外形态。"""
    return {"id": row["id"], "userId": row["user_id"], "userName": row["user_name"],
            "userAvatarUrl": users.avatar_url({"avatar_key": row.get("user_avatar_key")}),
            "userAvatarId": row.get("user_avatar_id") or None,
            "userPlaceholderSlot": row.get("user_slot") or 0,
            "lat": row["lat"], "lng": row["lng"], "acc": row["accuracy"],
            "locationAt": row["location_at"], "hasLocation": row["lat"] is not None,
            "state": row["state"], "createdAt": row["created_at"],
            "responderId": row["responder_id"], "responderName": row["responder_name"],
            "respondedAt": row["responded_at"], "isSelf": row["user_id"] == viewer_id,
            "canRespond": row["state"] == "pending" and row["user_id"] != viewer_id}


async def get(db: Database, sos_id: Any, viewer_id: int) -> dict:
    """查看求助：仅限查看者所在家庭；越权与不存在同码同文案，不泄露他家庭数据。"""
    m = await families.require_membership(db, viewer_id)  # 没有家庭同样 9028
    try:
        sid = int(sos_id)
    except (TypeError, ValueError):
        sid = 0
    row = await db.one(_SELECT + "WHERE s.id = ?", (sid,))
    if row is None or row["family_id"] != m["family_id"]:
        raise FamilyError(CODE_BUSINESS_INVALID, "求助不存在")
    return to_public(row, viewer_id)


async def pending(db: Database, family_id: int) -> list:
    """待响应的求助（原始行），时间倒序。"""
    return await db.all(_SELECT + "WHERE s.family_id = ? AND s.state = 'pending' "
                        "ORDER BY s.created_at DESC", (family_id,))


async def send(db: Database, user_id: int, payload: Any, now: int) -> dict:
    """发起求助：状态 pending。订阅门控与限流在路由层。"""
    m = await families.require_membership(db, user_id)
    if m["role"] != "parent":
        raise FamilyError(CODE_BUSINESS_INVALID, "仅父母身份的成员可以发起 SOS 求助")
    p = payload if isinstance(payload, dict) else {}
    lat = families.coordinate(p.get("lat"), -90, 90)
    lng = families.coordinate(p.get("lng"), -180, 180)
    if (lat is None) != (lng is None):
        raise FamilyError(CODE_BUSINESS_INVALID, "求助位置坐标不完整")
    acc, location_at = None, 0
    if lat is not None:
        try:
            acc = max(0.0, float(p.get("acc") or 0))
            location_at = int(p["ts"]) if p.get("ts") is not None else now
        except (TypeError, ValueError):
            raise FamilyError(CODE_BUSINESS_INVALID, "求助位置参数不合法") from None
    sid = await db.execute(
        "INSERT INTO sos (family_id, user_id, lat, lng, accuracy, location_at, state, created_at) "
        "VALUES (?, ?, ?, ?, ?, ?, 'pending', ?)",
        (m["family_id"], user_id, lat, lng, acc, location_at, now))
    return await get(db, sid, user_id)


async def respond(db: Database, user_id: int, sos_id: Any, now: int) -> dict:
    """响应求助：非发起人、且仍为 pending。

    读取、校验与写入同处一个事务（进程内串行）；写入再按受影响行数判定输赢
    （跨进程兜底）：另一个 worker 抢先响应时条件 UPDATE 命中 0 行，后来者拿 9027
    而不是静默覆盖先响应者。
    """
    m = await families.require_membership(db, user_id)
    try:
        sid = int(sos_id)
    except (TypeError, ValueError):
        sid = 0
    async with db.transaction():
        row = await db.one("SELECT * FROM sos WHERE id = ?", (sid,))
        if row is None or row["family_id"] != m["family_id"]:
            raise FamilyError(CODE_BUSINESS_INVALID, "求助不存在或已不在当前家庭")
        if row["user_id"] == user_id:
            raise FamilyError(CODE_BUSINESS_INVALID, "不能响应自己的求助")
        if row["state"] != "pending":
            raise FamilyError(CODE_SOS_NOT_PENDING, "这条求助已响应")
        changed = await db.execute_rowcount(
            "UPDATE sos SET state = 'responded', responder_id = ?, responded_at = ? "
            "WHERE id = ? AND state = 'pending'", (user_id, now, sid))
        if not changed:
            raise FamilyError(CODE_SOS_NOT_PENDING, "这条求助已响应")
        row = await db.one(_SELECT + "WHERE s.id = ?", (sid,))  # 带发起人/响应人名，供 to_public
    return to_public(row, user_id)
