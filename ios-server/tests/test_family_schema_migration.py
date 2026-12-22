"""schema 迁移：V1 → V2 重建 users 表（apple_sub 可空、新增 device_user_id）。

重点验证：旧行 id 与数据原样保留、子表外键引用不断、user_version 推进、重复 open 幂等。
"""
import asyncio
import sqlite3

import aiosqlite

from app.family.db import Database
from app.family.schema import MIGRATIONS, V1


def _make_v1_db(path: str) -> None:
    """手工建一个停在 V1 的库，并写入用户 + 子表数据。"""
    async def run():
        conn = await aiosqlite.connect(path)
        try:
            await conn.executescript(V1)
            await conn.execute("PRAGMA user_version = 1")
            await conn.execute(
                "INSERT INTO users (id, apple_sub, display_name, phone, created_at) "
                "VALUES (7, 'legacy-sub', '老王', '13800000000', 123)")
            await conn.execute(
                "INSERT INTO devices (device_id, user_id, push_token, push_env, model, "
                "system_version, app_version, last_seen_at) "
                "VALUES ('dev-legacy', 7, 'tok', 'production', 'iPhone', '17', '1.0', 1)")
            await conn.execute(
                "INSERT INTO families (id, name, invite_code, owner_user_id, created_at) "
                "VALUES (3, '老家', '111111', 7, 5)")
            await conn.commit()
        finally:
            await conn.close()
    asyncio.run(run())


def test_v2_migration_preserves_rows_and_fks(tmp_path):
    path = str(tmp_path / "zaizhe.db")
    _make_v1_db(path)
    db = Database(path)

    async def run():
        await db.open()
        try:
            user = await db.one("SELECT * FROM users WHERE id = 7")
            assert user["apple_sub"] == "legacy-sub"
            assert user["device_user_id"] is None
            assert user["display_name"] == "老王" and user["phone"] == "13800000000"
            dev = await db.one("SELECT * FROM devices WHERE device_id = 'dev-legacy'")
            assert dev["user_id"] == 7
            fam = await db.one("SELECT * FROM families WHERE id = 3")
            assert fam["owner_user_id"] == 7
            cols = {r["name"] for r in await db.all("PRAGMA table_info(users)")}
            assert {"apple_sub", "device_user_id"} <= cols
            ver = (await db.one("PRAGMA user_version"))["user_version"]
            assert ver == MIGRATIONS[-1][0]
            fk = (await db.one("PRAGMA foreign_keys"))["foreign_keys"]
            assert fk == 1, "迁移后外键必须重新打开"
        finally:
            await db.close()
    asyncio.run(run())


def test_v2_allows_multiple_null_apple_sub_but_keeps_unique(tmp_path):
    """apple_sub 可空且多行 NULL 合法；非空仍唯一。"""
    path = str(tmp_path / "zaizhe.db")
    db = Database(path)

    async def run():
        await db.open()
        try:
            await db.execute(
                "INSERT INTO users (apple_sub, device_user_id, created_at) VALUES (NULL, 'd1', 1)")
            await db.execute(
                "INSERT INTO users (apple_sub, device_user_id, created_at) VALUES (NULL, 'd2', 2)")
            n = (await db.one("SELECT COUNT(*) AS n FROM users WHERE apple_sub IS NULL"))["n"]
            assert n == 2
            await db.execute(
                "INSERT INTO users (apple_sub, device_user_id, created_at) VALUES ('dup', 'd3', 3)")
            try:
                await db.execute(
                    "INSERT INTO users (apple_sub, device_user_id, created_at) VALUES ('dup', 'd4', 4)")
            except sqlite3.IntegrityError:
                pass
            else:
                raise AssertionError("重复 apple_sub 应被 UNIQUE 拒绝")
        finally:
            await db.close()
    asyncio.run(run())


def test_reopen_is_idempotent(tmp_path):
    """二次 open 不再跑迁移（user_version 已是最新），不报 already exists。"""
    path = str(tmp_path / "zaizhe.db")
    _make_v1_db(path)

    async def run():
        first = Database(path)
        await first.open()
        await first.close()
        second = Database(path)
        await second.open()
        try:
            assert (await second.one("SELECT COUNT(*) AS n FROM users"))["n"] == 1
        finally:
            await second.close()
    asyncio.run(run())


def test_fresh_db_applies_both_migrations(tmp_path):
    """空库从 0 开始：V1 建表后 V2 立即重建，结果结构与 V2 一致。"""
    db = Database(str(tmp_path / "fresh.db"))

    async def run():
        await db.open()
        try:
            cols = {r["name"] for r in await db.all("PRAGMA table_info(users)")}
            assert "device_user_id" in cols
            assert (await db.one("PRAGMA user_version"))["user_version"] == MIGRATIONS[-1][0]
        finally:
            await db.close()
    asyncio.run(run())
