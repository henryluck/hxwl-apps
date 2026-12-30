"""家庭路由：建家、查邀请码、加入、邀请。"""
from fastapi import APIRouter, Depends, Request

from app.deps import ParsedRequest, parse_request
from app.errors import success_response
from app.family import families, notify
from app.family.db import Database
from app.family.dependencies import current_user, get_db, request_data, subscribed_user
from app.family.ratelimits import check_rate
from app.family.timeutil import now_ms

router = APIRouter()


@router.post("/api/v1/family/create")
async def create_family(req: ParsedRequest = Depends(parse_request),
                        user: dict = Depends(current_user),
                        db: Database = Depends(get_db)):
    """创建家庭。不要求订阅；邀请能力由邀请接口单独门控。

    data.group：头像四类（mother/father/son/daughter），建家成功时在同一事务内分配昵称与头像。
    """
    data = request_data(req)
    return success_response(await families.create_family(
        db, user["id"], data.get("role"), data.get("name"), data.get("home"), now_ms(),
        group=data.get("group")))


@router.post("/api/v1/family/lookup")
async def lookup(request: Request, req: ParsedRequest = Depends(parse_request)):
    """凭邀请码查家庭名与人数（登录前校验）。公开接口，按设备限流。"""
    check_rate(request.app.state, "lookup", req)
    return success_response(await families.lookup(request.app.state.family_db, request_data(req).get("code")))


@router.post("/api/v1/family/join")
async def join_family(request: Request, req: ParsedRequest = Depends(parse_request),
                      user: dict = Depends(subscribed_user),
                      db: Database = Depends(get_db)):
    """凭邀请码加入家庭。要求有效订阅（9020）。加入后通知创建者。data.group 同 create。"""
    check_rate(request.app.state, "join", req)
    data = request_data(req)
    snap = await families.join_family(db, user["id"], data.get("code"), data.get("role"), now_ms(),
                                      group=data.get("group"))
    fam = snap["family"]
    owner_id = (await families.get_family(db, fam["id"]))["owner_user_id"]
    await notify.push(request.app.state, fam["id"], only=(owner_id,), title="新家人加入",
                      body="有新成员加入了你创建的家庭。", data={"type": "family", "code": "F02"})
    return success_response(snap)


@router.post("/api/v1/family/invite")
async def invite(req: ParsedRequest = Depends(parse_request),
                 user: dict = Depends(subscribed_user),
                 db: Database = Depends(get_db)):
    """取邀请码与人数：仅创建者。要求有效订阅（9020）。"""
    return success_response(await families.invite_info(db, user["id"]))


@router.post("/api/v1/family/update")
async def update_family(req: ParsedRequest = Depends(parse_request),
                        user: dict = Depends(subscribed_user),
                        db: Database = Depends(get_db)):
    """改家庭名：仅创建者，要求有效订阅。"""
    return success_response(await families.update_name(db, user["id"], request_data(req).get("name"), now_ms()))


@router.post("/api/v1/family/members/me/nickname")
async def rename_nickname(req: ParsedRequest = Depends(parse_request),
                          user: dict = Depends(current_user),
                          db: Database = Depends(get_db)):
    """本人改家庭昵称（V4.12.2）：免费、不要求订阅；家庭内不重名。data {nickname, expectedRevision}。"""
    return success_response(await families.rename_nickname(db, user["id"], req.data, now_ms()))


@router.post("/api/v1/family/inactivity")
async def set_inactivity(req: ParsedRequest = Depends(parse_request),
                         user: dict = Depends(subscribed_user),
                         db: Database = Depends(get_db)):
    """久未出门提醒设置：仅创建者，要求有效订阅。"""
    return success_response(await families.set_inactivity(db, user["id"], request_data(req), now_ms()))


@router.post("/api/v1/family/members/remove")
async def remove_member(request: Request, req: ParsedRequest = Depends(parse_request),
                        user: dict = Depends(subscribed_user),
                        db: Database = Depends(get_db)):
    """移出家庭成员：仅创建者，要求有效订阅。被移出人收到 F07 通用失权通知（不含家庭详情）。"""
    from app.family import reply_templates
    target_id = request_data(req).get("userId")
    target_row = await db.one(
        "SELECT m.user_id FROM members m JOIN families f ON f.owner_user_id = ? "
        "WHERE f.id = m.family_id AND m.user_id = ?", (user["id"], target_id))
    snap = await families.remove_member(db, user["id"], target_id, now_ms())
    if target_row is not None:
        title, body = reply_templates.notice("F07")
        await notify.push_users(request.app.state, (target_row["user_id"],), title=title, body=body,
                                data={"type": "family", "code": "F07"})
    return success_response(snap)


@router.post("/api/v1/family/delete")
async def delete_family(req: ParsedRequest = Depends(parse_request),
                        user: dict = Depends(current_user),
                        db: Database = Depends(get_db)):
    """创建者删除仅剩本人的家庭（V4.12.5 G 组）。不要求订阅——删除入口不取决于订阅。

    data {familyId, expectedVersion, idempotencyKey}。result ∈ DENIED / MEMBERS_REMAIN /
    RELOAD / DELETED，四种都是 ok 回包，客户端按 result 分流（见 families.delete_family）。
    """
    data = request_data(req)
    return success_response(await families.delete_family(
        db, user["id"], data.get("familyId"), data.get("expectedVersion"),
        data.get("idempotencyKey"), now_ms()))


@router.post("/api/v1/family/leave")
async def leave(req: ParsedRequest = Depends(parse_request),
                user: dict = Depends(current_user),
                db: Database = Depends(get_db)):
    """退出家庭。不要求订阅。"""
    await families.leave_family(db, user["id"], now_ms())
    return success_response(None)


@router.post("/api/v1/family/log")
async def family_log(req: ParsedRequest = Depends(parse_request),
                     user: dict = Depends(current_user),
                     db: Database = Depends(get_db)):
    """家庭消息（成员与设置变动），倒序分页：before 游标、limit 条数（默认 50，最多 100）。"""
    m = await families.require_membership(db, user["id"])
    data = request_data(req)

    def _int(key: str, default: int) -> int:
        try:
            return int(data.get(key) or default)
        except (TypeError, ValueError):
            return default

    items = await families.list_log(db, m["family_id"], max(0, _int("before", 0)),
                                    min(100, max(1, _int("limit", 50))))
    return success_response(items)
