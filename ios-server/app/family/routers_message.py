"""消息路由：问候/报平安的发送、回复候选与回复。"""
from fastapi import APIRouter, Depends, Request

from app.deps import ParsedRequest, parse_request
from app.errors import success_response
from app.family import families, messages, notify, reply_templates
from app.family.db import Database
from app.family.dependencies import current_user, get_db, subscribed_user
from app.family.ratelimits import check_rate
from app.family.timeutil import now_ms

router = APIRouter()


def _reply_notice_code(msg: dict) -> str:
    """回复推送编号：关怀 → M06；报平安 → M04；问候 → M02。

    M07（明确选择「给我打个电话」独立联系提醒）为条件项、默认关闭——按需求降级为 M02/M06。
    """
    if msg["origin"] == "auto_care":
        return "M06"
    return "M04" if msg["kind"] == "peace" else "M02"


@router.post("/api/v1/message/send")
async def send(request: Request, req: ParsedRequest = Depends(parse_request),
               user: dict = Depends(subscribed_user),
               db: Database = Depends(get_db)):
    """发问候/报平安。要求有效订阅；每设备限流。收件人收到推送（M01/M03 通用文案）。"""
    check_rate(request.app.state, "message", req)
    msg = await messages.send(db, user["id"], req.data, now_ms())
    m_family_id = (await families.get_membership(db, user["id"]))["family_id"]
    code = "M03" if msg["kind"] == "peace" else "M01"
    title, body = reply_templates.notice(code)
    await notify.push(
        request.app.state, m_family_id, only=(msg["recipientId"],), title=title, body=body,
        data={"type": "message", "code": code, "messageId": msg["id"]})
    return success_response(msg)


@router.post("/api/v1/message/options")
async def options(req: ParsedRequest = Depends(parse_request),
                  user: dict = Depends(current_user),
                  db: Database = Depends(get_db)):
    """回复候选（按原消息 ID 读快照；不要求订阅——过期后仍可查看原记录）。"""
    return success_response(await messages.options(db, user["id"], req.data))


@router.post("/api/v1/message/reply")
async def reply(request: Request, req: ParsedRequest = Depends(parse_request),
                user: dict = Depends(subscribed_user),
                db: Database = Depends(get_db)):
    """回复问候/报平安（仅收件人；首回唯一）。要求有效订阅；每设备限流。发送人收到推送。"""
    check_rate(request.app.state, "message", req)
    msg = await messages.reply(db, user["id"], req.data, now_ms())
    m_family_id = (await families.get_membership(db, user["id"]))["family_id"]
    code = _reply_notice_code(msg)
    title, body = reply_templates.notice(code)
    await notify.push(
        request.app.state, m_family_id, only=(msg["senderId"],), title=title, body=body,
        data={"type": "message", "code": code, "messageId": msg["id"]})
    return success_response(msg)
