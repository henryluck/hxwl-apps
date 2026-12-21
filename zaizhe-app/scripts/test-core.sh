#!/bin/bash
# GuardianCore 纯逻辑测试：macOS 上 swift test（不需要模拟器）。全绿为通过标准。
set -euo pipefail
cd "$(dirname "$0")/../Packages/GuardianCore"
swift test
