"""家庭业务库表：按版本追加迁移（PRAGMA user_version 记录当前版本）。

只追加，不改已发布的版本：新表/新列写成新的 (版本号, SQL) 追加到 MIGRATIONS。
"""
import aiosqlite
from typing import List, Tuple

V1 = """
CREATE TABLE users (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    apple_sub TEXT NOT NULL UNIQUE,
    display_name TEXT NOT NULL DEFAULT '',
    phone TEXT NOT NULL DEFAULT '',
    tianxu_user_id TEXT NOT NULL DEFAULT '',
    created_at INTEGER NOT NULL
);
CREATE TABLE devices (
    device_id TEXT PRIMARY KEY,
    user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    push_token TEXT NOT NULL DEFAULT '',
    push_env TEXT NOT NULL DEFAULT '',
    model TEXT NOT NULL DEFAULT '',
    system_version TEXT NOT NULL DEFAULT '',
    app_version TEXT NOT NULL DEFAULT '',
    last_seen_at INTEGER NOT NULL
);
CREATE INDEX idx_devices_user ON devices(user_id);
CREATE TABLE families (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    name TEXT NOT NULL,
    invite_code TEXT NOT NULL UNIQUE,
    owner_user_id INTEGER NOT NULL REFERENCES users(id),
    inactivity_enabled INTEGER NOT NULL DEFAULT 1,
    inactivity_hours INTEGER NOT NULL DEFAULT 12,
    inactivity_send_msg INTEGER NOT NULL DEFAULT 1,
    inactivity_message TEXT NOT NULL DEFAULT '',
    created_at INTEGER NOT NULL
);
CREATE TABLE members (
    family_id INTEGER NOT NULL REFERENCES families(id) ON DELETE CASCADE,
    user_id INTEGER NOT NULL UNIQUE REFERENCES users(id) ON DELETE CASCADE,
    role TEXT NOT NULL CHECK (role IN ('parent', 'child')),
    joined_at INTEGER NOT NULL,
    PRIMARY KEY (family_id, user_id)
);
CREATE TABLE places (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    family_id INTEGER NOT NULL REFERENCES families(id) ON DELETE CASCADE,
    name TEXT NOT NULL,
    address TEXT NOT NULL DEFAULT '',
    lat REAL,
    lng REAL,
    radius_m INTEGER NOT NULL DEFAULT 200,
    is_home INTEGER NOT NULL DEFAULT 0,
    created_at INTEGER NOT NULL
);
CREATE TABLE member_location (
    user_id INTEGER PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
    lat REAL NOT NULL,
    lng REAL NOT NULL,
    accuracy REAL NOT NULL DEFAULT 0,
    ts INTEGER NOT NULL,
    inside_place_ids TEXT NOT NULL DEFAULT '[]',
    pending_place_ids TEXT NOT NULL DEFAULT '[]',
    home_since_at INTEGER NOT NULL DEFAULT 0,
    inactivity_triggered_at INTEGER NOT NULL DEFAULT 0
);
CREATE TABLE location_points (
    user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    ts INTEGER NOT NULL,
    lat REAL NOT NULL,
    lng REAL NOT NULL,
    accuracy REAL NOT NULL DEFAULT 0,
    PRIMARY KEY (user_id, ts)
);
CREATE TABLE entitlements (
    user_id INTEGER PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
    product_id TEXT NOT NULL,
    original_transaction_id TEXT NOT NULL DEFAULT '',
    environment TEXT NOT NULL DEFAULT '',
    expires_at INTEGER NOT NULL,
    updated_at INTEGER NOT NULL
);
CREATE TABLE messages (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    family_id INTEGER NOT NULL REFERENCES families(id) ON DELETE CASCADE,
    sender_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    recipient_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    kind TEXT NOT NULL CHECK (kind IN ('greet', 'peace')),
    body TEXT NOT NULL,
    origin TEXT NOT NULL DEFAULT 'manual',
    reply_body TEXT NOT NULL DEFAULT '',
    replied_at INTEGER NOT NULL DEFAULT 0,
    created_at INTEGER NOT NULL
);
CREATE INDEX idx_messages_family ON messages(family_id, created_at);
CREATE TABLE sos (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    family_id INTEGER NOT NULL REFERENCES families(id) ON DELETE CASCADE,
    user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    lat REAL,
    lng REAL,
    accuracy REAL,
    location_at INTEGER NOT NULL DEFAULT 0,
    state TEXT NOT NULL DEFAULT 'pending' CHECK (state IN ('pending', 'responded')),
    responder_id INTEGER,
    responded_at INTEGER NOT NULL DEFAULT 0,
    created_at INTEGER NOT NULL
);
CREATE INDEX idx_sos_family ON sos(family_id, created_at);
CREATE TABLE events (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    family_id INTEGER NOT NULL REFERENCES families(id) ON DELETE CASCADE,
    actor_id INTEGER NOT NULL,
    subject_id INTEGER NOT NULL,
    type TEXT NOT NULL,
    payload TEXT NOT NULL DEFAULT '{}',
    created_at INTEGER NOT NULL
);
CREATE INDEX idx_events_family ON events(family_id, created_at);
CREATE TABLE family_log (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    family_id INTEGER NOT NULL REFERENCES families(id) ON DELETE CASCADE,
    title TEXT NOT NULL,
    detail TEXT NOT NULL DEFAULT '',
    created_at INTEGER NOT NULL
);
CREATE TABLE job_leases (
    name TEXT PRIMARY KEY,
    owner TEXT NOT NULL,
    until INTEGER NOT NULL
);
"""

MIGRATIONS: List[Tuple[int, str]] = [(1, V1)]


async def _read_version(db) -> int:
    row = await db.one("PRAGMA user_version")
    return int(row["user_version"]) if row else 0


async def apply_migrations(db) -> int:
    """把库迁移到最新版本；返回迁移后的版本号。

    读版本、建表、写版本号整体放在 BEGIN IMMEDIATE 写锁里：多 worker 同时首启时，
    后拿到锁的一方在锁内读到的一定是已提交的最新版本，不会再按旧版本重复建表。
    若仍撞上「表已存在」（如读到了并发提交前的旧快照），重读实际版本：已应用则跳过，
    否则照常抛出让启动失败（库处于未知状态时不应继续）。
    """
    async with db.transaction():
        current = await _read_version(db)
        for version, sql in MIGRATIONS:
            if version <= current:
                continue
            try:
                # 迁移 SQL 按 ; 拆成单条执行（迁移脚本里不能有分号字面量），
                # 与版本号写入同处一个事务：要么整体生效，要么整体回滚
                for statement in sql.split(";"):
                    if statement.strip():
                        await db.execute(statement)
            except aiosqlite.OperationalError as e:
                if "already exists" not in str(e):
                    raise
                current = await _read_version(db)
                if version <= current:
                    continue  # 另一个进程刚应用完：按实际版本继续
                raise
            await db.execute(f"PRAGMA user_version = {version}")
            current = version
    return current
