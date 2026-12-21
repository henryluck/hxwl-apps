"""设备登记路由：推送令牌与环境。"""
from fastapi import APIRouter, Depends, Request

from app.deps import ParsedRequest, parse_request
from app.errors import success_response
from app.family import users
from app.family.db import Database
from app.family.dependencies import current_user, get_db
from app.family.ratelimits import check_rate
from app.family.timeutil import now_ms

router = APIRouter()


@router.post("/api/v1/device/register")
async def register_device(request: Request, req: ParsedRequest = Depends(parse_request),
                          user: dict = Depends(current_user),
                          db: Database = Depends(get_db)):
    """登记推送令牌（登录后调用；通知权限变化后重新调用）。"""
    check_rate(request.app.state, "register", req)
    await users.register_device(db, req.adhead, user["id"], req.data, now_ms())
    return success_response(None)
