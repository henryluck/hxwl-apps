"""家庭账号路由：Apple 登录、启动引导。"""
from fastapi import APIRouter, Depends, Request

from app.deps import ParsedRequest, parse_request
from app.errors import success_response
from app.family import families, users
from app.family.auth import display_name_from_apple
from app.family.db import Database
from app.family.dependencies import current_user, get_db
from app.family.ratelimits import check_rate
from app.family.session import issue_token
from app.family.timeutil import now_ms

router = APIRouter()


@router.post("/api/v1/family/session")
async def sign_in(request: Request, req: ParsedRequest = Depends(parse_request)):
    """Apple 登录：校验 identityToken → 建号/找号 → 绑定设备 → 签发会话令牌。公开接口（按设备限流）。"""
    check_rate(request.app.state, "session", req)
    data = req.data if isinstance(req.data, dict) else {}
    claims = await request.app.state.apple_verifier.verify_async(data.get("identityToken"))
    db: Database = request.app.state.family_db
    user, _ = await users.upsert_by_apple_sub(db, claims["sub"],
                                              display_name_from_apple(data.get("name")), now_ms())
    await users.bind_device(db, req.adhead, user["id"], now_ms())
    s = request.app.state.settings
    return success_response({"token": issue_token(s.session_secret, user["id"], s.session_ttl_days),
                             "user": users.public(user)})


@router.post("/api/v1/family/bootstrap")
async def bootstrap(req: ParsedRequest = Depends(parse_request),
                    user: dict = Depends(current_user),
                    db: Database = Depends(get_db)):
    """会话校验 + 用户、家庭快照、待响应 SOS。不要求订阅。"""
    return success_response(await families.bootstrap(db, user["id"], now_ms()))


@router.post("/api/v1/family/members/me")
async def update_me(req: ParsedRequest = Depends(parse_request),
                    user: dict = Depends(current_user),
                    db: Database = Depends(get_db)):
    """更新称呼/电话。不要求订阅。"""
    data = req.data if isinstance(req.data, dict) else {}
    updated = await users.update_me(db, user["id"], data.get("displayName"), data.get("phone"))
    return success_response(users.public(updated))


@router.post("/api/v1/family/account/delete")
async def delete_account(req: ParsedRequest = Depends(parse_request),
                         user: dict = Depends(current_user),
                         db: Database = Depends(get_db)):
    """注销账号：退出家庭（创建者则转让或解散）并删除账号数据。不要求订阅。"""
    await families.delete_account(db, user["id"], now_ms())
    return success_response(None)
