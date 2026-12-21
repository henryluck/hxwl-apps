"""动态与统计路由：首页动态、近 7 天概况、历史动态。"""
from fastapi import APIRouter, Depends

from app.deps import ParsedRequest, parse_request
from app.errors import success_response
from app.family import feed
from app.family.db import Database
from app.family.dependencies import get_db, request_data, subscribed_user
from app.family.timeutil import now_ms

router = APIRouter()


@router.post("/api/v1/feed/list")
async def feed_list(req: ParsedRequest = Depends(parse_request),
                    user: dict = Depends(subscribed_user),
                    db: Database = Depends(get_db)):
    """首页动态（待响应 SOS 置顶 + 当天动态，默认 3 条）。要求有效订阅。"""
    return success_response(await feed.home(db, user["id"], now_ms(), request_data(req).get("limit")))


@router.post("/api/v1/activity/stats")
async def activity_stats(req: ParsedRequest = Depends(parse_request),
                         user: dict = Depends(subscribed_user),
                         db: Database = Depends(get_db)):
    """某位父母成员近 7 天守护概况。要求有效订阅。"""
    return success_response(await feed.stats(db, user["id"], request_data(req).get("userId"), now_ms()))


@router.post("/api/v1/activity/history")
async def activity_history(req: ParsedRequest = Depends(parse_request),
                           user: dict = Depends(subscribed_user),
                           db: Database = Depends(get_db)):
    """历史动态（按日分组、可筛选、游标分页）。要求有效订阅。"""
    return success_response(await feed.history(db, user["id"], req.data, now_ms()))
