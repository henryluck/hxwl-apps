"""家庭业务库：迁移建表、自动提交、事务回滚、事务与单条语句互斥。"""
import asyncio

import aiosqlite
import pytest

from app.family.db import Database
from app.family.schema import MIGRATIONS
from app.family.invite import CODE_RE, generate_invite_code

EXPECTED_TABLES = {"users", "devices", "families", "members", "places", "member_location",
                   "location_points", "entitlements", "messages", "sos", "events", "family_log",
                   "job_leases"}


async def test_migration_creates_all_tables(db):
    rows = await db.all("SELECT name FROM sqlite_master WHERE type = 'table'")
    assert EXPECTED_TABLES <= {r["name"] for r in rows}
    version = await db.one("PRAGMA user_version")
    assert version["user_version"] == len(MIGRATIONS)


async def test_execute_autocommits_outside_transaction(db):
    await db.execute("INSERT INTO users (apple_sub, display_name, created_at) VALUES ('a', '小明', 1)")
    row = await db.one("SELECT * FROM users WHERE apple_sub = 'a'")
    assert row["display_name"] == "小明"


async def test_transaction_rolls_back_on_error(db):
    with pytest.raises(RuntimeError):
        async with db.transaction():
            await db.execute("INSERT INTO users (apple_sub, display_name, created_at) VALUES ('a', 'x', 1)")
            raise RuntimeError("boom")
    assert await db.one("SELECT * FROM users WHERE apple_sub = 'a'") is None


async def test_transaction_commits_all(db):
    async with db.transaction():
        await db.execute("INSERT INTO users (apple_sub, display_name, created_at) VALUES ('a', 'x', 1)")
        await db.execute("INSERT INTO users (apple_sub, display_name, created_at) VALUES ('b', 'y', 2)")
    assert len(await db.all("SELECT * FROM users")) == 2


async def test_plain_write_waits_for_open_transaction(db):
    """事务进行期间，其他任务的单条写入排队等待，不会被并进该事务（事务回滚也不影响它）。"""
    started = asyncio.Event()

    async def failing_transaction():
        async with db.transaction():
            started.set()
            await db.execute(
                "INSERT INTO users (apple_sub, display_name, created_at) VALUES ('t', 'x', 1)")
            await asyncio.sleep(0.05)
            raise RuntimeError("boom")

    async def plain_write():
        await started.wait()
        # 事务开着时，另一个连接读不到它未提交的行（写锁内的中间状态不外泄）
        conn = await aiosqlite.connect(db.path)
        try:
            cur = await conn.execute("SELECT * FROM users WHERE apple_sub = 't'")
            assert await cur.fetchone() is None
        finally:
            await conn.close()
        await db.execute(
            "INSERT INTO users (apple_sub, display_name, created_at) VALUES ('p', 'x', 1)")

    results = await asyncio.gather(failing_transaction(), plain_write(), return_exceptions=True)
    assert isinstance(results[0], RuntimeError)
    assert results[1] is None
    assert await db.one("SELECT * FROM users WHERE apple_sub = 'p'") is not None
    assert await db.one("SELECT * FROM users WHERE apple_sub = 't'") is None  # 回滚后也不存在


async def test_opening_twice_does_not_duplicate(tmp_path):
    """迁移幂等：同一库文件再次打开不报错、版本不变。"""
    path = str(tmp_path / "again.db")
    first = Database(path)
    await first.open()
    await first.close()
    second = Database(path)
    await second.open()
    assert (await second.one("PRAGMA user_version"))["user_version"] == len(MIGRATIONS)
    await second.close()


async def test_second_open_with_forced_stale_version_recovers(tmp_path, monkeypatch):
    """首启竞态：第二个连接被迫读到过期的 user_version（0）时也不能启动失败。

    模拟多 worker 同时首建库：后到的一方在拿写锁前可能读到另一个 worker 提交前的旧版本。
    两个连接都要能 open，最终 schema 完整、版本号正确。
    """
    import aiosqlite

    path = str(tmp_path / "race.db")
    first = Database(path)
    await first.open()

    second = Database(path)
    real_execute = aiosqlite.Connection.execute
    forced = False

    class _StaleRow:
        def keys(self):
            return ["user_version"]

        def __getitem__(self, key):
            return 0 if key in (0, "user_version") else None

    class _StaleCursor:
        async def fetchone(self):
            return _StaleRow()

    async def stale_first_version_read(conn, sql, parameters=None):
        """只对 second 连接的第一次 user_version 读返回旧值 0，其余全部透传。"""
        nonlocal forced
        if (conn is second._conn and not forced
                and sql.strip().upper() == "PRAGMA USER_VERSION"):
            forced = True
            return _StaleCursor()
        return await real_execute(conn, sql, parameters)

    monkeypatch.setattr(aiosqlite.Connection, "execute", stale_first_version_read)
    try:
        await second.open()  # 旧实现：对着旧版本 0 重复建表 → "table users already exists"
        assert (await second.one("PRAGMA user_version"))["user_version"] == len(MIGRATIONS)
        rows = await second.all("SELECT name FROM sqlite_master WHERE type = 'table'")
        assert EXPECTED_TABLES <= {r["name"] for r in rows}
    finally:
        # 无论成败都要关连接：aiosqlite 线程非 daemon，不关会让进程退出时挂死
        monkeypatch.undo()
        if second._conn is not None:
            await second.close()
        await first.close()


async def test_invite_code_is_six_digits_and_unique(db):
    # families.owner_user_id 有外键约束（foreign_keys=ON），先建 owner 用户（id=1）
    await db.execute("INSERT INTO users (apple_sub, display_name, created_at) VALUES ('owner', 'x', 1)")
    codes = {await generate_invite_code(db) for _ in range(3)}
    for code in codes:
        assert CODE_RE.match(code) and not code.startswith("0")
        await db.execute(
            "INSERT INTO families (name, invite_code, owner_user_id, created_at) VALUES (?, ?, 1, 1)",
            ("f", code))
    assert len(codes) == 3
    again = await generate_invite_code(db)
    assert again not in codes  # 已占用的码不会被再次发出


async def test_writer_waits_for_another_connection(db):
    """另一个连接持有写事务时，本连接的写入会等待（busy_timeout），而不是立刻报 database is locked。"""
    other = Database(db.path)
    await other.open()
    try:
        async def hold():
            async with other.transaction():
                await asyncio.sleep(0.2)
                await other.execute("INSERT INTO users (apple_sub, display_name, created_at) VALUES ('o', 'x', 1)")

        task = asyncio.create_task(hold())
        await asyncio.sleep(0.05)  # 等对方拿到写锁
        await db.execute("INSERT INTO users (apple_sub, display_name, created_at) VALUES ('m', 'y', 1)")
        await task
        assert len(await db.all("SELECT * FROM users")) == 2
    finally:
        await other.close()
