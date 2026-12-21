"""位置路由：位置上报与父母成员的今日轨迹查询。"""
from fastapi import APIRouter, Depends, Request

from app.deps import ParsedRequest, parse_request
from app.errors import success_response
from app.family import families, location, notify
from app.family.db import Database
from app.family.dependencies import current_user, get_db, request_data, subscribed_user
from app.family.timeutil import now_ms

router = APIRouter()


@router.post("/api/v1/location/report")
async def report(request: Request, req: ParsedRequest = Depends(parse_request),
                 user: dict = Depends(current_user),
                 db: Database = Depends(get_db)):
    """位置上报（父母身份）：写入当天轨迹、更新最新位置、围栏判定。不要求订阅。到达/离开推送给其他成员。"""
    result = await location.report_points(db, user["id"], req.data, now_ms())
    m = await families.get_membership(db, user["id"])
    if m is not None:
        for ch in result["changes"]:
            await notify.push(
                request.app.state, m["family_id"], exclude=(user["id"],), title="家人动态",
                body=notify.place_body(user["display_name"], ch["placeName"], ch["action"], ch["isHome"]),
                data={"type": "feed"})
    return success_response({"accepted": result["accepted"]})


@router.post("/api/v1/location/track")
async def track(req: ParsedRequest = Depends(parse_request),
                user: dict = Depends(subscribed_user),
                db: Database = Depends(get_db)):
    """某位父母成员的今日轨迹。要求有效订阅。"""
    data = request_data(req)
    return success_response(await location.track(db, user["id"], data.get("userId"), now_ms()))
