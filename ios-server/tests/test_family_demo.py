"""演示家庭：按配置幂等创建，带示例轨迹与一条问候。"""
import logging

from app.family import demo_family
from app.family.timeutil import bjt_day_start_ms


async def test_demo_family_is_idempotent(db):
    now = bjt_day_start_ms(1_764_300_000_000) + 12 * 3_600_000  # 当天中午
    fid = await demo_family.ensure(db, "123456", now)
    fam = await db.one("SELECT * FROM families WHERE id = ?", (fid,))
    assert (fam["invite_code"], fam["name"]) == ("123456", "演示家庭")
    members = await db.all("SELECT u.display_name, m.role FROM members m JOIN users u ON u.id = m.user_id "
                           "WHERE m.family_id = ? ORDER BY m.joined_at", (fid,))
    assert members == [{"display_name": "小明", "role": "child"}, {"display_name": "妈妈", "role": "parent"}]
    home = await db.one("SELECT name, lat, lng FROM places WHERE family_id = ? AND is_home = 1", (fid,))
    assert home == {"name": "家", "lat": 31.2301, "lng": 121.47}
    assert (await db.one("SELECT COUNT(*) AS n FROM location_points"))["n"] == 5  # 08:00–12:00 五个点
    assert (await db.one("SELECT COUNT(*) AS n FROM messages"))["n"] == 1
    assert await demo_family.ensure(db, "123456", now + 1000) == fid
    assert await demo_family.ensure(db, "", now) is None
    assert (await db.one("SELECT COUNT(*) AS n FROM families"))["n"] == 1


async def test_malformed_code_creates_nothing_and_warns(db, caplog):
    """码不是恰好 6 位 ASCII 数字 → 每次记一条 warning 并返回 None，不建任何行。

    畸形码建出的演示家庭无法按 6 位邀请码加入，只会留下死数据；全角数字（１２３４５６）
    虽是 Unicode 数字但不接受；合法码照常创建（见 test_demo_family_is_idempotent）。
    """
    now = bjt_day_start_ms(1_764_300_000_000) + 12 * 3_600_000
    with caplog.at_level(logging.WARNING):
        for bad in ("12345", "1234567", "12a456", "abcdef", "１２３４５６"):
            assert await demo_family.ensure(db, bad, now) is None
    assert sum("DEMO_FAMILY_CODE" in r.getMessage() for r in caplog.records) == 5
    for table in ("families", "users", "members", "places", "messages", "location_points"):
        assert (await db.one(f"SELECT COUNT(*) AS n FROM {table}"))["n"] == 0
