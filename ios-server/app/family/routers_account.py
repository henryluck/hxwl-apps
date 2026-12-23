"""家庭账号路由：Apple 登录、启动引导。"""
from fastapi import APIRouter, Depends, Request

from app.deps import ParsedRequest, parse_request
from app.errors import CODE_BUSINESS_INVALID, FamilyError, success_response
from app.family import families, users
from app.family.avatar import AvatarStore
from app.family.auth import display_name_from_apple
from app.family.db import Database
from app.family.dependencies import current_user, get_db
from app.family.ratelimits import check_rate
from app.family.session import issue_token
from app.family.timeutil import now_ms

router = APIRouter()


@router.post("/api/v1/family/session/anonymous")
async def anonymous_session(request: Request, req: ParsedRequest = Depends(parse_request)):
    """匿名会话：按 adhead 的 deviceId 查/建用户并签发会话令牌。公开接口（按设备限流）。

    方案 A（2026-12-22）：用户锚点从 Apple sub 改为设备匿名 ID，Apple 登录变成可选的
    「绑定」（见 /family/session）。deviceId 缺失/非法时 9023（参数不合法），不建孤儿用户。
    """
    check_rate(request.app.state, "anon", req)
    device_user_id = users.device_user_id_from(req.adhead)
    if not device_user_id:
        raise FamilyError(CODE_BUSINESS_INVALID, "缺少设备标识")
    db: Database = request.app.state.family_db
    user, _ = await users.upsert_anonymous(db, device_user_id, now_ms())
    await users.bind_device(db, req.adhead, user["id"], now_ms())
    s = request.app.state.settings
    return success_response({"token": issue_token(s.session_secret, user["id"], s.session_ttl_days),
                             "user": users.public(user)})


@router.post("/api/v1/family/session")
async def sign_in(request: Request, req: ParsedRequest = Depends(parse_request)):
    """Apple 登录：校验 identityToken → 建号/找号/绑号 → 绑定设备 → 签发会话令牌。公开接口（按设备限流）。

    归属规则见 users.resolve_apple_login：Apple sub 已有账号则复用（匿名期间的身份让位）；
    否则绑到当前设备的匿名用户（权益/家庭继承）；都没有则新建。
    """
    check_rate(request.app.state, "session", req)
    data = req.data if isinstance(req.data, dict) else {}
    claims = await request.app.state.apple_verifier.verify_async(data.get("identityToken"))
    db: Database = request.app.state.family_db
    user, _ = await users.resolve_apple_login(db, claims["sub"],
                                              display_name_from_apple(data.get("name")),
                                              users.device_user_id_from(req.adhead), now_ms())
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
async def update_me(request: Request, req: ParsedRequest = Depends(parse_request),
                    user: dict = Depends(current_user),
                    db: Database = Depends(get_db)):
    """更新称呼/电话（avatar 传空串 = 清除头像）。不要求订阅。"""
    data = req.data if isinstance(req.data, dict) else {}
    updated = await users.update_me(db, user["id"], data.get("displayName"), data.get("phone"))
    if data.get("avatar") == "":
        updated = await _clear_avatar(request, user["id"], updated)
    return success_response(users.public(updated))


@router.post("/api/v1/family/members/me/avatar")
async def upload_avatar(request: Request, req: ParsedRequest = Depends(parse_request),
                        user: dict = Depends(current_user),
                        db: Database = Depends(get_db)):
    """上传/更换我的头像（不要求订阅）。body: {"image": "<base64 JPEG/PNG>"}。

    所有业务接口都是 AES 加密信封（JSON），图片走 base64 内嵌；客户端已压到 ≤ 512×512，
    服务端只校验魔数与大小（≤ 400 KB），不解析像素。流程：解码 → 写新文件 → 删旧文件 →
    更新 avatar_key。限流按用户维度（头像不像登录有 adhead 设备号可依，走 uid 键）。
    """
    data = req.data if isinstance(req.data, dict) else {}
    image = data.get("image")
    if not isinstance(image, str):
        raise FamilyError(CODE_BUSINESS_INVALID, "缺少头像图片数据")
    store: AvatarStore = request.app.state.avatar_store
    raw, ext = store.decode(image)
    now = now_ms()
    key = store.write(user["id"], now, raw, ext)
    old = user.get("avatar_key") or ""
    updated = await users.set_avatar_key(db, user["id"], key)
    store.delete(old)   # 库已切到新 key 后再删旧文件：读者不会撞到「库指已删文件」
    return success_response(users.public(updated))


async def _clear_avatar(request: Request, user_id: int, user: dict) -> dict:
    """清除头像：删文件 + 清 key（members/me 的 avatar == "" 分支）。"""
    store: AvatarStore = request.app.state.avatar_store
    updated = await users.set_avatar_key(request.app.state.family_db, user_id, "")
    store.delete(user.get("avatar_key") or "")
    return updated


@router.post("/api/v1/family/account/delete")
async def delete_account(req: ParsedRequest = Depends(parse_request),
                         user: dict = Depends(current_user),
                         db: Database = Depends(get_db)):
    """注销账号：退出家庭（创建者则转让或解散）并删除账号数据。不要求订阅。"""
    await families.delete_account(db, user["id"], now_ms())
    return success_response(None)
