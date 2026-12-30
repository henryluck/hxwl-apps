"""常用地点（围栏）路由：新建/编辑、删除。"""
from fastapi import APIRouter, Depends, Request

from app.deps import ParsedRequest, parse_request
from app.errors import success_response
from app.family import families, notify, places, reply_templates
from app.family.db import Database
from app.family.dependencies import get_db, subscribed_user
from app.family.timeutil import now_ms

router = APIRouter()


@router.post("/api/v1/family/places/save")
async def save_place(request: Request, req: ParsedRequest = Depends(parse_request),
                     user: dict = Depends(subscribed_user),
                     db: Database = Depends(get_db)):
    """新建或编辑地点（带 id 为编辑）：仅创建者，要求有效订阅。

    坐标/半径变化导致的成员到达/离开推送给其他成员（与位置上报同一套 L01–L04 文案；
    测试反馈 12.29 表 row 47：改围栏后立刻按新围栏提醒）。
    """
    result = await places.save_place(db, user["id"], req.data, now_ms())
    m = await families.get_membership(db, user["id"])
    if m is not None:
        for ch in result["changes"]:
            code = {("in", True): "L01", ("out", True): "L02",
                    ("in", False): "L03", ("out", False): "L04"}[(ch["action"], bool(ch["isHome"]))]
            title, body = reply_templates.notice(code)
            await notify.push(
                request.app.state, m["family_id"], exclude=(user["id"],), title=title, body=body,
                data={"type": "feed", "code": code})
    result.pop("changes", None)  # 推送用，不出接口
    return success_response(result)


@router.post("/api/v1/family/places/delete")
async def delete_place(req: ParsedRequest = Depends(parse_request),
                       user: dict = Depends(subscribed_user),
                       db: Database = Depends(get_db)):
    """删除地点（「家」不可删）：仅创建者，要求有效订阅。"""
    data = req.data if isinstance(req.data, dict) else {}
    return success_response(await places.delete_place(db, user["id"], data.get("id"), now_ms()))
