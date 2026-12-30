"""常用地点（围栏）：新建、编辑、删除。创建者专属；订阅门控在路由层。"""
import json
from typing import Any, Optional

from app.errors import CODE_BUSINESS_INVALID, FamilyError
from app.family import families, geofence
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
    """新建或编辑地点。带 id 为编辑；「家」不可改名，只能改位置、地址、半径。

    返回快照 + `changes`（本次保存导致的成员到达/离开，供路由层推送）。坐标或半径实际
    变化时，对家庭所有父母成员的最新位置按新地点重算内外状态并产生事件（测试反馈
    12.29 表 row 47：改围栏后此前不重算，人已在新围栏外时永远不「跨越」、收不到提醒）。
    """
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
    changes = []
    async with db.transaction():
        # 同名判断放在事务里，和写入原子化：并发保存同名地点时，后来者拿 9028，而不是存出两个同名地点
        dup = await db.one("SELECT id FROM places WHERE family_id = ? AND name = ? AND id IS NOT ?",
                           (family_id, name, existing["id"] if existing else 0))
        if dup is not None:
            raise FamilyError(CODE_BUSINESS_INVALID, "已有同名地点，请换个名称")
        geometry_changed = True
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
            geometry_changed = (lat != existing["lat"] or lng != existing["lng"]
                                or radius != existing["radius_m"])
            await db.execute(
                "UPDATE places SET name = ?, address = ?, lat = ?, lng = ?, radius_m = ? WHERE id = ?",
                (name, address, lat, lng, radius, existing["id"]))
        # 只改名称/地址不重算：围栏几何没变，内外状态不会变
        if geometry_changed:
            changes = await _reconcile_members(db, family_id, now)
        await families.add_log(db, family_id, "常用地点已保存", name, now)
    return {**await families.snapshot(db, user_id, now), "changes": changes}


async def _reconcile_members(db: Database, family_id: int, now: int) -> list:
    """地点几何变化后，按家庭所有父母成员的最新位置重算内外状态，产生到达/离开事件。

    在调用方事务内执行。无最新位置的成员跳过（等首个上报点按 initial_state 记状态）。
    事件时间取该成员最新位置的 ts（与上报产生的事件同口径）；home_since_at 随家的 in/out
    同步。该地点的待确认标记一并清掉（状态已按新围栏定论，不再需要 2 点确认）。
    返回 [{placeId, action, placeName, isHome, ts, userId}]。
    """
    rows = await db.all(
        "SELECT id, name, lat, lng, radius_m, is_home FROM places "
        "WHERE family_id = ? AND lat IS NOT NULL AND lng IS NOT NULL", (family_id,))
    places = [{"id": r["id"], "name": r["name"], "lat": r["lat"], "lng": r["lng"],
               "radius": r["radius_m"], "isHome": bool(r["is_home"])} for r in rows]
    if not places:
        return []
    home_id = next((x["id"] for x in places if x["isHome"]), None)
    by_id = {x["id"]: x for x in places}
    rows = await db.all(
        "SELECT l.* FROM member_location l JOIN members m ON m.user_id = l.user_id "
        "WHERE m.family_id = ? AND m.role = 'parent'", (family_id,))
    changes = []
    for loc in rows:
        prev_inside = json.loads(loc["inside_place_ids"] or "[]")
        pending = json.loads(loc["pending_place_ids"] or "[]")
        inside, produced = geofence.reconcile(prev_inside, places, loc["lat"], loc["lng"])
        touched = {c["placeId"] for c in produced}
        pending = [pid for pid in pending if pid not in touched]
        if not produced and inside == sorted(prev_inside):
            continue
        home_since = loc["home_since_at"]
        if home_id in touched:
            home_action = next(c["action"] for c in produced if c["placeId"] == home_id)
            home_since = loc["ts"] if home_action == "in" else 0
        for ch in produced:
            place = by_id[ch["placeId"]]
            payload = {"placeId": place["id"], "placeName": place["name"], "action": ch["action"],
                       "isHome": place["isHome"]}
            await db.execute(
                "INSERT INTO events (family_id, actor_id, subject_id, type, payload, created_at) "
                "VALUES (?, ?, ?, 'place', ?, ?)",
                (family_id, loc["user_id"], loc["user_id"], json.dumps(payload), loc["ts"]))
            changes.append({**payload, "ts": loc["ts"], "userId": loc["user_id"]})
        await db.execute(
            "UPDATE member_location SET inside_place_ids = ?, pending_place_ids = ?, home_since_at = ? "
            "WHERE user_id = ?",
            (json.dumps(inside), json.dumps(pending), home_since, loc["user_id"]))
    return changes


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
