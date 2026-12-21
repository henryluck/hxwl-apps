"""定时任务：数据库租约与节奏、清理过期位置点与过期动态。"""
from app.family import jobs
from app.family.timeutil import bjt_day_start_ms
from tests.family_helpers import family_with_parent

DAY_MS = 86_400_000


async def test_leases_run_each_job_on_its_cadence(db):
    now = 1_764_300_000_000
    assert await jobs.run_once(db, now, "w1") == {"inactivity": True, "purge_points": True, "purge_feed": True}
    assert await jobs.run_once(db, now + 1, "w2") == {}  # 另一个 worker：租约未到期，不重复执行
    assert await jobs.run_once(db, now + 10 * 60_000 + 1, "w2") == {"inactivity": True, "purge_points": True}
    assert await jobs.run_once(db, now + DAY_MS + 1, "w3") == {
        "inactivity": True, "purge_points": True, "purge_feed": True}


async def test_purge_removes_expired_rows_only(db):
    owner, parent, fid = await family_with_parent(db)
    day = bjt_day_start_ms(1_764_300_000_000)
    now = day + 3_600_000
    async with db.transaction():
        for ts in (day - 1, day):
            await db.execute("INSERT INTO location_points (user_id, ts, lat, lng, accuracy) "
                             "VALUES (?, ?, 1, 1, 5)", (parent, ts))
        for created in (now - 91 * DAY_MS, now - 89 * DAY_MS):
            await db.execute("INSERT INTO events (family_id, actor_id, subject_id, type, payload, created_at) "
                             "VALUES (?, ?, ?, 'inactivity', '{}', ?)", (fid, parent, parent, created))
    await jobs.run_job(db, "purge_points", day + 5 * 60_000)
    # 00:05 还没到北京时间 00:10：前一天的位置点保留
    assert sorted(r["ts"] for r in await db.all("SELECT ts FROM location_points")) == [day - 1, day]
    await jobs.run_job(db, "purge_points", day + 15 * 60_000)
    assert [r["ts"] for r in await db.all("SELECT ts FROM location_points")] == [day]  # 00:15：清掉前一天的
    await jobs.run_job(db, "purge_feed", now)
    assert len(await db.all("SELECT * FROM events")) == 1
