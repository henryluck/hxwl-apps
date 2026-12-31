"""今日行程 · 地点汇总（在这儿吗 V4.12.6；移植交付包 03-开发参考/DayItinerary.swift）。

第 21 页「今日行程」只保留有意义的停留（stay）与连续活动（activity），不再出现
「移动 1 分钟」「位置记录」或 0 分钟的单点。与 trajectory.py（V4.12.3 30 m 分段）的关系：

  · trajectory.project  → sections / strokes / breaks：旧客户端（≤ V4.12.5）仍消费；
  · itinerary.project   → visits / edges：V4.12.6 起第 21 页消费，**只传当天原始有效点**。

口径（交付包「计算」节，参数集中在 Rules，首轮联调初值，须真机校准）：
  01 可见性与清洗：先校验权限 / 可用性；仅取当日不晚于 now 的目标成员点；精确重复去重，
     冲突 ID 或同刻无法区分的点剔除；按时刻升序。
  02 连续性：时间差 > gapMs（30 min）、显式中断（breakBefore）、无可信前驱、跨日必须断开。
     恰好 30 分钟且有连续证据可延续。
  03 活动：优先切出带相同可信 walkID 的相邻边；与相邻停留可共用端点，时长不重叠；
     短于 stayMs 不成行。
  04 区域：首个有效非途经点固定为中心（锚点不漂移）；≤ insideM（80 m）为核心，
     (insideM, outsideM]（80–120 m）为缓冲区；最近可信归属点为计时终点。
  05 场所：同一可信 siteID 可跨半径连续；相邻新场所需不同可信 ID 且连续 ≥ stayMs。
  06 离开：从第一条 > outsideM 且不属同一可信场所的有效点开始观察；至少两点且
     末点 - 首点 ≥ exitMs（3 min），期间一旦回到 ≤ outsideM 或原场所即取消本轮。
  07 重放：确认离开后回溯至首次越界，从该处重新识别下一个候选；原段截至最后可信归属点；
     未确认离开时不把待确认时间补到原段，也不绘制尚未证实的越界折线。
  08 成行：跨度 ≥ stayMs（10 min）才生成 stay / activity，倒序排列。

生产形态（无 link / walkID / siteID 证据）：服务端在 track() 里用已保存地点（places）命中
填充 siteID / alias / placeName，用 motion + 位移推断 link.kind（与 trajectory._motion_kind
同口径）；缺证据的字段保持为空，按基础区域规则处理，不猜。
"""
from __future__ import annotations

import math

INSIDE_M = 80.0
OUTSIDE_M = 120.0
EXIT_MS = 180_000
STAY_MS = 600_000
GAP_MS = 1_800_000
ZONE_OFFSET_MS = 8 * 3_600_000
COLORS = ["#B09ADE", "#9276CE", "#765CC4"]
LINE_WIDTH_PT = 3
EARTH_RADIUS_M = 6_371_000.0


def distance_m(lat1: float, lng1: float, lat2: float, lng2: float) -> float:
    p1, p2 = math.radians(lat1), math.radians(lat2)
    dlat, dlng = p2 - p1, math.radians(lng2 - lng1)
    h = math.sin(dlat / 2) ** 2 + math.cos(p1) * math.cos(p2) * math.sin(dlng / 2) ** 2
    return 2 * EARTH_RADIUS_M * math.asin(math.sqrt(h))


def _clean(value) -> str | None:
    if not isinstance(value, str):
        return None
    text = value.strip()
    return text or None


def _finite(v) -> bool:
    return isinstance(v, (int, float)) and not isinstance(v, bool) and math.isfinite(v)


def _label(points: list, site: str | None, walk: bool) -> str:
    if site is not None:
        same = [p for p in points if _clean(p.get("siteID")) == site]
        if not walk:
            for p in same:
                if (name := _clean(p.get("alias"))) is not None:
                    return name
        for p in same:
            if (name := _clean(p.get("placeName"))) is not None:
                return name
    place = next((n for n in (_clean(p.get("road")) for p in points) if n is not None), None)
    if place is None:
        place = next((n for n in (_clean(p.get("district")) for p in points) if n is not None), None)
    if place is not None:
        return place if place.endswith("附近") else place + "附近"
    return "散步" if walk else "地点待确认"


def _clear(status: str) -> dict:
    return {"status": status, "latestPointID": None, "visits": [], "edges": [], "breaks": 0}


def _normalize(p: dict, at: int) -> dict:
    link = p.get("link")
    return {"id": p["id"], "at": at, "lat": p["lat"], "lng": p["lng"],
            "siteID": _clean(p.get("siteID")), "alias": _clean(p.get("alias")),
            "placeName": _clean(p.get("placeName")), "road": _clean(p.get("road")),
            "district": _clean(p.get("district")),
            "onRoute": p.get("onRoute") is True, "breakBefore": p.get("breakBefore") is True,
            "link": link if isinstance(link, dict) else None}


def project(rows: list, ctx: dict, rules: dict | None = None) -> dict:
    """rows：同一成员当天的点（允许乱序 / 重复 / 带 quality / link / breakBefore）。

    ctx = {familyId, subjectId, canView, positionAvailable, now}；
    rules 可覆盖 insideM / outsideM / exitMs / stayMs / gapMs。
    返回 {status, latestPointID, visits[], edges[], breaks}，status ∈ ok / empty / denied /
    unavailable / invalid。
    """
    r = {"insideM": INSIDE_M, "outsideM": OUTSIDE_M, "exitMs": EXIT_MS,
         "stayMs": STAY_MS, "gapMs": GAP_MS, **(rules or {})}
    family_id, subject_id = _clean(ctx.get("familyId")), _clean(ctx.get("subjectId"))
    if not ctx.get("canView") or family_id is None or subject_id is None:
        return _clear("denied")
    if not ctx.get("positionAvailable"):
        return _clear("unavailable")
    now = ctx.get("now")
    if (not isinstance(now, int) or isinstance(now, bool) or now <= 0
            or now >= 253402300800000
            or not all(_finite(r[k]) and r[k] > 0 for k in ("insideM", "outsideM", "exitMs", "stayMs", "gapMs"))
            or not r["insideM"] < r["outsideM"]):
        return _clear("invalid")
    midnight = now - (now + ZONE_OFFSET_MS) % 86_400_000
    inside_m, outside_m = r["insideM"], r["outsideM"]
    exit_ms, stay_ms, gap_ms = r["exitMs"], r["stayMs"], r["gapMs"]

    unique: dict = {}
    conflicts: set = set()
    for p in rows:
        if not isinstance(p, dict):
            continue
        at = p.get("at", p.get("ts"))
        pid = _clean(p.get("id"))
        if (p.get("familyId") != family_id or p.get("subjectId") != subject_id
                or not isinstance(at, int) or isinstance(at, bool) or at < midnight or at > now
                or p.get("quality", "ok") != "ok"
                or not _finite(p.get("lat")) or not _finite(p.get("lng")) or pid is None):
            continue
        normalized = _normalize({**p, "id": pid}, at)
        if pid in unique and unique[pid] != normalized:
            conflicts.add(pid)   # 冲突 ID：两份都剔除
        else:
            unique[pid] = normalized
    ordered = sorted((v for k, v in unique.items() if k not in conflicts), key=lambda p: p["at"])
    pts: list = []
    i = 0
    while i < len(ordered):   # 同一毫秒多个点：不推断先后，整组剔除
        j = i
        while j + 1 < len(ordered) and ordered[j + 1]["at"] == ordered[i]["at"]:
            j += 1
        if j == i:
            pts.append(ordered[i])
        i = j + 1
    if not pts:
        return _clear("empty")
    result = _clear("ok")
    result["latestPointID"] = pts[-1]["id"]
    hidden: set[int] = set()
    connected: set[int] = set()
    walks: dict[int, str] = {}
    # A missing relationship cannot be inferred from proximity. Cut before any visit analysis.
    for i in range(1, len(pts)):
        p, prev = pts[i], pts[i - 1]
        link = p["link"]
        if (p["breakBefore"] or p["at"] - prev["at"] > gap_ms or link is None
                or link.get("from") != prev["id"] or link.get("kind") not in ("quiet", "moving")):
            result["breaks"] += 1
            continue
        connected.add(i)
        if link["kind"] == "moving" and (wid := _clean(link.get("walkID"))) is not None:
            walks[i] = wid
    # Stable runs of a different verified venue may distinguish close neighbours.
    stable: set[int] = set()
    j = 0
    while j < len(pts):
        end = j
        if not pts[j]["onRoute"] and (key := pts[j]["siteID"]) is not None:
            while (end + 1 < len(pts) and (end + 1) in connected and (end + 1) not in walks
                   and not pts[end + 1]["onRoute"] and pts[end + 1]["siteID"] == key):
                end += 1
            if pts[end]["at"] - pts[j]["at"] >= stay_ms:
                stable.add(j)
        j = end + 1

    def add(a: int, b: int, site: str | None, walk: bool = False) -> None:
        elapsed = pts[b]["at"] - pts[a]["at"]
        if elapsed < stay_ms:
            return
        kind = "activity" if walk else "stay"
        result["visits"].append({
            "id": kind + "/" + pts[a]["id"], "kind": kind,
            "name": _label(pts[a:b + 1], site, walk),
            "start": pts[a]["at"], "end": pts[b]["at"], "durationMs": elapsed,
            "firstId": pts[a]["id"], "lastId": pts[b]["id"],
            # 聚焦用代表位置（固定锚点；客户端点行聚焦用）
            "lat": pts[a]["lat"], "lng": pts[a]["lng"]})

    def aggregate(first: int, last: int) -> None:
        nonlocal hidden
        while first < last and pts[first]["onRoute"]:
            first += 1
        if last <= first:
            return
        state = {"a": first, "lastCore": first, "outside": None, "key": pts[first]["siteID"]}

        def close(through: int) -> None:
            add(state["a"], state["lastCore"], state["key"])
            # No verified exit in this interval. Hide candidate jitter up to the
            # next confirmed segment, even when several pending fixes are outside.
            if through > state["a"]:
                hidden.update(range(state["a"] + 1, through + 1))

        def reset(start: int) -> None:
            state["a"] = start
            while state["a"] < last and pts[state["a"]]["onRoute"]:
                state["a"] += 1
            state["lastCore"] = state["a"]
            state["key"] = pts[state["a"]]["siteID"]
            state["outside"] = None

        i = state["a"] + 1
        while i <= last:
            v = pts[i]["siteID"]
            d = distance_m(pts[state["a"]]["lat"], pts[state["a"]]["lng"], pts[i]["lat"], pts[i]["lng"])
            same = v is not None and v == state["key"] and not pts[i]["onRoute"]
            if not same and d > outside_m:
                k = state["outside"] if state["outside"] is not None else i
                state["outside"] = k
                if pts[i]["at"] - pts[k]["at"] >= exit_ms:
                    close(through=state["lastCore"])
                    reset(k)   # replay from the first outside fix, not the later confirmation
                    i = state["a"] + 1
                    continue
            else:
                state["outside"] = None
                if (not same and i in stable and (state["key"] is not None or d > inside_m)):
                    close(through=state["lastCore"])
                    reset(i)
                elif not pts[i]["onRoute"] and (same or d <= inside_m):
                    if state["key"] is None and i in stable:
                        state["key"] = v
                    state["lastCore"] = i
            i += 1
        close(through=last)

    # A walk and its two neighbouring stays can share an instant, never a duration.
    start = 0
    i = 1
    while i < len(pts):
        if i not in connected:
            aggregate(start, i - 1)
            start = i
        elif i in walks:
            wid = walks[i]
            aggregate(start, i - 1)
            walk_from = i - 1
            while i + 1 < len(pts) and walks.get(i + 1) == wid:
                i += 1
            venue = next((p["siteID"] for p in pts[walk_from + 1:i + 1] if p["siteID"] is not None), None)
            add(walk_from, i, venue, walk=True)
            start = i
        i += 1
    aggregate(start, len(pts) - 1)
    counts: dict = {}
    for i in range(1, len(pts)):
        if i not in connected:
            continue
        a, b = pts[i - 1], pts[i]
        link = b["link"]
        if link["kind"] != "moving" or (a["lat"] == b["lat"] and a["lng"] == b["lng"]):
            continue
        if (i in hidden and link.get("confirmed") is not True and i not in walks
                and not a["onRoute"] and not b["onRoute"]):
            continue
        seg = _clean(link.get("segmentKey"))
        key = "id:" + seg if seg is not None else "xy:" + "|".join(sorted(
            [f"{a['lat']},{a['lng']}", f"{b['lat']},{b['lng']}"]))
        counts[key] = counts.get(key, 0) + 1
        result["edges"].append({"from": a["id"], "to": b["id"], "level": min(3, counts[key]),
                                "fromTs": a["at"], "toTs": b["at"],
                                "fromLat": a["lat"], "fromLng": a["lng"],
                                "toLat": b["lat"], "toLng": b["lng"]})
    result["visits"].reverse()
    return result
