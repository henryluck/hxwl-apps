"""常用地点（围栏）路由：新建/编辑、删除。"""
from fastapi import APIRouter, Depends

from app.deps import ParsedRequest, parse_request
from app.errors import success_response
from app.family import places
from app.family.db import Database
from app.family.dependencies import get_db, subscribed_user
from app.family.timeutil import now_ms

router = APIRouter()


@router.post("/api/v1/family/places/save")
async def save_place(req: ParsedRequest = Depends(parse_request),
                     user: dict = Depends(subscribed_user),
                     db: Database = Depends(get_db)):
    """新建或编辑地点（带 id 为编辑）：仅创建者，要求有效订阅。"""
    return success_response(await places.save_place(db, user["id"], req.data, now_ms()))


@router.post("/api/v1/family/places/delete")
async def delete_place(req: ParsedRequest = Depends(parse_request),
                       user: dict = Depends(subscribed_user),
                       db: Database = Depends(get_db)):
    """删除地点（「家」不可删）：仅创建者，要求有效订阅。"""
    data = req.data if isinstance(req.data, dict) else {}
    return success_response(await places.delete_place(db, user["id"], data.get("id"), now_ms()))
