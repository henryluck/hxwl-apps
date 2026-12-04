# BaiduMapKit vendored 二进制台账

> 2026-11-25 匿名 CDN 直链下载（无需控制台登录），版本与校验值如下；升级时在此追加记录。

## BaiduMap_IOSSDK_v8.0.0_Frameworks.zip（步骑行+地图 分包版 · 主包）

- URL: `https://mapopen-pub-iossdk.cdn.bcebos.com/map/v_8_0_0/BaiduMap_IOSSDK_v8.0.0_Frameworks.zip`
- 大小: 600,083,051 bytes（572MB）
- SHA256: `2886a23459e31d1aff51ca94864406bfeeff5fb9895895ab3f77faf79cc3a50f`
- 来源页: https://lbsyun.baidu.com/faq/api?title=iossdk/sdkiosdev-download
- 内容（`frameworks/步骑行+地图/`，本项目实际依赖集）：
  - `BaiduMapAPI_Base.framework`（131M）
  - `BaiduMapAPI_Map.framework`（394M，含模拟器切片）
  - `BaiduMapAPI_WalkNavi.framework`（128M，步行 AR 导航）
  - `BaiduMapAPI_Search.framework`（5.6M）/ `BaiduMapAPI_Utils.framework`（944K）
  - `BMKWalkNaviTTS/`（152M）：`libBNOpenTTSComponent.a` + `baiduTTSSDK.bundle`（**离线语音引擎+模型，离在线融合**——无需百度智能云语音控制台另下）
  - `Masonry.framework`（1.8M）、`opencv/opencv2.framework`（238M，AR 依赖）
  - `thirdlibs/libzstd.a`（1.6M）
  - ⚠️ 包内**无 openssl libssl/libcrypto**——环境配置文档所述 thirdlib openssl 未随 v8.0.0 分包下发，实施时确认 Base 包是否已内置 HTTPS 能力，缺则另补并记录于此

## BaiduMapKit-XCFrameworkV8.0.0.zip（纯地图 xcframework 版 · 备用）

- URL: `https://lbsyun-baidu.cdn.bcebos.com/iossdk/map/8.0.0/BaiduMapKit-XCFrameworkV8.0.0.zip`
- 大小: 298,484,460 bytes（285MB）
- SHA256: `8f31e4ff33be0e0db096e80133b5c435130080a3ab225d2baf248d3a5d54889b`
- 内容: Base/Map/Search/Bus/Utils xcframework + libzstd——**不含 WalkNavi/TTS/opencv**，留作降级备料，本集成不用

## 钥匙（进 spec.json integrations.baidu，仓库明文惯例）

- AK（百度地图，绑定 com.jlsk.qnzndh）
- TTS AppID / API Key / Secret Key（BMKWalkNaviTTS 组件鉴权用）

## Git 策略（设计人定，2026-11-25）

- 两个 zip 合计 ~857MB，**不进 git**（`.gitignore` 加 `Packages/BaiduMapKit/Downloads/`；对比 AMapKit/Downloads 180M 已入库的旧例，900M 入库代价过高）
- 复现靠本台账（URL+SHA256）；`Frameworks/` 只 vend 实际链接的子集

---

## 转制终局（2026-11-25 夜，八轮排障定案）

**最终架构**（repack.sh 即此形态）：
- `Frameworks/BaiduSDKs.xcframework`：**library 型、无 -headers**（带 headers 的 library 型会与 AMapSDKs 在 Xcode 共享 `<products>/include/` 撞 `module.modulemap`——"Multiple commands produce"，清 DerivedData 也不救）
  - ios-arm64：7 库全量（Base/Map/WalkNavi/Masonry/opencv/TTS/zstd，WalkNavi 501 个 bitcode 成员 clang 编回）
  - ios-arm64-simulator：Base/Map/Utils/zstd（借 XCF 包 arm64-sim 切片 + WalkNavi bitcode 成员——**注意 sim 档保留 WalkNavi-bc 但运行时不可用**，见下）
- `Sources/BaiduSDKsBridge/`：ObjC 桥 target，SDK 头**拍平**进 `include/`（伞头旁禁子目录；三 SDK 头零重名已验）提供 `BaiduSDKsBridge` 模块，Swift 侧 `@_exported import` 转发
- 头改写两处：`<BaiduMapAPI_Base_Navi/…>` → 同名引用（Pod 拆分变体归一）；跨模块尖括号 → 平引号
- 链接：**设备** `OTHER_LDFLAGS[sdk=iphoneos*]` 定向 `-force_load`（分类方法必需，全局 -ObjC 被 AMapSDKs 2727 重复符号禁绝）；**sim 无 force_load 且 `BaiduMapSDK.start()` no-op**

**八坑实录**（排障顺序）：① ar 不吃 fat → 先 lipo -thin；② `ar rcs` 归档格式 xcframework 拒收 → libtool 直并 .o；③ library 型 modulemap 跨包撞车；④ framework 型静态包被 SPM 当动态嵌入 → sim 装不上；⑤ framework 模块要 `framework module` + 裸名伞头；⑥ 尖括号引用无 -I 解析；⑦ sim 缺 zstd → 并 XCF thirdlibs；⑧ sim DUI(_baidu_framework)/bx 符号无实现（XCF 包官方也如此，惰性加载掩盖）→ sim 引擎 no-op 根断。

**遗留警示**：sim 切片含 WalkNavi bitcode 编译成员但**永远别在 sim 引用**（缺 DUI/bx 依赖链）；设备 force_load 全档后 app 二进制涨幅见下次 Release 归档实测。

---

## 转制 v2 终局（2026-11-26，CocoaPods 源 + 全局 -ObjC）

**设备片换源**：CDN zip 缺引擎核，设备片改由 CocoaPods **BaiduWalkNaviKit 6.5.8** 重建
（pod Base/Map/WalkNavi + thirdlibs/libzstd.a + pod OpenCV opencv2.framework + pod Masonry
预构建对象 10 个 + CDN zip 的 TTS 组件——Pod 不含 TTS）。全量原成员 4301 个 .o，
**无去重无 pb.o 合并**（合并破坏跨成员交叉引用，实测回退）。

**链接定案**：全局 `-ObjC`（Baidu podspec 强制；targeted force_load 会让 96 个纯 C 的
nanopb pb.o 成员全量装载、nanopb 样板符号互相重复）。`-ObjC` 只强载含 ObjC 的成员，
nanopb pb.o 惰性解析不重复——但会连带强载 AMapSDKs.a 的 MAMapKit×NaviKit 2727 重复
（NaviKit 静态内嵌整套 Map SDK，惰性拉取时代 MAMapKit 成员从不被装载）→ 已从 AMapSDKs.a
两切片删除 MAMapKit 成员（**AMapKit/SDK-BINARIES.md 2026-11-26 追记**，nm 超集核对过）。

**补缺终态（GapStubsGen.mm，433 行）**：256 函数桩 + 176 nanopb _fields 数据桩
（`extern "C" unsigned long xxx_fields[32] = {0}`）+ CDuiString 族 + ne10 FFT 桩 +
`_Z8CharNextPKc` 桩。补桩原则：只补链接缺口，**不给库内已有真实实现的符号补桩**
（撞真实实现=重复符号；用 nm 对照去重）。

**新机器还原**：
1. `pod 'BaiduWalkNaviKit'`（6.5.8）+ `pod 'OpenCV'` + `pod 'Masonry'` 拉源
   （probe 工程 Podfile 记于 .superpowers 台账）；CDN zip 两包按上文 SHA256 另下；
2. `Scripts/repack.sh`（v2，源指向 Downloads/pod-unpack/）产出 BaiduSDKs.xcframework；
3. **AMapKit 侧**：按 AMapKit/SDK-BINARIES.md 2026-11-26 追记删 MAMapKit 成员；
4. project.yml 全局 `-ObjC` 已随仓库，无需额外操作。

**BaiduSDKs.a 两切片（315M/405M）超 GitHub 100MB 硬限**：git 已剥离（还原走上述
pod 流程；本机保留原路径，构建不受影响）。

---

## 转制 v3 终局（2026-11-26 夜，评审后换源 8.0.0 完整包）

**评审（4 HIGH）推翻 v2**：6.5.8 pod 的 步骑行 变体是坏源——
1. pb 字段描述符本地化（tools 成员引外部、定义成员 local `s`）→ 175 个 _fields 桩遮蔽
   归档内真实定义，步行算路解码绑全零 schema（反汇编实证）；
2. `.cc.obj` 后缀成员与 9 组同名成员被 `*.o` glob/ar -x **静默丢弃**（houyi 引擎定义
   在 houyi_score.cc.obj，v2 归档根本没有）；
3. 44 个 libc++ RTTI 桩遮蔽系统 libc++ 导出（typed catch 走空 vtable 即崩，殃及既有
   AMap 导航）；
4. -ObjC 强载 BMKCrash 成员 +load，启动即注册崩溃上传（bundleId/UDID，早于隐私同意）。

**v3 定案**：
- 设备片源 = **CocoaPods BaiduWalkNaviKit 8.0.0**（walkmap zip：Base/Map/WalkNavi/
  Utils/Search/Bus + tts/libBNOpenTTSComponent.a(houyi 全)+ thirdlibs/libzstd.a）；
- expand 换 **Scripts/arsplit.py**（python 归档分割器，保同名副本 + `#1/<len>` 长名）+
  全成员口径（`*.o`/`*.cc.obj`/裸 4243 bitstream 全编回/全并入）；
- BMKCrash 四成员两切片剔除（+load 隐私）；BARVFURLSession swizzle 因 AR 网络依赖保留、
  条款披露；
- 基础地图包 utils.o 补丁并入设备片（DUI CDuiString/CharNext 65 符号——8.0.0 步骑行
  Map 只引用不定义）；
- **零桩链绿**（终态）：v3d 全成员找回后设备构建零 undefined——houyi/SimpleTimer/
  bx/bimg/ae/g_allocator 全部真实定义（此前 v3c 报的 47 缺口正是成员丢失的伪缺口）；
  BARVibrateMgrStub.m 一并删除（8.0.0 有真实现）。GapStubsGen.mm 仅存 6 行注释壳，
  若未来升级报 undefined 按「桩不撞真实实现」原则追加；
- sim 片 = XCF 借 Base/Map + Utils + zstd（无 WalkNavi，同 v2），BMKCrash 同口径剔除。
