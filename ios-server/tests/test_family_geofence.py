"""围栏判定：距离计算、连续两点到达、回差带离开、首点只记状态。"""
from app.family import geofence

HOME_PLACE = {"id": 1, "name": "家", "lat": 31.23, "lng": 121.47, "radius": 200, "isHome": True}
SHOP = {"id": 2, "name": "菜市场", "lat": 31.20, "lng": 121.47, "radius": 100, "isHome": False}
PLACES = [HOME_PLACE, SHOP]


def test_distance_is_metres():
    assert abs(geofence.distance_m(0, 0, 0, 1) - 111_195) < 60
    assert geofence.distance_m(31.23, 121.47, 31.23, 121.47) == 0


def test_arrive_needs_two_consecutive_points_inside():
    inside, pending, changes = geofence.evaluate([], [], PLACES, 31.2301, 121.47)
    assert (inside, pending, changes) == ([], [1], [])  # 约 11 米：第一个点只待确认
    inside, pending, changes = geofence.evaluate(inside, pending, PLACES, 31.2301, 121.47)
    assert (inside, pending, changes) == ([1], [], [{"placeId": 1, "action": "in"}])


def test_pending_resets_when_next_point_is_outside():
    inside, pending, _ = geofence.evaluate([], [], PLACES, 31.2301, 121.47)
    inside, pending, changes = geofence.evaluate(inside, pending, PLACES, 31.2330, 121.47)
    assert (inside, pending, changes) == ([], [], [])


def test_leave_requires_radius_plus_hysteresis():
    inside, _, changes = geofence.evaluate([1], [], PLACES, 31.2320, 121.47)  # 约 222 米：回差带内
    assert (inside, changes) == ([1], [])
    inside, _, changes = geofence.evaluate(inside, [], PLACES, 31.2330, 121.47)  # 约 333 米
    assert (inside, changes) == ([], [{"placeId": 1, "action": "out"}])


def test_initial_state_records_without_events():
    assert geofence.initial_state(PLACES, 31.2301, 121.47) == ([1], [])
    assert geofence.initial_state(PLACES, 31.2330, 121.47) == ([], [])


def test_reconcile_uses_strict_radius_without_confirmation():
    """地点改动后按最新位置即时重算：旧在内现在不在 → out；旧不在现在在内 → in；不走 2 点确认。"""
    # 位置约 222 米：在 200 米严格半径外、在 +50 米滞回带内。上报判定会保持「在内」，重算按严格半径判「在外」
    inside, changes = geofence.reconcile([1], PLACES, 31.2320, 121.47)
    assert (inside, changes) == ([], [{"placeId": 1, "action": "out"}])
    # 位置约 11 米：此前在外（如围栏刚挪过来），重算立即「到达」
    inside, changes = geofence.reconcile([], PLACES, 31.2301, 121.47)
    assert (inside, changes) == ([1], [{"placeId": 1, "action": "in"}])
    # 状态未变：无事件
    assert geofence.reconcile([1], PLACES, 31.2301, 121.47) == ([1], [])
    assert geofence.reconcile([], PLACES, 31.2330, 121.47) == ([], [])
    # 状态里已删除地点的 id 不再出现在新状态里，也不产生「离开」
    inside, changes = geofence.reconcile([1, 999], PLACES, 31.2301, 121.47)
    assert (inside, changes) == ([1], [])


def test_reconcile_multiple_places():
    # 挪到菜市场附近（家约 3.3 公里外）：同时产生离开家、到达菜市场
    inside, changes = geofence.reconcile([1], PLACES, 31.2001, 121.47)
    assert inside == [2]
    assert changes == [{"placeId": 1, "action": "out"}, {"placeId": 2, "action": "in"}]
