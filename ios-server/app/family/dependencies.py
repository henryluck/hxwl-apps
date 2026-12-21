"""家庭业务路由的依赖：数据库、当前登录用户。"""
from fastapi import Depends, Request

from app.deps import ParsedRequest, parse_request
from app.errors import CODE_SUBSCRIPTION_REQUIRED, CODE_UNAUTHENTICATED, FamilyError
from app.family import entitlement
from app.family.db import Database
from app.family.session import parse_token
from app.family.timeutil import now_ms
from app.family.users import get_user


def get_db(request: Request) -> Database:
    return request.app.state.family_db


def _session_user_id(request: Request, req: ParsedRequest = Depends(parse_request)) -> int:
    """从请求体令牌解析用户 ID；令牌无效抛 FamilyError(9021)。"""
    return parse_token(request.app.state.settings.session_secret, req.token)


async def current_user(db: Database = Depends(get_db),
                       user_id: int = Depends(_session_user_id)) -> dict:
    """返回当前登录用户行；用户不存在同样视为未登录（9021）。"""
    user = await get_user(db, user_id)
    if user is None:
        raise FamilyError(CODE_UNAUTHENTICATED, "登录已失效，请重新登录")
    return user


async def subscribed_user(db: Database = Depends(get_db),
                          user: dict = Depends(current_user)) -> dict:
    """要求有效订阅（服务端权益记录未过期），否则 9020。"""
    if not await entitlement.is_active(db, user["id"], now_ms()):
        raise FamilyError(CODE_SUBSCRIPTION_REQUIRED, "开通守护会员后即可使用")
    return user


def request_data(req: ParsedRequest) -> dict:
    """业务入参：非对象时按空对象处理。"""
    return req.data if isinstance(req.data, dict) else {}
