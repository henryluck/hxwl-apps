"""位置上报：写入当天轨迹点、更新成员最新位置、做围栏判定并产生到达/离开动态。"""
import json
from typing import Any

from app.errors import CODE_BUSINESS_INVALID, FamilyError
from app.family import families, geofence, itinerary, trajectory
from app.family.db import Database
from app.family.timeutil import bjt_day_start_ms

MAX_POINTS_PER_BATCH = 500
MAX_POINTS_PER_DAY = 2000        # 单成员单日上限，超出丢弃
FUTURE_TOLERANCE_MS = 5 * 60_000  # 允许客户端时钟超前量
SEGMENT_GAP_MS = 30 * 60_000  # 相邻点间隔超过 30 分钟即分段


def _normalize_points(raw: Any, now: int) -> list:
    """整理上报点：只留北京时间当天、且不晚于「现在 + 5 分钟」的点；字段不合法的单点丢弃；按时间升序。

    每点可带 motion（moving / quiet，V4.12.3 运动证据）；缺失或非法值归一为空串。
    """
    if not isinstance(raw, list):
        raise FamilyError(CODE_BUSINESS_INVALID, "points 必须是数组")
    if len(raw) > MAX_POINTS_PER_BATCH:
        raise FamilyError(CODE_BUSINESS_INVALID, f"单次最多上报 {MAX_POINTS_PER_BATCH} 个位置点")
    lo, hi = bjt_day_start_ms(now), now + FUTURE_TOLERANCE_MS
    out = {}
    for item in raw:
        if not isinstance(item, dict):
            continue
        try:
            lat, lng = float(item.get("lat")), float(item.get("lng"))
            acc = max(0.0, float(item.get("acc") or 0))
            ts = int(item.get("ts"))
        except (TypeError, ValueError):
            continue
        motion = item.get("motion")
        if motion not in ("moving", "quiet"):
            motion = ""
        if -90 <= lat <= 90 and -180 <= lng <= 180 and lo <= ts <= hi:
            out[ts] = {"ts": ts, "lat": lat, "lng": lng, "acc": acc, "motion": motion}
    return [out[ts] for ts in sorted(out)]


async def _places_with_coords(db: Database, family_id: int) -> list:
    """有坐标的地点（「家」未设置坐标时不参与围栏）。"""
    rows = await db.all("SELECT id, name, lat, lng, radius_m, is_home FROM places "
                        "WHERE family_id = ? AND lat IS NOT NULL AND lng IS NOT NULL", (family_id,))
    return [{"id": r["id"], "name": r["name"], "lat": r["lat"], "lng": r["lng"],
             "radius": r["radius_m"], "isHome": bool(r["is_home"])} for r in rows]


async def _record_change(db: Database, family_id: int, user_id: int, place: dict, action: str,
                         ts: int) -> None:
    payload = {"placeId": place["id"], "placeName": place["name"], "action": action,
               "isHome": place["isHome"]}
    await db.execute(
        "INSERT INTO events (family_id, actor_id, subject_id, type, payload, created_at) "
        "VALUES (?, ?, ?, 'place', ?, ?)", (family_id, user_id, user_id, json.dumps(payload), ts))


async def set_location_status(db: Database, user_id: int, payload: Any, now: int) -> dict:
    """父母端上报系统定位开关（表 row 60）：enabled=false 时子女端 latest 视为 nil。

    仅父母身份（与位置上报同权限）；不要求订阅。重试幂等。
    """
    m = await families.require_membership(db, user_id)
    if m["role"] != "parent":
        raise FamilyError(CODE_BUSINESS_INVALID, "仅父母身份的成员上报定位状态")
    p = payload if isinstance(payload, dict) else {}
    enabled = 1 if p.get("enabled", True) else 0
    await db.execute(
        "INSERT INTO member_location_status (user_id, enabled, updated_at) VALUES (?, ?, ?) "
        "ON CONFLICT(user_id) DO UPDATE SET enabled = excluded.enabled, "
        "updated_at = excluded.updated_at",
        (user_id, enabled, now))
    return {"enabled": bool(enabled)}


async def _mark_location_enabled(db: Database, user_id: int, now: int) -> None:
    """收到新定位点 → 该成员定位开关恢复可用（覆盖此前 enabled=0 的上报）。"""
    await db.execute(
        "INSERT INTO member_location_status (user_id, enabled, updated_at) VALUES (?, 1, ?) "
        "ON CONFLICT(user_id) DO UPDATE SET enabled = 1, updated_at = excluded.updated_at",
        (user_id, now))


async def report_points(db: Database, user_id: int, payload: Any, now: int) -> dict:
    """处理一批位置点。返回 {"accepted": 写入的点数, "changes": 产生的到达/离开}。"""
    m = await families.require_membership(db, user_id)
    if m["role"] != "parent":
        raise FamilyError(CODE_BUSINESS_INVALID, "仅父母身份的成员上报位置")
    p = payload if isinstance(payload, dict) else {}
    points = _normalize_points(p.get("points"), now)
    if not points:
        return {"accepted": 0, "changes": []}
    places = await _places_with_coords(db, m["family_id"])
    by_id = {x["id"]: x for x in places}
    home_id = next((x["id"] for x in places if x["isHome"]), None)
    newest = None
    accepted, changes = 0, []
    async with db.transaction():  # 状态读取放在事务里：读-判-写原子，并发上报不会基于同一快照双发事件
        state = await db.one("SELECT * FROM member_location WHERE user_id = ?", (user_id,))
        inside = json.loads(state["inside_place_ids"]) if state else []
        pending = json.loads(state["pending_place_ids"]) if state else []
        home_since = state["home_since_at"] if state else 0
        triggered_at = state["inactivity_triggered_at"] if state else 0
        latest_ts = state["ts"] if state else None
        first = state is None  # 这批里的第一个点如果就是该成员的第一个点：只记状态
        known = set(by_id)  # 状态里已被删除的地点 id 直接丢弃：不产生事件，也不再存进状态
        inside = [pid for pid in inside if pid in known]
        pending = [pid for pid in pending if pid in known]
        used = await db.one("SELECT COUNT(*) AS n FROM location_points WHERE user_id = ? AND ts >= ?",
                            (user_id, bjt_day_start_ms(now)))
        room = max(0, MAX_POINTS_PER_DAY - used["n"])
        for pt in points:
            if accepted >= room:
                break  # 当日上限已满：其余丢弃
            stored = await db.execute_rowcount(
                "INSERT OR IGNORE INTO location_points (user_id, ts, lat, lng, accuracy, motion) "
                "VALUES (?, ?, ?, ?, ?, ?)",
                (user_id, pt["ts"], pt["lat"], pt["lng"], pt["acc"], pt["motion"]))
            if stored == 0:
                continue
            accepted += 1
            if latest_ts is not None and pt["ts"] <= latest_ts:
                continue  # 早于最新位置的点：只补轨迹，不回放围栏状态
            if first:
                inside, pending = geofence.initial_state(places, pt["lat"], pt["lng"])
                home_since = pt["ts"] if home_id in inside else 0
                first = False
            else:
                inside, pending, produced = geofence.evaluate(inside, pending, places, pt["lat"], pt["lng"])
                for ch in produced:
                    place = by_id[ch["placeId"]]
                    await _record_change(db, m["family_id"], user_id, place, ch["action"], pt["ts"])
                    changes.append({**ch, "placeName": place["name"], "isHome": place["isHome"],
                                    "ts": pt["ts"]})
                    if place["isHome"]:
                        home_since = pt["ts"] if ch["action"] == "in" else 0
            newest, latest_ts = pt, pt["ts"]
        if newest is not None:
            await db.execute(
                """INSERT INTO member_location (user_id, lat, lng, accuracy, ts, inside_place_ids,
                                                pending_place_ids, home_since_at, inactivity_triggered_at)
                   VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                   ON CONFLICT(user_id) DO UPDATE SET lat = excluded.lat, lng = excluded.lng,
                       accuracy = excluded.accuracy, ts = excluded.ts,
                       inside_place_ids = excluded.inside_place_ids,
                       pending_place_ids = excluded.pending_place_ids,
                       home_since_at = excluded.home_since_at,
                       inactivity_triggered_at = excluded.inactivity_triggered_at""",
                (user_id, newest["lat"], newest["lng"], newest["acc"], newest["ts"], json.dumps(inside),
                 json.dumps(pending), home_since, triggered_at))
    if accepted > 0:
        await _mark_location_enabled(db, user_id, now)
    return {"accepted": accepted, "changes": changes}


def split_segments(points: list) -> list:
    """按 30 分钟间隔把当天的点分成若干段（每段是一个点的数组）。"""
    segments = []
    for pt in points:
        if segments and pt["ts"] - segments[-1][-1]["ts"] <= SEGMENT_GAP_MS:
            segments[-1].append(pt)
        else:
            segments.append([pt])
    return segments


async def _place_name(db: Database, family_id: int, place_ids: list) -> str:
    """最新位置所在的地点名（在外或尚未判定时为空串）。"""
    names = []
    for pid in place_ids:
        row = await db.one("SELECT name FROM places WHERE id = ? AND family_id = ?", (pid, family_id))
        if row:
            names.append(row["name"])
    return "、".join(names)


def _itinerary_rows(points: list, places: list, family_id: int, subject_id: int) -> list:
    """trajectory.project 的有效点 → itinerary.project 的输入（V4.12.6 生产形态）。

    · id = 该成员当日 ts（点已按 ts 去重，稳定且唯一）；
    · siteID / alias / placeName：坐标落在已保存地点围栏内时填充（「家」alias=家），
      仅在坐标确在围栏内才命中，不用最近商户或围栏命中冒充；
    · link.kind：沿用 trajectory._motion_kind（motion 证据须过位移 > 两点精度之和校验），
      unknown 一律断开不猜。
    """
    out = []
    for i, p in enumerate(points):
        hit = None
        for place in places:
            if itinerary.distance_m(p["lat"], p["lng"], place["lat"], place["lng"]) <= place["radius"]:
                if hit is None or place["isHome"] or not hit["isHome"]:
                    hit = place
        row = {"id": str(p["ts"]), "ts": p["ts"], "lat": p["lat"], "lng": p["lng"],
               "familyId": str(family_id), "subjectId": str(subject_id), "quality": "ok"}
        if hit is not None:
            row["siteID"] = str(hit["id"])
            row["placeName"] = hit["name"]
            if hit["isHome"]:
                row["alias"] = "家"
        if i > 0:
            prev = points[i - 1]
            row["link"] = {"from": str(prev["ts"]), "kind": trajectory._motion_kind(
                {"lat": prev["lat"], "lng": prev["lng"], "acc": prev["acc"]},
                {"lat": p["lat"], "lng": p["lng"], "acc": p["acc"], "motion": p.get("motion")})}
        out.append(row)
    return out


def _itinerary_rows(points: list, places: list, family_id: int, subject_id: int) -> list:
    """trajectory.project 的有效点 → itinerary.project 的输入（V4.12.6 生产形态）。

    · id = 该成员当日 ts（点已按 ts 去重，稳定且唯一）；
    · siteID / alias / placeName：坐标落在已保存地点围栏内时填充（「家」alias=家），
      仅在坐标确在围栏内才命中，不用最近商户或围栏命中冒充；
    · link.kind：沿用 trajectory._motion_kind（motion 证据须过位移 > 两点精度之和校验），
      unknown 一律断开不猜。
    """
    out = []
    for i, p in enumerate(points):
        hit = None
        for place in places:
            if itinerary.distance_m(p["lat"], p["lng"], place["lat"], place["lng"]) <= place["radius"]:
                if hit is None or place["isHome"] or not hit["isHome"]:
                    hit = place
        row = {"id": str(p["ts"]), "ts": p["ts"], "lat": p["lat"], "lng": p["lng"],
               "familyId": str(family_id), "subjectId": str(subject_id), "quality": "ok"}
        if hit is not None:
            row["siteID"] = str(hit["id"])
            row["placeName"] = hit["name"]
            if hit["isHome"]:
                row["alias"] = "家"
        if i > 0:
            prev = points[i - 1]
            row["link"] = {"from": str(prev["ts"]), "kind": trajectory._motion_kind(
                {"lat": prev["lat"], "lng": prev["lng"], "acc": prev["acc"]},
                {"lat": p["lat"], "lng": p["lng"], "acc": p["acc"], "motion": p.get("motion")})}
        out.append(row)
    return out


async def track(db: Database, viewer_id: int, target_id, now: int) -> dict:
    """某位父母成员的今日轨迹（V4.12.3 分段 → V4.12.6 地点汇总）。

    V4.12.6 起「今日行程」由 visits / itineraryEdges（itinerary.project）驱动：
    · visits[]  stay 停留 / activity 连续活动，≥ 10 分钟成行，按开始时间新 → 旧倒序；
    · itineraryEdges[]  带重复着色级别的移动边，供地图画可信路线。
    旧字段 points / segments / sections / strokes / breaks / stops 继续返回（≤ V4.12.5 客户端兼容）。
    无名停留（places 未命中）的可信场所名由客户端用高德 iOS SDK 周边检索回填（V4.12.6）。
    """
    m = await families.require_membership(db, viewer_id)
    try:
        target_id = int(target_id)
    except (TypeError, ValueError):
        target_id = 0
    target = await db.one("SELECT role FROM members WHERE family_id = ? AND user_id = ?",
                          (m["family_id"], target_id))
    if target is None:
        raise FamilyError(CODE_BUSINESS_INVALID, "该成员不在家庭中")
    if target["role"] != "parent":
        raise FamilyError(CODE_BUSINESS_INVALID, "只能查看父母成员的今日轨迹")
    day_start = bjt_day_start_ms(now)
    rows = await db.all(
        "SELECT ts, lat, lng, accuracy, motion FROM location_points "
        "WHERE user_id = ? AND ts >= ? AND ts <= ? ORDER BY ts", (target_id, day_start, now))
    proj = trajectory.project([{"ts": r["ts"], "lat": r["lat"], "lng": r["lng"],
                                "acc": r["accuracy"], "motion": r["motion"] or None} for r in rows], now)
    points = proj["points"]
    # 旧字段：30 分钟分段（旧客户端兼容，口径不变）
    segments = split_segments(points)
    loc = await db.one("SELECT lat, lng, accuracy, ts, inside_place_ids FROM member_location "
                       "WHERE user_id = ?", (target_id,))
    status = await db.one("SELECT enabled FROM member_location_status WHERE user_id = ?", (target_id,))
    latest = None
    # 表 row 60：父母关闭定位（enabled=0）→ latest 视为 nil，轨迹页同样落统一提示卡
    if loc is not None and (status is None or status["enabled"]):
        latest = {"lat": loc["lat"], "lng": loc["lng"], "acc": loc["accuracy"], "ts": loc["ts"],
                  "placeName": await _place_name(db, m["family_id"],
                                                 json.loads(loc["inside_place_ids"]))}
    places = await _places_with_coords(db, m["family_id"])
    iti = itinerary.project(_itinerary_rows(points, places, m["family_id"], target_id),
                            {"familyId": str(m["family_id"]), "subjectId": str(target_id),
                             "canView": True, "positionAvailable": latest is not None, "now": now})
    visits = iti["visits"]
    return {"latest": latest, "points": points, "segments": segments,
            "sections": proj["sections"], "strokes": proj["strokes"], "breaks": proj["breaks"],
            "rejected": proj["rejected"],
            "stops": trajectory.stays(proj), "serverTime": now,
            "visits": visits, "itineraryStatus": iti["status"],
            "itineraryEdges": iti["edges"], "itineraryBreaks": iti["breaks"]}
