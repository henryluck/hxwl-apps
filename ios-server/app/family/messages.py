"""问候与报平安：统一存 messages。发送者是父母身份 → 报平安（peace）；子女身份 → 问候（greet）。

V4.12.2：发送时冻结 templateId/templateVersion；回复只传 optionId（服务端按快照取文案），
一条消息只保留首个有效回复。
"""
from typing import Any, Optional

from app.errors import CODE_BUSINESS_INVALID, FamilyError
from app.family import families, reply_templates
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
            "templateId": row.get("template_id") or "", "templateVersion": row.get("template_version") or 0,
            "reply": row["reply_body"], "replyOptionId": row.get("reply_option_id") or "",
            "repliedAt": row["replied_at"], "createdAt": row["created_at"]}


async def send(db: Database, user_id: int, payload: Any, now: int) -> dict:
    """发一条问候/报平安。订阅门控与限流在路由层。

    发送时按 kind + 方向 + 原文确定模板并冻结（自由文本 templateId 为空，回复走 U01）。
    客户端可带 templateId 做一致性校验：与服务端判定不一致 → 9028「消息已更新，请重新选择」。
    """
    m = await families.require_membership(db, user_id)
    p = payload if isinstance(payload, dict) else {}
    body = _text(p.get("text"), "消息内容")
    try:
        to_id = int(p.get("toUserId"))
    except (TypeError, ValueError):
        to_id = 0
    if to_id == user_id:
        raise FamilyError(CODE_BUSINESS_INVALID, "不能给自己发消息")
    other = await db.one("SELECT role FROM members WHERE family_id = ? AND user_id = ?",
                         (m["family_id"], to_id))
    if other is None:
        raise FamilyError(CODE_BUSINESS_INVALID, "该成员不在家庭中")
    kind = "peace" if m["role"] == "parent" else "greet"
    template_id = reply_templates.resolve_for_send(kind, m["role"], other["role"], body)
    claimed = p.get("templateId")
    if isinstance(claimed, str) and claimed and claimed != (template_id or ""):
        raise FamilyError(CODE_BUSINESS_INVALID, "消息已更新，请重新选择")
    version = reply_templates.TEMPLATE_VERSION if template_id else 0
    mid = await db.execute(
        "INSERT INTO messages (family_id, sender_id, recipient_id, kind, body, origin, "
        "template_id, template_version, created_at) VALUES (?, ?, ?, ?, ?, 'manual', ?, ?, ?)",
        (m["family_id"], user_id, to_id, kind, body, template_id or "", version, now))
    return {**to_public(await get(db, mid)), "canReply": False}


async def options(db: Database, user_id: int, payload: Any) -> dict:
    """回复候选：按原消息 ID 读快照，返回 3 个有序候选（打开弹层时调用；不预选）。

    只有收件人且未回复时有候选；其他人/已回复返回空候选并带 replied 现状。
    """
    m = await families.require_membership(db, user_id)
    p = payload if isinstance(payload, dict) else {}
    row = await get(db, p.get("messageId"))
    if row is None or row["family_id"] != m["family_id"]:
        raise FamilyError(CODE_BUSINESS_INVALID, "消息不存在")
    if row["recipient_id"] != user_id:
        raise FamilyError(CODE_BUSINESS_INVALID, "只有收件人可以回复")
    template_id = reply_templates.resolve_for_reply(row["kind"], row["body"], row.get("template_id"),
                                                     row["origin"])
    sender_name = ""
    if row["origin"] != "auto_care":
        sender = next((x for x in await families._active_members(db, row["family_id"])
                       if x["user_id"] == row["sender_id"]), None)
        sender_name = (sender or {}).get("nickname") or ""
    return {"messageId": row["id"], "templateId": template_id,
            "templateVersion": reply_templates.TEMPLATE_VERSION,
            # 原消息快照（V4.12.2 点通知直达回复弹层用；客户端不再依赖列表位置）
            "kind": row["kind"], "senderId": row["sender_id"],
            "senderName": sender_name,
            "body": row["body"], "createdAt": row["created_at"],
            "options": [] if row["reply_body"] else reply_templates.template_options(template_id),
            "replied": bool(row["reply_body"]), "reply": row["reply_body"],
            "replyOptionId": row.get("reply_option_id") or "", "repliedAt": row["replied_at"]}


async def reply(db: Database, user_id: int, payload: Any, now: int) -> dict:
    """回复一条消息：只有收件人可以回复；首个有效回复唯一，其他设备/请求回读赢家。

    请求 {messageId, optionId, requestId?, templateVersion?}。optionId 必须属于该消息的模板；
    已回复 → 返回现状不重复写（幂等）。
    """
    m = await families.require_membership(db, user_id)
    p = payload if isinstance(payload, dict) else {}
    row = await get(db, p.get("messageId"))
    if row is None or row["family_id"] != m["family_id"]:
        raise FamilyError(CODE_BUSINESS_INVALID, "消息不存在")
    if row["recipient_id"] != user_id:
        raise FamilyError(CODE_BUSINESS_INVALID, "只有收件人可以回复")
    if row["reply_body"]:
        return {**to_public(row), "canReply": True}  # 已回复：回读现状，不重复计数
    template_id = reply_templates.resolve_for_reply(row["kind"], row["body"], row.get("template_id"),
                                                     row["origin"])
    if p.get("templateVersion") is not None \
            and int(p["templateVersion"]) != reply_templates.TEMPLATE_VERSION:
        raise FamilyError(CODE_BUSINESS_INVALID, "回复选项已更新，请重新打开")
    option_id = str(p.get("optionId") or "")
    choice = next((o for o in reply_templates.template_options(template_id) if o["optionId"] == option_id), None)
    if choice is None:
        # 兼容旧客户端：直接传回复文案（1–50 字）
        text = _text(p.get("text"), "回复内容")
    else:
        text = choice["text"]
    async with db.transaction():
        changed = await db.execute_rowcount(
            "UPDATE messages SET reply_body = ?, reply_option_id = ?, replied_at = ? "
            "WHERE id = ? AND reply_body = ''", (text, option_id, now, row["id"]))
        if not changed:
            return {**to_public(await get(db, row["id"])), "canReply": True}
    return {**to_public(await get(db, row["id"])), "canReply": True}


async def send_care(db: Database, family_id: int, sender_id: int, recipient_id: int, body: str,
                    now: int) -> int:
    """久未出门自动关怀：以创建者名义发给父母。origin=auto_care，不计入统计，也不单独出现在动态里。"""
    return await db.execute(
        "INSERT INTO messages (family_id, sender_id, recipient_id, kind, body, origin, "
        "template_id, template_version, created_at) "
        "VALUES (?, ?, ?, 'greet', ?, 'auto_care', ?, ?, ?)",
        (family_id, sender_id, recipient_id, body, reply_templates.CARE_TEMPLATE_ID,
         reply_templates.TEMPLATE_VERSION, now))
