"""SOS 路由：发起、响应、查看。"""
from fastapi import APIRouter, Depends, Request

from app.deps import ParsedRequest, parse_request
from app.errors import success_response
from app.family import families, notify, reply_templates, sos
from app.family.db import Database
from app.family.dependencies import current_user, get_db, request_data, subscribed_user
from app.family.ratelimits import check_rate
from app.family.timeutil import now_ms

router = APIRouter()


@router.post("/api/v1/sos/send")
async def send(request: Request, req: ParsedRequest = Depends(parse_request),
               user: dict = Depends(subscribed_user),
               db: Database = Depends(get_db)):
    """发起 SOS 求助（父母身份）。要求有效订阅；每设备限流。其他成员收到 time-sensitive 推送。"""
    check_rate(request.app.state, "sos", req)
    item = await sos.send(db, user["id"], req.data, now_ms())
    item_family_id = (await families.get_membership(db, user["id"]))["family_id"]
    title, body = reply_templates.notice("S04" if item["hasLocation"] else "S05")
    await notify.push(request.app.state, item_family_id, exclude=(user["id"],), title=title, body=body,
                      data={"type": "sos", "code": "S04" if item["hasLocation"] else "S05",
                            "sosId": item["id"]}, interruption="time-sensitive")
    return success_response(item)


@router.post("/api/v1/sos/respond")
async def respond(request: Request, req: ParsedRequest = Depends(parse_request),
                  user: dict = Depends(subscribed_user),
                  db: Database = Depends(get_db)):
    """响应 SOS 求助（非发起人）。要求有效订阅。发起人收到 S08；其余子女收到 S09。"""
    item = await sos.respond(db, user["id"], request_data(req).get("sosId"), now_ms())
    requester_id = item["userId"]
    item_family_id = (await families.get_membership(db, user["id"]))["family_id"]
    title, body = reply_templates.notice("S08")
    await notify.push(request.app.state, item_family_id, only=(requester_id,), title=title, body=body,
                      data={"type": "sos", "code": "S08", "sosId": item["id"]})
    title, body = reply_templates.notice("S09")
    await notify.push(request.app.state, item_family_id,
                      exclude=(user["id"], requester_id), roles=("child",), title=title, body=body,
                      data={"type": "sos", "code": "S09", "sosId": item["id"]})
    return success_response(item)


@router.post("/api/v1/sos/get")
async def get(req: ParsedRequest = Depends(parse_request),
              user: dict = Depends(current_user),
              db: Database = Depends(get_db)):
    """查看求助（含求助时的位置）。不要求订阅。"""
    return success_response(await sos.get(db, request_data(req).get("sosId"), user["id"]))
