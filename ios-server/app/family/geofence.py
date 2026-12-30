"""围栏判定：纯函数。输入上一次的状态与地点列表，输出新状态与产生的到达/离开。"""
import math

HYSTERESIS_M = 50  # 离开判定比进入判定多留的余量（米）
EARTH_RADIUS_M = 6371008.8


def distance_m(lat1: float, lng1: float, lat2: float, lng2: float) -> float:
    """两点间球面距离（米）。"""
    p1, p2 = math.radians(lat1), math.radians(lat2)
    dlat, dlng = p2 - p1, math.radians(lng2 - lng1)
    h = math.sin(dlat / 2) ** 2 + math.cos(p1) * math.cos(p2) * math.sin(dlng / 2) ** 2
    return 2 * EARTH_RADIUS_M * math.asin(math.sqrt(h))


def initial_state(places: list, lat: float, lng: float) -> tuple:
    """首个上报点：直接记录在哪些地点内，不产生动态。返回 (inside, pending)。"""
    inside = [p["id"] for p in places if distance_m(lat, lng, p["lat"], p["lng"]) <= p["radius"]]
    return inside, []


def evaluate(prev_inside: list, pending: list, places: list, lat: float, lng: float) -> tuple:
    """对一个上报点做围栏判定，返回 (inside, pending, changes)。

    进入：连续 2 个点在半径内才到达（第一个点进 pending）。
    离开：距离超过「半径 + 50 米」才算离开；半径到「半径 + 50 米」之间保持在内。
    places: [{id, lat, lng, radius}]（调用方已剔除无坐标的地点）。
    """
    radius = {p["id"]: p["radius"] for p in places}
    dist = {p["id"]: distance_m(lat, lng, p["lat"], p["lng"]) for p in places}
    inside, changes = [], []
    for pid in prev_inside:
        if dist.get(pid, math.inf) <= radius.get(pid, 0) + HYSTERESIS_M:
            inside.append(pid)
        else:
            changes.append({"placeId": pid, "action": "out"})
    new_pending = []
    for pid in dist:
        if pid in inside:
            continue
        if dist[pid] > radius[pid]:
            continue  # 在外：之前的待确认作废
        if pid in pending:
            inside.append(pid)
            changes.append({"placeId": pid, "action": "in"})
        else:
            new_pending.append(pid)
    return inside, new_pending, changes


def reconcile(prev_inside: list, places: list, lat: float, lng: float) -> tuple:
    """地点新增/改动后，用成员的**最新位置**按新地点列表重算内外状态，返回 (inside, changes)。

    与 initial_state 同口径：按严格半径（不含 50 米滞回）判定，不经 2 点确认——这是对已知位置
    的即时重算而非新上报点。旧在内、现在不在 → out；旧不在、现在在内 → in。
    测试反馈（12.29 表 row 47）：把「家」围栏改到别处后，被守护人一直收不到提醒——
    此前只有下一个上报点跨越边界才产生事件，改围栏本身不重算，而人早已在新围栏之外，
    永远不会「跨越」。
    """
    now_inside = {p["id"] for p in places
                  if distance_m(lat, lng, p["lat"], p["lng"]) <= p["radius"]}
    known = {p["id"] for p in places}
    prev = set(pid for pid in prev_inside if pid in known)  # 已删除地点的死 id 不算「离开」
    changes = []
    for pid in prev_inside:
        if pid in known and pid not in now_inside:
            changes.append({"placeId": pid, "action": "out"})
    for p in places:
        if p["id"] in now_inside and p["id"] not in prev:
            changes.append({"placeId": p["id"], "action": "in"})
    return sorted(now_inside), changes
