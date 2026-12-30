"""家庭业务库表：按版本追加迁移（PRAGMA user_version 记录当前版本）。

只追加，不改已发布的版本：新表/新列写成新的 (版本号, SQL) 追加到 MIGRATIONS。

V2（匿名会话，2026-12-22）：users 从「Apple sub 唯一准入」改为「设备匿名身份 + 可选 Apple 绑定」。
- 新增 device_user_id（设备匿名 ID，唯一；有值即可登录）
- apple_sub 改为可空（未绑定 Apple 的匿名用户为 NULL）；非空值仍唯一（部分唯一索引，
  SQLite 允许 UNIQUE 列多行 NULL，但原列是 NOT NULL，必须重建表才能放开）
重建表必须 DROP 旧 users，而子表外键引用它——PRAGMA foreign_keys 在事务内是 no-op，
所以 V2 走「事务外 DDL」路径（见 apply_migrations 的 OFF_MIGRATIONS 处理）。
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

# V2：重建 users 表（apple_sub 可空 + device_user_id 唯一）。
# 必须关外键才能 DROP 被引用的旧表，而 PRAGMA foreign_keys 在事务内无效——这段 SQL 由
# apply_migrations 在事务外执行（OFF_MIGRATIONS 集合标记），前后包 foreign_keys=OFF/ON。
# 注意：迁移框架按 ; 拆语句，SQL 里不能出现分号字面量。
V2 = """
CREATE TABLE users_v2 (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    apple_sub TEXT UNIQUE,
    device_user_id TEXT UNIQUE,
    display_name TEXT NOT NULL DEFAULT '',
    phone TEXT NOT NULL DEFAULT '',
    tianxu_user_id TEXT NOT NULL DEFAULT '',
    created_at INTEGER NOT NULL
);
INSERT INTO users_v2 (id, apple_sub, device_user_id, display_name, phone, tianxu_user_id, created_at)
    SELECT id, apple_sub, NULL, display_name, phone, tianxu_user_id, created_at FROM users;
DROP TABLE users;
ALTER TABLE users_v2 RENAME TO users;
"""

# V3（2026-12-23 头像上传）：users 加 avatar_key（头像文件名；空 = 用默认头像）。
# 文件落 data/avatars/<key>，经 StaticFiles 以 /avatars/<key> 公开读；key 含随机段不可枚举。
# 换头像时写新文件 + 删旧文件 + 覆盖 key（avatar_version 用 key 里的时间戳承载，客户端拼
# URL 带版本参数即可穿透 CDN/URLCache）。ALTER ADD COLUMN 可在事务内执行。
V3 = """
ALTER TABLE users ADD COLUMN avatar_key TEXT NOT NULL DEFAULT ''
"""

# V4（2026-12-24 V4.12.2 增量：昵称与系统头像）：members 加家庭内昵称与系统头像分配结果。
# - nickname / nickname_key / nickname_source：家庭昵称（generated=系统「用户A2D34」/ manual=本人
#   手改 / legacy=迁移时沿用 users.display_name），key 为去重比较键（trim+NFKC+lower）
# - nickname_rule_version：首次生成所用规则版本（已保存昵称不受后续规则变更影响）
# - nickname_revision：改名的条件写入版本号（客户端带 expectedRevision）
# - avatar_group / avatar_id / avatar_source / placeholder_slot：四类素材分配结果
#   （catalog=素材池 / placeholder=分类缺失或同类耗尽时的文字占位）。自选照片仍在 users.avatar_key。
# members 是复合主键表，ALTER ADD COLUMN 可在事务内执行。
# messages 加 template_id / reply_option_id（V4.12.2 问候回复模板化）：发送时冻结模板编号与
# 版本；回复只传 optionId，服务端按快照取文案，首回唯一。
V4 = """
ALTER TABLE members ADD COLUMN nickname TEXT NOT NULL DEFAULT '';
ALTER TABLE members ADD COLUMN nickname_key TEXT NOT NULL DEFAULT '';
ALTER TABLE members ADD COLUMN nickname_source TEXT NOT NULL DEFAULT '';
ALTER TABLE members ADD COLUMN nickname_rule_version TEXT NOT NULL DEFAULT '';
ALTER TABLE members ADD COLUMN nickname_revision INTEGER NOT NULL DEFAULT 1;
ALTER TABLE members ADD COLUMN avatar_group TEXT NOT NULL DEFAULT '';
ALTER TABLE members ADD COLUMN avatar_id TEXT NOT NULL DEFAULT '';
ALTER TABLE members ADD COLUMN avatar_source TEXT NOT NULL DEFAULT '';
ALTER TABLE members ADD COLUMN placeholder_slot INTEGER NOT NULL DEFAULT 0;
ALTER TABLE messages ADD COLUMN template_id TEXT NOT NULL DEFAULT '';
ALTER TABLE messages ADD COLUMN template_version INTEGER NOT NULL DEFAULT 0;
ALTER TABLE messages ADD COLUMN reply_option_id TEXT NOT NULL DEFAULT ''
"""

# V5（2026-12-25 V4.12.3 今日轨迹专项）：location_points 加 motion 列——家长端每个定位点
# 附带的运动证据（moving / quiet；空 = 旧版客户端未上报或无法判定）。轨迹投影（trajectory.py）
# 优先用它判相邻点关系；缺失时退回坐标位移推断。ALTER ADD COLUMN 可在事务内执行。
V5 = """
ALTER TABLE location_points ADD COLUMN motion TEXT NOT NULL DEFAULT ''
"""

# V6（2026-12-30 V4.12.5 删除家庭）：families 加 version——成员加入/移出、资料与规则变更时 +1，
# 客户端确认删除时携带 expectedVersion，提交时重查不一致 → RELOAD（开发规格 04 G 组：
# 「版本变化需重新确认」）。family_deletions 记录已删除家庭的 id、删除时刻与幂等键：
# 同一请求重试返回同一结果（DELETED），旧请求不得命中新家庭；加入流程凭 families 行不存在
# 自然拒绝旧邀请码（9023）。ALTER ADD COLUMN / CREATE TABLE 均可在事务内执行。
V6 = """
ALTER TABLE families ADD COLUMN version INTEGER NOT NULL DEFAULT 1;
CREATE TABLE family_deletions (
    family_id INTEGER PRIMARY KEY,
    deleted_at INTEGER NOT NULL,
    idempotency_key TEXT NOT NULL DEFAULT ''
)
"""

# V7（2026-12-30 表 row 60 父母关闭定位子女端实时提醒）：成员主动上报的定位开关状态。
# 父母端系统定位权限被关闭 / 重新打开时调 location/status 上报 enabled；服务端在
# families.list_members 与 location.track 里把 enabled=0 的成员 latest 视为 nil →
# 客户端统一落 LocationUnavailableCard（不展示过期位置）。上报新定位点自动恢复 enabled=1。
V7 = """
CREATE TABLE member_location_status (
    user_id INTEGER PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
    enabled INTEGER NOT NULL DEFAULT 1,
    updated_at INTEGER NOT NULL DEFAULT 0
)
"""

MIGRATIONS: List[Tuple[int, str]] = [(1, V1), (2, V2), (3, V3), (4, V4), (5, V5), (6, V6), (7, V7)]
# 需要在事务外执行的迁移版本（含 DROP 被外键引用的表；见 V2 注释）
OFF_MIGRATIONS = {2}


async def _read_version(db) -> int:
    row = await db.one("PRAGMA user_version")
    return int(row["user_version"]) if row else 0


async def _apply_one(db, sql: str) -> None:
    """按 ; 拆成单条执行（迁移脚本里不能有分号字面量）。"""
    for statement in sql.split(";"):
        if statement.strip():
            await db.execute(statement)


async def _apply_off_transaction(db, version: int, sql: str) -> bool:
    """事务外执行需关外键的 DDL 迁移（V2 重建 users）。返回是否实际应用。

    PRAGMA foreign_keys 在事务内是 no-op，所以顺序必须是：进程内锁 → 关外键 →
    BEGIN IMMEDIATE（库级写锁，其他 worker 的 writer 阻塞）→ 锁内重读版本（并发
    首启时后到者在此发现已被应用，直接回滚返回 False）→ 逐条 DDL → 写版本号 →
    COMMIT → 开外键。整段持锁，不存在「DDL 跑了一半被插队」的窗口。
    不用 executescript：它会先 COMMIT 挂起的事务，把 BEGIN IMMEDIATE 的保护打掉。
    """
    async with db._tx_lock:
        conn = db._conn
        await conn.execute("PRAGMA foreign_keys=OFF")
        try:
            await conn.execute("BEGIN IMMEDIATE")
            try:
                row = await (await conn.execute("PRAGMA user_version")).fetchone()
                if int(row[0]) >= version:
                    await conn.rollback()
                    return False
                for statement in sql.split(";"):
                    if statement.strip():
                        await conn.execute(statement)
                await conn.execute(f"PRAGMA user_version = {version}")
                await conn.commit()
            except BaseException:
                await conn.rollback()
                raise
        finally:
            await conn.execute("PRAGMA foreign_keys=ON")
    return True


async def apply_migrations(db) -> int:
    """把库迁移到最新版本；返回迁移后的版本号。

    读版本、建表、写版本号整体放在 BEGIN IMMEDIATE 写锁里：多 worker 同时首启时，
    后拿到锁的一方在锁内读到的一定是已提交的最新版本，不会再按旧版本重复建表。
    若仍撞上「表已存在」（如读到了并发提交前的旧快照），重读实际版本：已应用则跳过，
    否则照常抛出让启动失败（库处于未知状态时不应继续）。

    OFF_MIGRATIONS 里的版本（需 DROP 被外键引用的表）走 _apply_off_transaction：
    进程内锁 + 关外键 + BEGIN IMMEDIATE 全程持锁，锁内重读版本防并发重入。
    """
    current = await _read_version(db)
    for version, sql in MIGRATIONS:
        if version <= current:
            continue
        if version in OFF_MIGRATIONS:
            await _apply_off_transaction(db, version, sql)
            current = version
            continue
        async with db.transaction():
            current = await _read_version(db)
            if version <= current:
                continue
            try:
                await _apply_one(db, sql)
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
