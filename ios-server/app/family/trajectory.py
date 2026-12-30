"""今日轨迹投影（在这儿吗 V4.12.3 今日轨迹专项；对齐交付包 trajectory.js 的 project）。

把某位成员「北京时间当天」的有效定位点整理成展示层直接消费的四组数据：
  - points[]   有效点（时间升序、去重、同毫秒冲突不展示）
  - sections[] 行程分段（stay 停留 / move 移动 / observation 位置记录），正序
  - strokes[]  每个已证实的非零移动边（带重复次数着色级别）
  - breaks[]   断开原因（interrupted / gap / unconfirmed / outsideAnchor）

参数（参数.json 固定快照；radiusM / stayMs 为本轮验证初值，须结合真机定位质量校准）：
  radiusM = 30      停留半径（固定中心 = 本段首个可信点，不随后续点漂移）
  stayMs  = 600000  停留时长 ≥ 10 分钟（V4.12.5 T 组：由 15 分钟下调）
  breakMs = 1800000 相邻有效点相隔 > 30 分钟分段（沿用 R066）
  zoneOffsetMs = 28800000  北京时间日界

相邻点活动判断，两种输入形态：
  A. 交付包参考形态（每点带 id / quality / link{from,kind} / breakBefore）：只有 quality=ok
     参与；link.from 必须指向**前一有效点**的 id，否则断开（unconfirmed）；kind ∈
     moving/quiet/unknown，unknown 一律断开不猜；breakBefore=true 断开（interrupted）。
  B. 生产形态（每点带 motion）：motion ∈ moving/quiet 作为证据，但仍要过坐标合理性校验
     （见 _motion_kind）；缺失时按位移/精度推断——位移 ≥ MOTION_DISP_M 且 > 两点精度 →
     moving；位移 ≤ 精度量级 → quiet；其余 unknown。
真实数据只有坐标（旧版家长端未上报 motion）时走 B 的推断分支，宁可保留观测不补路线。

motion 证据不单独定案（2026-12-26 生产回归 row：轨迹「太密」成毛线球）：
  真机静止时 CMMotionActivity 会零星吐 walking(low→medium)，且 kCLLocationAccuracyNearestTenMeters
  下精度常在 20~50 m，两点间 10 秒「位移」28 m 实为定位抖动。生产库实测（user 6，11.8 h）：
  373 点中 61% 相邻间隔 < 60 秒，间隔 < 10 秒的点对里 96 对标 moving 而中位位移仅 28 m。
  若对 motion=moving 无条件信任，这些抖动全部变成已证实的移动边。因此 moving 必须同时满足
  「位移 > 两点精度之和」，否则降级 unknown 断开；quiet 仍可直接采用（静止不画线，误判代价低）。

生产形态的精度容差（仅 B 形态，不影响 A 形态对齐交付包）：
  真机静止时 GPS 在 ±(20~85) m 精度下坐标会漂 40~60 m，若严格按 30 m 固定中心切段，一位
  静止用户一天会被切成上百段「位置记录」（同秒重复）。因此 B 形态下停留半径按
  RADIUS_M + max(两点半径精度, 0) 放宽：位移没有超出定位误差本身，不能证明离开了停留点。
  A 形态（交付包 link 精确）半径仍严格 30 m。
"""
from __future__ import annotations

import math

RADIUS_M = 30
STAY_MS = 10 * 60_000
BREAK_MS = 30 * 60_000
ZONE_OFFSET_MS = 8 * 3_600_000
COLORS = ["#B09ADE", "#9276CE", "#765CC4"]
LINE_WIDTH_PT = 3
MOTION_KINDS = ("moving", "quiet")
# 坐标位移推断 moving 的门槛（与客户端 LocationCadence.movingDistanceMeters 同值）
MOTION_DISP_M = 25.0
# 单点最大可信精度（米）：超过视为粗定位（WiFi/基站），不参与轨迹投影
# 生产库实测最差 2000 m；100 m 以上的点画进轨迹只会把线拽偏
MAX_ACC_M = 100.0
EARTH_RADIUS_M = 6_371_000.0


def day_index(ts_ms: int) -> int:
    return (ts_ms + ZONE_OFFSET_MS) // 86_400_000


def distance_m(lat1: float, lng1: float, lat2: float, lng2: float) -> float:
    p1, p2 = math.radians(lat1), math.radians(lat2)
    dlat, dlng = p2 - p1, math.radians(lng2 - lng1)
    h = math.sin(dlat / 2) ** 2 + math.cos(p1) * math.cos(p2) * math.sin(dlng / 2) ** 2
    return 2 * EARTH_RADIUS_M * math.asin(math.sqrt(h))


def _clear(status: str) -> dict:
    return {"status": status, "points": [], "sections": [], "strokes": [], "breaks": [], "rejected": 0}


def _quality_ok(p: dict) -> bool:
    q = p.get("quality")
    return q is None or q == "ok"


def _acc_ok(p: dict) -> bool:
    """精度门槛：acc > MAX_ACC_M 的粗定位不参与投影（A 形态交付包 acc 恒 0，不受影响）。"""
    return float(p.get("acc") or 0) <= MAX_ACC_M


def _motion_kind(prev: dict, cur: dict) -> str:
    """生产形态：motion 作为证据但仍过坐标校验；缺失时按位移/精度推断（拿不准返回 unknown，不猜）。

    motion=moving 必须同时满足「位移 > 两点精度之和」才采信——精度 20~50 m 时 10 秒
    「位移」28 m 是定位抖动而非真实移动（见模块 docstring）。落在误差量级内的 moving
    判为 **quiet** 而非 unknown：既不画线（抖动不出边），又保持时间连续（不制造断点），
    后续真移动时该段自然收束成一次短暂 observation。quiet 误判代价低，直接采用。
    """
    disp = distance_m(prev["lat"], prev["lng"], cur["lat"], cur["lng"])
    acc = max(float(prev.get("acc") or 0), float(cur.get("acc") or 0))
    acc_sum = float(prev.get("acc") or 0) + float(cur.get("acc") or 0)
    motion = cur.get("motion")
    if motion == "quiet":
        return "quiet"
    if motion == "moving":
        return "moving" if disp > acc_sum else "quiet"
    if disp >= MOTION_DISP_M and disp > acc:
        return "moving"
    if disp <= max(acc, 5.0):
        return "quiet"
    return "unknown"


def _edge_key(a: dict, b: dict) -> str:
    # 优先用上游确认的 segmentKey（仅同一原子路段；双向共享）；否则几何完全重合的无向端点对
    seg = (b.get("link") or {}).get("segmentKey") if isinstance(b.get("link"), dict) else None
    if isinstance(seg, str) and seg.strip():
        return "ref:" + seg.strip()
    return "xy:" + "|".join(sorted([f"{a['lat']:.7f},{a['lng']:.7f}",
                                     f"{b['lat']:.7f},{b['lng']:.7f}"]))


def _ink(edges: list) -> list:
    """重复路段着色：几何完全重合（无向端点对）共用次数；首次浅紫、第二次加深、第三次起固定。"""
    hits: dict = {}
    out = []
    for a, b in edges:
        key = _edge_key(a, b)
        count = hits.get(key, 0) + 1
        hits[key] = count
        level = min(count, len(COLORS))
        out.append({"from": a["ts"], "to": b["ts"], "level": level,
                    "stroke": COLORS[level - 1], "width": LINE_WIDTH_PT,
                    "fromLat": a["lat"], "fromLng": a["lng"],
                    "toLat": b["lat"], "toLng": b["lng"]})
    return out


def project(rows: list, now: int, can_view: bool = True, scope: tuple | None = None) -> dict:
    """rows：同一成员当天的点（允许乱序/重复/带 quality/link/motion）。

    scope=(familyId, subjectId) 时按交付包口径做对象隔离过滤。
    返回 {status, points, sections, strokes, breaks, rejected}，status ∈ ok / empty / denied。
    被作用域或日期排除的点不计入 rejected；quality 非 ok、同毫秒冲突的数量计入 rejected。
    """
    if not can_view:
        return _clear("denied")
    if not isinstance(now, int) or not isinstance(rows, list):
        raise ValueError("INVALID_INPUT")
    result = _clear("empty")
    by_ts: dict = {}
    today = day_index(now)
    for p in rows:
        if not p or not isinstance(p.get("ts"), int) or p["ts"] > now or day_index(p["ts"]) != today:
            continue
        if scope is not None and (p.get("familyId") != scope[0] or p.get("subjectId") != scope[1]):
            continue
        lat, lng = p.get("lat"), p.get("lng")
        if not (isinstance(lat, (int, float)) and isinstance(lng, (int, float))
                and math.isfinite(lat) and math.isfinite(lng)):
            result["rejected"] += 1
            continue
        if not _quality_ok(p):
            result["rejected"] += 1
            continue
        if not _acc_ok(p):
            result["rejected"] += 1   # 粗定位（acc > 100 m）不参与投影
            continue
        same = by_ts.setdefault(p["ts"], [])
        if not any(q["lat"] == p["lat"] and q["lng"] == p["lng"] for q in same):
            same.append(p)
    ordered: list = []
    for ts in sorted(by_ts):
        group = by_ts[ts]
        if len(group) > 1:
            # 同一毫秒多个不同位置：不推断先后，整组不展示
            result["rejected"] += len(group)
            continue
        ordered.append(group[0])
    if not ordered:
        return result
    result["status"] = "ok"
    result["points"] = [{"ts": p["ts"], "lat": p["lat"], "lng": p["lng"], "acc": p.get("acc") or 0}
                        for p in ordered]
    # A 形态（交付包带 link 精确口径）不经过 B 形态的展示简化（见 _merge_pauses_into_moves）
    is_link_form = any(isinstance(p.get("link"), dict) for p in ordered)
    edges: list = []
    sections: list = []
    breaks: list = []
    open_seg: dict | None = None

    def flush() -> None:
        nonlocal open_seg
        if open_seg is None:
            return
        a, b = open_seg["members"][0], open_seg["members"][-1]
        elapsed = b["ts"] - a["ts"]
        if open_seg["type"] == "move":
            kind = "move"
        else:
            kind = "stay" if elapsed >= STAY_MS else "observation"
        sections.append({"kind": kind, "start": a["ts"], "end": b["ts"],
                         "durationMs": None if kind == "observation" else elapsed,
                         "anchorTs": None if kind == "move" else a["ts"],
                         "anchorLat": None if kind == "move" else a["lat"],
                         "anchorLng": None if kind == "move" else a["lng"],
                         "pointCount": len(open_seg["members"])})
        open_seg = None

    def first(p: dict) -> None:
        nonlocal open_seg
        open_seg = {"type": "candidate", "members": [p]}

    def cut(a: dict, b: dict, reason: str) -> None:
        flush()
        breaks.append({"from": a["ts"], "to": b["ts"], "reason": reason})
        first(b)

    def link_kind(a: dict, b: dict) -> tuple:
        """A 形态（带 link）优先；否则 B 形态（motion / 坐标推断）。
        返回 (kind, precise)：precise=True 表示走的是交付包 link 精确口径，半径严格 30 m；
        precise=False 为生产推断口径，停留半径按定位精度放宽。kind 多一个 unlinked。"""
        link = b.get("link")
        if isinstance(link, dict):
            if link.get("from") != a.get("id"):
                return "unlinked", True
            k = link.get("kind")
            return (k if k in MOTION_KINDS or k == "unknown" else "unknown"), True
        return _motion_kind(a, b), False

    def anchor_radius(a: dict, b: dict) -> float:
        """B 形态停留半径：30 m + 两点精度较大值（精度 ≤ 0 时与 A 形态一致）。"""
        return RADIUS_M + max(float(a.get("acc") or 0), float(b.get("acc") or 0), 0.0)

    first(ordered[0])
    for i in range(1, len(ordered)):
        a, b = ordered[i - 1], ordered[i]
        if b.get("breakBefore"):
            cut(a, b, "interrupted")
            continue
        if b["ts"] - a["ts"] > BREAK_MS:
            cut(a, b, "gap")
            continue
        kind, precise = link_kind(a, b)
        if kind in ("unknown", "unlinked"):
            cut(a, b, "unconfirmed")
            continue
        if kind == "moving":
            if open_seg is None:
                open_seg = {"type": "move", "members": [a]}
            elif open_seg["type"] != "move":
                if len(open_seg["members"]) > 1:
                    flush()
                    open_seg = {"type": "move", "members": [a]}
                else:
                    open_seg = {"type": "move", "members": [a]}
            open_seg["members"].append(b)
            if a["lat"] != b["lat"] or a["lng"] != b["lng"]:
                edges.append((a, b))
        else:
            if open_seg is None:
                first(a)
            elif open_seg["type"] == "move":
                flush()
                first(a)
            anchor = open_seg["members"][0]
            radius = RADIUS_M if precise else anchor_radius(anchor, b)
            if distance_m(anchor["lat"], anchor["lng"], b["lat"], b["lng"]) > radius:
                # 上一段移动的末点不再单独生成一条相同记录（对齐 trajectory.js）
                if len(open_seg["members"]) == 1 and sections and sections[-1]["kind"] == "move" \
                        and sections[-1]["end"] == a["ts"]:
                    open_seg = None
                cut(a, b, "outsideAnchor")
                continue
            open_seg["members"].append(b)
    flush()
    if not is_link_form:
        sections = _merge_pauses_into_moves(sections)
    result["sections"] = sections
    result["breaks"] = breaks
    result["strokes"] = _ink(edges)
    return result


def _merge_pauses_into_moves(sections: list) -> list:
    """B 形态（生产推断）展示简化：把夹在移动段之间的 observation 并入同一次移动。

    生产数据里一次出行中 GPS 抖动 / 短暂停顿会产生一串「移动 / 位置记录 / 移动」交替的
    短段——「今日行程」因此密密麻麻，且「位置记录」没有地名。这些 observation 未满
    STAY_MS（10 分钟），不是真正的停留，只是行程中的短暂停顿：展示上归入同一段移动
    更符合直觉（起止时间覆盖整段行程）。A 形态（交付包 link 精确口径）不经过这里，
    样本期望的 kinds 不变。
    """
    if not any(s["kind"] == "observation" for s in sections):
        return sections
    out: list = []
    i, n = 0, len(sections)
    while i < n:
        if sections[i]["kind"] == "stay":
            out.append(dict(sections[i]))
            i += 1
            continue
        j = i
        while j < n and sections[j]["kind"] != "stay":
            j += 1
        run = sections[i:j]
        if any(s["kind"] == "move" for s in run):
            out.append({"kind": "move", "start": run[0]["start"], "end": run[-1]["end"],
                        "durationMs": run[-1]["end"] - run[0]["start"],
                        "anchorTs": None, "anchorLat": None, "anchorLng": None,
                        "pointCount": sum(s["pointCount"] for s in run)})
        else:
            out.extend(dict(s) for s in run)
        i = j
    return out


def stays(result: dict) -> list:
    """从 sections 派生停留记录（V4.12.3 口径：固定中心 30 m；V4.12.5 起停留 ≥ 10 分钟）。"""
    return [{"lat": s["anchorLat"], "lng": s["anchorLng"], "arriveAt": s["start"],
             "leaveAt": s["end"], "pointCount": s["pointCount"]}
            for s in result["sections"] if s["kind"] == "stay"]
