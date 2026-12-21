"""常用地点（围栏）：新建、编辑、删除。创建者专属；订阅门控在路由层。"""
import json
from typing import Any, Optional

from app.errors import CODE_BUSINESS_INVALID, FamilyError
from app.family import families
from app.family.db import Database


def _text(value: Any, limit: int, label: str, required: bool = True) -> str:
    text = str(value or "").strip()
    if required and not text:
        raise FamilyError(CODE_BUSINESS_INVALID, f"请填写{label}")
    if len(text) > limit:
        raise FamilyError(CODE_BUSINESS_INVALID, f"{label}不能超过 {limit} 个字")
    return text


def _radius(value: Any) -> int:
    if value is None:
        return families.DEFAULT_HOME_RADIUS_M
    try:
        radius = int(value)
    except (TypeError, ValueError):
        radius = 0
    if radius not in families.ALLOWED_RADII:
        raise FamilyError(CODE_BUSINESS_INVALID, "提醒范围仅支持 100/200/300/500 米")
    return radius


def _coords(lat: Any, lng: Any) -> tuple:
    """坐标两个都给或都不给；只给一个视为不完整。"""
    la = families.coordinate(lat, -90, 90)
    lo = families.coordinate(lng, -180, 180)
    if (la is None) != (lo is None):
        raise FamilyError(CODE_BUSINESS_INVALID, "地点坐标不完整")
    return la, lo


async def _find_place(db: Database, family_id: int, place_id: Any) -> Optional[dict]:
    try:
        pid = int(place_id)
    except (TypeError, ValueError):
        pid = 0
    return await db.one("SELECT * FROM places WHERE id = ? AND family_id = ?", (pid, family_id))


async def _forget_place(db: Database, family_id: int, place_id: int) -> None:
    """地点删除后，清掉成员最新位置里的「在该地点内」标记。"""
    rows = await db.all(
        "SELECT l.user_id, l.inside_place_ids FROM member_location l "
        "JOIN members m ON m.user_id = l.user_id WHERE m.family_id = ?", (family_id,))
    for r in rows:
        ids = json.loads(r["inside_place_ids"] or "[]")
        if place_id in ids:
            await db.execute(
                "UPDATE member_location SET inside_place_ids = ? WHERE user_id = ?",
                (json.dumps([x for x in ids if x != place_id]), r["user_id"]))


async def save_place(db: Database, user_id: int, payload: Any, now: int) -> dict:
    """新建或编辑地点。带 id 为编辑；「家」不可改名，只能改位置、地址、半径。"""
    m = await families.require_membership(db, user_id)
    families.require_owner(m)
    p = payload if isinstance(payload, dict) else {}
    family_id = m["family_id"]
    existing = await _find_place(db, family_id, p.get("id")) if p.get("id") is not None else None
    if p.get("id") is not None and existing is None:
        raise FamilyError(CODE_BUSINESS_INVALID, "地点不存在")
    lat, lng = _coords(p.get("lat"), p.get("lng"))
    if existing is not None and p.get("radius") is None:
        radius = existing["radius_m"]  # 编辑未带半径 → 沿用原半径（与未带坐标沿用原坐标对称）
    else:
        radius = _radius(p.get("radius"))
    if existing is not None and existing["is_home"]:
        name = existing["name"]
        address = _text(p.get("address") or existing["address"], 40, "地址", required=False)
    else:
        name = _text(p.get("name"), 12, "地点名称")
        address = _text(p.get("address"), 40, "地址")
    async with db.transaction():
        # 同名判断放在事务里，和写入原子化：并发保存同名地点时，后来者拿 9028，而不是存出两个同名地点
        dup = await db.one("SELECT id FROM places WHERE family_id = ? AND name = ? AND id IS NOT ?",
                           (family_id, name, existing["id"] if existing else 0))
        if dup is not None:
            raise FamilyError(CODE_BUSINESS_INVALID, "已有同名地点，请换个名称")
        if existing is None:
            if lat is None:
                raise FamilyError(CODE_BUSINESS_INVALID, "请在地图上选择地点位置")
            count = await db.one("SELECT COUNT(*) AS n FROM places WHERE family_id = ?", (family_id,))
            if count["n"] >= families.MAX_PLACES:
                raise FamilyError(CODE_BUSINESS_INVALID, f"常用地点最多 {families.MAX_PLACES} 个")
            await db.execute(
                "INSERT INTO places (family_id, name, address, lat, lng, radius_m, is_home, created_at) "
                "VALUES (?, ?, ?, ?, ?, ?, 0, ?)", (family_id, name, address, lat, lng, radius, now))
        else:
            if lat is None:  # 编辑时未带坐标 → 沿用原坐标
                lat, lng = existing["lat"], existing["lng"]
            await db.execute(
                "UPDATE places SET name = ?, address = ?, lat = ?, lng = ?, radius_m = ? WHERE id = ?",
                (name, address, lat, lng, radius, existing["id"]))
        await families.add_log(db, family_id, "常用地点已保存", name, now)
    return await families.snapshot(db, user_id, now)


async def delete_place(db: Database, user_id: int, place_id: Any, now: int) -> dict:
    """删除地点。「家」不可删除。"""
    m = await families.require_membership(db, user_id)
    families.require_owner(m)
    place = await _find_place(db, m["family_id"], place_id)
    if place is None:
        raise FamilyError(CODE_BUSINESS_INVALID, "地点不存在")
    if place["is_home"]:
        raise FamilyError(CODE_BUSINESS_INVALID, "「家」不能删除，可以修改位置和范围")
    async with db.transaction():
        await db.execute("DELETE FROM places WHERE id = ?", (place["id"],))
        await _forget_place(db, m["family_id"], place["id"])
        await families.add_log(db, m["family_id"], "常用地点已删除", place["name"], now)
    return await families.snapshot(db, user_id, now)
