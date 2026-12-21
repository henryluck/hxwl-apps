"""消息路由：问候/报平安的发送与回复。"""
from fastapi import APIRouter, Depends, Request

from app.deps import ParsedRequest, parse_request
from app.errors import success_response
from app.family import families, messages, notify
from app.family.db import Database
from app.family.dependencies import get_db, subscribed_user
from app.family.ratelimits import check_rate
from app.family.timeutil import now_ms

router = APIRouter()


@router.post("/api/v1/message/send")
async def send(request: Request, req: ParsedRequest = Depends(parse_request),
               user: dict = Depends(subscribed_user),
               db: Database = Depends(get_db)):
    """发问候/报平安。要求有效订阅；每设备限流。收件人收到推送。"""
    check_rate(request.app.state, "message", req)
    msg = await messages.send(db, user["id"], req.data, now_ms())
    m_family_id = (await families.get_membership(db, user["id"]))["family_id"]
    await notify.push(
        request.app.state, m_family_id, only=(msg["recipientId"],),
        title="收到家人问候" if msg["kind"] == "greet" else "收到报平安",
        body=f"{user['display_name']}：{msg['body']}", data={"type": "message", "messageId": msg["id"]})
    return success_response(msg)


@router.post("/api/v1/message/reply")
async def reply(request: Request, req: ParsedRequest = Depends(parse_request),
                user: dict = Depends(subscribed_user),
                db: Database = Depends(get_db)):
    """回复问候/报平安（仅收件人）。要求有效订阅；每设备限流。发送人收到推送。"""
    check_rate(request.app.state, "message", req)
    msg = await messages.reply(db, user["id"], req.data, now_ms())
    m_family_id = (await families.get_membership(db, user["id"]))["family_id"]
    await notify.push(
        request.app.state, m_family_id, only=(msg["senderId"],), title="家人回复了你",
        body=f"{user['display_name']}：{msg['reply']}", data={"type": "message", "messageId": msg["id"]})
    return success_response(msg)
