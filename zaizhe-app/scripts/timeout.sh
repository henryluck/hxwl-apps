#!/bin/bash
# 超时保护：本机没有 timeout/gtimeout 命令，用 perl alarm 实现（alarm 定时器跨 exec 存活）。
# 用法: scripts/timeout.sh <秒> <命令...>
# 超时时进程被 SIGALRM 终止（shell 退出码 142）；正常退出码原样透传。
set -u
if [ $# -lt 2 ]; then
  echo "用法: $0 <秒> <命令...>" >&2
  exit 64
fi
SECS="$1"
shift
exec perl -e 'alarm shift; exec @ARGV' "$SECS" "$@"
