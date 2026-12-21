"""家庭业务数据库：SQLite（WAL）+ 版本化迁移。

每个 worker 进程持有一个连接（aiosqlite 在独立线程串行执行语句）。需要多语句原子性的
操作用 transaction()：BEGIN IMMEDIATE + 进程内互斥，避免并发请求的语句被并进同一事务。
"""
import asyncio
from contextlib import asynccontextmanager
from pathlib import Path
from typing import Any, Iterable, Optional

import aiosqlite

from app.family.schema import apply_migrations


class Database:
    """单连接的 SQLite 访问层。"""

    def __init__(self, path: str):
        self.path = path
        self._conn: Optional[aiosqlite.Connection] = None
        self._tx_lock = asyncio.Lock()
        self._tx_owner: Optional[asyncio.Task] = None  # 正在持有事务的任务；None = 当前没有事务

    async def open(self) -> None:
        """打开连接、开启 WAL 与外键、执行迁移。"""
        if self.path != ":memory:":
            Path(self.path).parent.mkdir(parents=True, exist_ok=True)
        self._conn = await aiosqlite.connect(self.path)
        self._conn.row_factory = aiosqlite.Row
        # 多 worker 进程并发写同一库文件时等写锁最多 5 秒，而不是立刻报 database is locked
        await self._conn.execute("PRAGMA busy_timeout=5000")
        if self.path != ":memory:":
            await self._conn.execute("PRAGMA journal_mode=WAL")
        await self._conn.execute("PRAGMA foreign_keys=ON")
        await apply_migrations(self)

    async def close(self) -> None:
        if self._conn is not None:
            await self._conn.close()
            self._conn = None

    @asynccontextmanager
    async def transaction(self):
        """原子事务：成功提交，异常回滚。同一进程内的事务串行执行；事务进行期间，
        其他任务的语句排队等待，不会被并进这个事务。"""
        async with self._tx_lock:
            await self._conn.execute("BEGIN IMMEDIATE")
            self._tx_owner = asyncio.current_task()
            try:
                yield self
            except BaseException:
                await self._conn.rollback()
                raise
            else:
                await self._conn.commit()
            finally:
                self._tx_owner = None

    async def _run(self, sql: str, params: Iterable[Any]):
        """执行一条语句。事务持有者的语句直接执行（由事务统一提交/回滚）；
        其他语句自动提交，且若有事务进行中则等它结束。"""
        if self._tx_owner is not None and self._tx_owner is asyncio.current_task():
            return await self._conn.execute(sql, tuple(params))
        async with self._tx_lock:
            cur = await self._conn.execute(sql, tuple(params))
            await self._conn.commit()
            return cur

    async def execute(self, sql: str, params: Iterable[Any] = ()) -> int:
        """执行写语句；事务外自动提交。返回 lastrowid。"""
        cur = await self._run(sql, params)
        return cur.lastrowid

    async def execute_rowcount(self, sql: str, params: Iterable[Any] = ()) -> int:
        """执行写语句并返回受影响行数（INSERT OR IGNORE / UPDATE / DELETE 判断是否生效用）。"""
        cur = await self._run(sql, params)
        return cur.rowcount

    async def one(self, sql: str, params: Iterable[Any] = ()) -> Optional[dict]:
        cur = await self._run(sql, params)
        row = await cur.fetchone()
        return dict(row) if row else None

    async def all(self, sql: str, params: Iterable[Any] = ()) -> list:
        cur = await self._run(sql, params)
        return [dict(r) for r in await cur.fetchall()]
