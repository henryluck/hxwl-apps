#!/usr/bin/env bash
#
# Edge API 数据备份（幂等；由 systemd timer 每天 02:00 触发）
#
# 备份内容（/opt/edge-api）：
#   data/*.db      —— SQLite 用 .backup() 做一致性快照（库开着 WAL，直接 cp 会拿到半截事务）
#   data/avatars/  —— 用户头像（tar）
#   .env / keys/   —— 配置与密钥（恢复时必需，一并带上）
#
# 保留策略：滚动保留最近 N 天（默认 3），按目录名日期裁剪。
# 备份目录：/opt/edge-api-backups/<YYYYMMDD-HHMM>/  （与 app 目录分离，app 整体重建也不会丢）
#
# 用法：
#   scripts/backup_data.sh                 # 备份到默认目录
#   BACKUP_ROOT=/mnt/nas/backup scripts/backup_data.sh
#   KEEP_DAYS=7 scripts/backup_data.sh
#   DRY_RUN=1 scripts/backup_data.sh       # 只打印将删除的旧备份
#
set -euo pipefail

APP_DIR="${APP_DIR:-/opt/edge-api}"
BACKUP_ROOT="${BACKUP_ROOT:-/opt/edge-api-backups}"
KEEP_DAYS="${KEEP_DAYS:-3}"
DRY_RUN="${DRY_RUN:-0}"
PY="$APP_DIR/.venv/bin/python"

log() { printf '[backup %s] %s\n' "$(date '+%F %T')" "$*"; }
die() { printf '[backup %s] ERROR: %s\n' "$(date '+%F %T')" "$*" >&2; exit 1; }

[ -d "$APP_DIR/data" ] || die "找不到 $APP_DIR/data"
[ -x "$PY" ]           || die "找不到 $PY"

STAMP="$(date '+%Y%m%d-%H%M')"
DEST="$BACKUP_ROOT/$STAMP"
mkdir -p "$DEST"

# ---------------------------------------------------------------- 1. SQLite 一致性快照
# 服务运行中、WAL 模式，用 sqlite3.Connection.backup() 拷贝（等价于 CLI 的 .backup）。
# 逐库处理：单库失败不中断其余库，但最终以非零退出，便于 journalctl 发现。
FAIL=0
for db in "$APP_DIR"/data/*.db; do
    [ -f "$db" ] || continue
    name="$(basename "$db")"
    if "$PY" - "$db" "$DEST/$name" <<'PYEOF'
import sqlite3, sys
src, dst = sys.argv[1], sys.argv[2]
with sqlite3.connect(f"file:{src}?mode=ro", uri=True) as s, sqlite3.connect(dst) as d:
    s.backup(d)
    ok = d.execute("PRAGMA integrity_check").fetchone()[0]
    if ok != "ok":
        print(f"integrity_check FAILED: {ok}", file=sys.stderr)
        sys.exit(1)
print(f"  {dst} ok")
PYEOF
    then
        log "SQLite 快照 $name 完成（integrity_check ok）"
    else
        log "SQLite 快照 $name 失败"
        FAIL=1
    fi
done

# ---------------------------------------------------------------- 2. 文件资产 + 配置
tar czf "$DEST/files.tar.gz" -C "$APP_DIR" \
    --ignore-failed-read \
    data/avatars .env keys \
    data/paywall_strategy_map.json 2>/dev/null || true
log "files.tar.gz $(du -h "$DEST/files.tar.gz" | cut -f1)"

# ---------------------------------------------------------------- 3. 校验清单
( cd "$DEST" && find . -type f ! -name SHA256SUMS -exec sha256sum {} \; ) > "$DEST/SHA256SUMS"

# ---------------------------------------------------------------- 4. 滚动清理
# 保留最近 KEEP_DAYS 个"按天去重"的备份目录；同一天多次手动跑的也一起保留，不会误删。
# 只认本脚本命名的目录（YYYYMMDD-HHMM，纯数字+连字符），其他内容不碰。
mapfile -t ALL < <(ls -1 "$BACKUP_ROOT" 2>/dev/null | grep -E '^[0-9]{8}-[0-9]{4}$' | sort)
DAYS="$(printf '%s\n' "${ALL[@]:-}" | cut -d- -f1 | sort -u | tail -n "$KEEP_DAYS")"
for d in "${ALL[@]:-}"; do
    [ -n "$d" ] || continue
    day="${d%%-*}"
    if ! printf '%s\n' "$DAYS" | grep -qx "$day"; then
        if [ "$DRY_RUN" = "1" ]; then
            log "DRY_RUN 将删除 $BACKUP_ROOT/$d"
        else
            rm -rf "$BACKUP_ROOT/$d"
            log "已删除过期备份 $d"
        fi
    fi
done

if [ "$FAIL" -ne 0 ]; then
    die "部分 SQLite 快照失败，见上文"
fi
log "完成 → $DEST（保留 ${KEEP_DAYS} 天）"
