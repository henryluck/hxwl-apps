#!/bin/bash
# 百度步骑行静态库 → SPM library 型 xcframework（v3 · CocoaPods 8.0.0 完整包，2026-11-26 定案）
#
# v3 变更（评审后换源）：设备片改由 CocoaPods BaiduWalkNaviKit **8.0.0** 完整步骑行包重建。
# 6.5.8 的 步骑行 变体是坏对：pb 字段描述符本地化（tools 引用外部、定义成员是 local s），
# 且缺 AR 引擎核（ae/bx/bimg）、houyi TTS 核、CDuiString/CharNext（Map 无 utils.o）。
# 8.0.0 walkmap zip 全有：WalkNavi 逐成员真归档（BAR*/duar_shader*），ae/bx/bimg/houyi/
# fft/CDuiString/CharNext 全外部定义，Map 的 642 个 _fields 全外部 S。
# 源（本机 Downloads/pod-unpack/，gitignore）：pod Base/Map/WalkNavi + thirdlibs/libzstd.a
# + pod opencv2.framework + pod Masonry 预构建对象（Masonry-objects/）+ CDN zip 的 TTS 组件
# （Pod 不含 TTS，libBNOpenTTSComponent.a 仍取自 CDN zip 的 BMKWalkNaviTTS/）。
#
# Baidu 特例（2026-11-25 实测，教训见 .superpowers 台账）：
# 1. WalkNavi 501/1363 成员是 LLVM bitcode → clang 逐个编回原生 .o（device/sim 双目标）；
# 2. Baidu 对象 LC_VERSION_MIN_IPHONEOS 无 header 余量 → vtool 重平台化不可行；
# 3. sim 片借用官方 XCFramework 包（lbsyun-baidu zip）自带的 arm64-sim 静态归档
#    （Base/Map 有；WalkNavi 只编 bitcode 成员）；Masonry/opencv/TTS/zstd sim 不带
#    ——AR/TTS 代码 #if !targetEnvironment(simulator) 门（Task 6 模拟器降级对齐），
#    静态库按需拉取，sim 不引用即无未定义符号。
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
FW="$ROOT/Downloads/pod800-unpack"
POD658="$ROOT/Downloads/pod-unpack"
TTS_LIB="$FW/tts/libBNOpenTTSComponent.a"
XF="$ROOT/Downloads/xcf-unpack/BaiduMapKit-XCFramework"
OUT="$ROOT/Frameworks"
BUILD="$ROOT/.repack"
rm -rf "$BUILD" "$OUT/BaiduSDKs.xcframework"
mkdir -p "$BUILD/obj" "$BUILD/simobj" "$BUILD/device" "$BUILD/sim" "$OUT"

bc_magic() { xxd -p -l4 "$1" | tr 'A-F' 'a-f'; }

# 提取一个 thin arm64 归档的成员到目录；bitcode 成员编译为目标三元组，Mach-O 原样
# （KEEP=bc-only 时 Mach-O 成员剔除——sim-WalkNavi 用：设备 Mach-O 不能进 sim 归档）。
# 用法: expand <prefix> <archive> <objdir> <clang-target or "-> [KEEP]
expand() {
  local prefix="$1" archive="$2" d="$3" target="$4" keep="${5:-all}"
  mkdir -p "$BUILD/thin" "$d"
  lipo -thin arm64 -output "$BUILD/thin/$prefix.a" "$archive"
  # ⚠️ 用 arsplit.py 而非 ar -x：TTS 库有 9 组同名成员（md5/base64/BDSrsa/PKI/ne10 等），
  # ar -x 同名覆盖静默丢 55 个成员（评审后发现的 v1/v2/v3 通病）——分割器保留全部副本
  python3 "$ROOT/Scripts/arsplit.py" "$BUILD/thin/$prefix.a" "$d"
  rm -f "$d/__.SYMDEF SORTED" "$d/__.SYMDEF"
  local n=0 bc=0 drop=0
  for f in "$d"/*; do
    base="$(basename "$f")"
    h="$(bc_magic "$f")"
    if [ "$h" = "dec0170b" ] || [ "${h:0:4}" = "4243" ]; then
      # bitcode：dec0170b=wrapper 型，4243=裸 LLVM bitstream——两者都要编回
      if [ "$target" = "-" ]; then rm -f "$f"; bc=$((bc+1)); continue; fi
      cp "$f" "$f.bc"
      xcrun clang -target "$target" -c "$f.bc" -o "$f.compiled"
      mv "$f.compiled" "$f"
      rm -f "$f.bc"
      bc=$((bc+1))
    elif [ "$keep" = "bc-only" ]; then
      rm -f "$f"; drop=$((drop+1)); continue
    fi
    n=$((n+1))
  done
  # 归一后缀（.cc.obj/.o.2 等全收）+ 计数重命名，杜绝 mv 同名覆盖（v1~v3 通病）
  (cd "$d" && for f in *; do mv "$f" "${prefix}_$(echo "$f" | tr '.' '_').o"; done)
  # ⚠️ macOS bash 3.2 变量名解析不识 UTF-8：邻接中文的变量必须加大括号
  echo "  ${prefix}: ${n} native .o (bitcode->${bc}, dropped ${drop})"
}

# ---- device 片（8.0.0 全量；bitcode 编 arm64-ios；opencv/Masonry 沿用 6.5.8 probe 产物）----
IOS="arm64-apple-ios16.0"
expand Base     "$FW/BaiduMapAPI_Base.framework/BaiduMapAPI_Base"         "$BUILD/obj/Base"     "$IOS"
expand Map      "$FW/BaiduMapAPI_Map.framework/BaiduMapAPI_Map"           "$BUILD/obj/Map"      "$IOS"
expand WalkNavi "$FW/BaiduMapAPI_WalkNavi.framework/BaiduMapAPI_WalkNavi" "$BUILD/obj/WalkNavi" "$IOS"
# 隐私排障（评审 H4）：Base 的 4 个 BMKCrash 成员带 +load（启动即注册未捕获异常处理器
# + 上传线程带 bundleId/UDID，早于隐私同意）——repack 时剔除，链接若报 undefined 再评估
rm -f "$BUILD/obj/Base"/Base_BMKCrash*.o
mkdir -p "$BUILD/obj/Masonry" && cp "$POD658"/Masonry-objects/*.o "$BUILD/obj/Masonry/"
expand opencv   "$POD658/opencv2.framework/Versions/A/opencv2"            "$BUILD/obj/opencv"   "$IOS"
expand TTS      "$TTS_LIB"                                                "$BUILD/obj/TTS"      "$IOS"
expand zstd     "$FW/thirdlibs/libzstd.a"                                 "$BUILD/obj/zstd"     "$IOS"
libtool -static -o "$BUILD/device/BaiduSDKs.a" "$BUILD/obj"/*/*.o
# DUI 文本族补丁：8.0.0 步骑行 Map 引用 CDuiString/CharNext 但不定义（basemap 变体才带
# 定义，v1 时代已验证）——从 基础地图 包并入 utils.o（65 个 T 符号，外部定义）
lipo -thin arm64 -o "$BUILD/thin/basemap.a" \
  "$ROOT/Downloads/fw-unpack/BaiduMap_IOSSDK_v8.0.0_Frameworks/frameworks/基础地图/BaiduMapAPI_Map.framework/BaiduMapAPI_Map"
mkdir -p "$BUILD/bmfix" && (cd "$BUILD/bmfix" && ar -x "$BUILD/thin/basemap.a" utils.o \
  && mv utils.o Map_BaseMap_utils.o)
libtool -static -o "$BUILD/device/BaiduSDKs.a" "$BUILD/device/BaiduSDKs.a" "$BUILD/bmfix/Map_BaseMap_utils.o"
# 8.0.0 的 Map 带 utils.o（CDuiString/CharNext 外部定义）——不再需要 基础地图 包补丁成员，
# 也无需 GapStubsGen 补 DUI 族。

# ---- sim 片（Base/Map 借 XCF 包 arm64-sim；WalkNavi 只编 bitcode；其余不带）----
SIM="arm64-apple-ios16.0-simulator"
expand Base     "$XF/BaiduMapAPI_Base.xcframework/ios-arm64_x86_64-simulator/BaiduMapAPI_Base.framework/BaiduMapAPI_Base" "$BUILD/simobj/Base" "$SIM"
expand Map      "$XF/BaiduMapAPI_Map.xcframework/ios-arm64_x86_64-simulator/BaiduMapAPI_Map.framework/BaiduMapAPI_Map"     "$BUILD/simobj/Map"  "$SIM"
# XCF 借来的 Base/Map 依赖 zstd——sim 片必须带（XCF thirdlibs 有 arm64-sim 版）
expand zstd     "$XF/thirdlibs/libzstd.xcframework/ios-arm64_x86_64-simulator/libzstd_iphonesimulator.a" "$BUILD/simobj/zstd" "$SIM"
# 与设备片同口径：sim 片剔除 BMKCrash 成员（+load 早于隐私同意，两切片一致）
rm -f "$BUILD/simobj/Base"/Base_BMKCrash*.o
expand Utils    "$XF/BaiduMapAPI_Utils.xcframework/ios-arm64_x86_64-simulator/BaiduMapAPI_Utils.framework/BaiduMapAPI_Utils" "$BUILD/simobj/Utils" "$SIM"
# ⚠️ 两切片库名必须一致（device-/sim- 前缀会令 SPM 视作两份产物、双拷 module.modulemap
# 报 Multiple commands produce——2026-11-25 实测）
libtool -static -o "$BUILD/sim/BaiduSDKs.a" "$BUILD/simobj"/*/*.o

# 头文件不在此重排——BaiduSDKsBridge/include/ 已入库（伞头 + 拍平布局 + 引号归一），
# 此脚本只负责二进制切片；Headers 源头在 8.0.0 framework 的 Headers/（与 6.5.8 同代）。
# ---- library 型 xcframework（**免 -headers**：headers 落包内 Headers/ 由
# BaiduSDKsBridge ObjC target 引用；xcframework 带 headers 会与 AMapSDKs 在
# Xcode 共享 include/ 撞 module.modulemap，2026-11-25 实测定案）----
xcodebuild -create-xcframework \
  -library "$BUILD/device/BaiduSDKs.a" \
  -library "$BUILD/sim/BaiduSDKs.a" \
  -output "$OUT/BaiduSDKs.xcframework" >/dev/null

# ---- 资源：宿主 Copy Bundle Resources 落主包根 ----
mkdir -p "$ROOT/Resources"
cp -R "$(find "$FW" -name mapapi.bundle | head -1)" "$ROOT/Resources/"
cp -R "$(find "$FW" -name navigation.bundle | head -1)" "$ROOT/Resources/"
cp -R "$FW/tts/baiduTTSSDK.bundle" "$ROOT/Resources/"

rm -rf "$BUILD"
echo "DONE"; du -sh "$OUT/BaiduSDKs.xcframework" "$ROOT/Resources"
