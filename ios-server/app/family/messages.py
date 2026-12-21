"""问候与报平安：统一存 messages。发送者是父母身份 → 报平安（peace）；子女身份 → 问候（greet）。"""
from typing import Any, Optional

from app.errors import CODE_BUSINESS_INVALID, FamilyError
from app.family import families
from app.family.db import Database

MAX_TEXT_LEN = 50


def _text(value: Any, label: str) -> str:
    text = str(value or "").strip()
    if not 1 <= len(text) <= MAX_TEXT_LEN:
        raise FamilyError(CODE_BUSINESS_INVALID, f"{label}需为 1–{MAX_TEXT_LEN} 个字")
    return text


async def get(db: Database, message_id: Any) -> Optional[dict]:
    try:
        mid = int(message_id)
    except (TypeError, ValueError):
        return None
    return await db.one("SELECT * FROM messages WHERE id = ?", (mid,))


def to_public(row: dict) -> dict:
    """消息的对外形态。"""
    return {"id": row["id"], "kind": row["kind"], "senderId": row["sender_id"],
            "recipientId": row["recipient_id"], "body": row["body"], "origin": row["origin"],
            "reply": row["reply_body"], "repliedAt": row["replied_at"], "createdAt": row["created_at"]}


async def send(db: Database, user_id: int, payload: Any, now: int) -> dict:
    """发一条问候/报平安。订阅门控与限流在路由层。"""
    m = await families.require_membership(db, user_id)
    p = payload if isinstance(payload, dict) else {}
    body = _text(p.get("text"), "消息内容")
    try:
        to_id = int(p.get("toUserId"))
    except (TypeError, ValueError):
        to_id = 0
    if to_id == user_id:
        raise FamilyError(CODE_BUSINESS_INVALID, "不能给自己发消息")
    other = await db.one("SELECT 1 AS x FROM members WHERE family_id = ? AND user_id = ?",
                         (m["family_id"], to_id))
    if other is None:
        raise FamilyError(CODE_BUSINESS_INVALID, "该成员不在家庭中")
    kind = "peace" if m["role"] == "parent" else "greet"
    mid = await db.execute(
        "INSERT INTO messages (family_id, sender_id, recipient_id, kind, body, origin, created_at) "
        "VALUES (?, ?, ?, ?, ?, 'manual', ?)", (m["family_id"], user_id, to_id, kind, body, now))
    return {**to_public(await get(db, mid)), "canReply": False}


async def reply(db: Database, user_id: int, payload: Any, now: int) -> dict:
    """回复一条消息：只有收件人可以回复；一条消息只保留最近一次回复。"""
    m = await families.require_membership(db, user_id)
    p = payload if isinstance(payload, dict) else {}
    text = _text(p.get("text"), "回复内容")
    row = await get(db, p.get("messageId"))
    if row is None or row["family_id"] != m["family_id"]:
        raise FamilyError(CODE_BUSINESS_INVALID, "消息不存在")
    if row["recipient_id"] != user_id:
        raise FamilyError(CODE_BUSINESS_INVALID, "只有收件人可以回复")
    await db.execute("UPDATE messages SET reply_body = ?, replied_at = ? WHERE id = ?",
                     (text, now, row["id"]))
    return {**to_public(await get(db, row["id"])), "canReply": True}


async def send_care(db: Database, family_id: int, sender_id: int, recipient_id: int, body: str,
                    now: int) -> int:
    """久未出门自动关怀：以创建者名义发给父母。origin=auto_care，不计入统计，也不单独出现在动态里。"""
    return await db.execute(
        "INSERT INTO messages (family_id, sender_id, recipient_id, kind, body, origin, created_at) "
        "VALUES (?, ?, ?, 'greet', ?, 'auto_care', ?)", (family_id, sender_id, recipient_id, body, now))
