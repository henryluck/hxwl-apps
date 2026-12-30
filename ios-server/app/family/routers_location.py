"""位置路由：位置上报与父母成员的今日轨迹查询。"""
from fastapi import APIRouter, Depends, Request

from app.deps import ParsedRequest, parse_request
from app.errors import success_response
from app.family import families, location, notify, reply_templates
from app.family.db import Database
from app.family.dependencies import current_user, get_db, request_data, subscribed_user
from app.family.timeutil import now_ms

router = APIRouter()


@router.post("/api/v1/location/report")
async def report(request: Request, req: ParsedRequest = Depends(parse_request),
                 user: dict = Depends(current_user),
                 db: Database = Depends(get_db)):
    """位置上报（父母身份）：写入当天轨迹、更新最新位置、围栏判定。不要求订阅。

    到达/离开推送给其他成员（L01–L04 通用文案，锁屏不露地点名）。
    """
    result = await location.report_points(db, user["id"], req.data, now_ms())
    m = await families.get_membership(db, user["id"])
    if m is not None:
        for ch in result["changes"]:
            code = {("in", True): "L01", ("out", True): "L02",
                    ("in", False): "L03", ("out", False): "L04"}[(ch["action"], bool(ch["isHome"]))]
            title, body = reply_templates.notice(code)
            await notify.push(
                request.app.state, m["family_id"], exclude=(user["id"],), title=title, body=body,
                data={"type": "feed", "code": code})
    return success_response({"accepted": result["accepted"]})


@router.post("/api/v1/location/status")
async def status(request: Request, req: ParsedRequest = Depends(parse_request),
                 user: dict = Depends(current_user),
                 db: Database = Depends(get_db)):
    """父母端上报系统定位开关（表 row 60）：关闭定位 → 子女端 latest=nil 即时提示。"""
    return success_response(await location.set_location_status(db, user["id"], request_data(req), now_ms()))


@router.post("/api/v1/location/track")
async def track(req: ParsedRequest = Depends(parse_request),
                user: dict = Depends(subscribed_user),
                db: Database = Depends(get_db)):
    """某位父母成员的今日轨迹。要求有效订阅。"""
    data = request_data(req)
    return success_response(await location.track(db, user["id"], data.get("userId"), now_ms()))
