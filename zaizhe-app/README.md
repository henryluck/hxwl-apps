# 在这儿吗（zaizhe-app）

家庭守护 iOS App：父母/子女两种身份；父母端上报位置、SOS 长按求助；子女端看父母位置、今日动态、发问候/报平安。

## 工程形态

- xcodegen 工程：`scripts/gen.sh` 生成 `Zaizhe.xcodeproj`（生成物不提交；所有工程配置只写 `project.yml`）。
- 本机限制：`xcrun simctl`、`xcodebuild -runFirstLaunch`、`-downloadPlatform` 会无限挂起（CoreSimulator 版本不匹配），一律禁止；需要 simctl 用 `scripts/simctl.sh`。

## 目录

```
project.yml Products.storekit README.md my-rules.md
scripts/     gen.sh build.sh build-tests.sh test-core.sh test-ui.sh check-sim.sh simctl.sh timeout.sh fetch-vendor.sh release-check.sh check-spec.sh sim-push.sh e2e.sh
Sources/     壳层：@main、AppContainer、RootView、AppSpec（后续任务填充）
Resources/   spec.json（占位值）+ Assets.xcassets + Motion/（V4.11 动效视频）+ Legal/ + PrivacyInfo.xcprivacy
Packages/
  GuardianCore/  纯逻辑与网络层（swift test 的家）；MotionAssets 动效清单
  CoreKit/       Log / KeychainStore / PhotoSaver / Color(hex:)
  Capabilities/  能力协议层 + 天枢客户端 + StoreKit 2
  GuardianKit/   业务页面、状态、主题令牌（骨架）；Media/MotionBackdrop 静音背景视频组件
  AMapKit/       高德静态库封装与资源包（复制）
  AMapUI/        高德地图视图与地图能力（骨架）
  Integrations/  AdsGDT / AdsJuliang / RiskShumeng
Tests/ UITests/  宿主单测与 UI 测试（[sim]）
docs/            SDK-BINARIES.md launch-checklist.md device-verification.md simulator-retest.md
```

## 常用命令

| 命令 | 作用 |
|---|---|
| `scripts/build.sh` | xcodegen + 模拟器 SDK 构建（必须 `** BUILD SUCCEEDED **`） |
| `scripts/build-tests.sh` | xcodegen + 编译验证测试靶（App + Tests/ + UITests/，必须 `** TEST BUILD SUCCEEDED **`；模拟器不可用时宿主测试代码的编译检查，运行仍走 test-ui.sh） |
| `scripts/test-core.sh` | GuardianCore `swift test`（无需模拟器） |
| `scripts/check-sim.sh` | 输出 `SIM_READY=1/0`（stdout 仅一行） |
| `scripts/test-ui.sh` | [sim] 宿主单测 + UI 测试；`SIM_READY=0` 直接 SKIPPED(sim)。UI 靶 27 条 = 16 条功能用例 + 11 条截图导览 skipped（导览只经 `scripts/snap-screens.sh` 跑）。可用 `ZAIZHE_TEST_UDID=<UDID>` 指定模拟器（缺省 iPhone 18 Pro） |
| `scripts/snap-screens.sh <输出目录> [UDID]` | [sim] 关键页面截图导览（独立测试计划 `ZaizheScreens`，只跑 ScreenshotTourUITests）；PNG 与原型清单 `../docs/superpowers/notes/visual-review-2026-12-21/prototype-reference/manifest.json` 同名配对 |
| `scripts/simctl.sh list devices available` | 安全 simctl（默认 30 秒超时） |
| `scripts/timeout.sh 30 <命令>` | 超时保护包装（perl alarm） |
| `scripts/release-check.sh` | Release 配置构建 + du.framework 存根壳复验（ASC dSYM 雷；必须 `OK:` 收尾） |
| `scripts/check-spec.sh` | spec 占位值残留检查（深合并后凡包含 `TODO_`/`TODO-` 子串的值〔含被 URL / 邮箱包裹的占位〕与必填键空串〔至少 `integrations.amap.key`〕→ 列出并以退出码 1 失败；CI / 发版前必跑。用法 `check-spec.sh [base] [local]`：单参数 = 只查该文件〔如产物包内 spec.json〕，不深合并） |

## 凭据与配置

- `Resources/spec.json` 只放占位值；真实值写 `Resources/spec.local.json`（git 已忽略）。该文件在 `project.yml` 里是**可选资源**：存在时随构建进包，启动时由 `AppSpec` 深合并覆盖 `spec.json`；不存在时只用 `spec.json`。发版前 `scripts/check-spec.sh`（缺省 = 两个文件深合并）须输出 `OK`。
- 测试专用 AES 值 `0123456789abcdef` / `abcdef0123456789` 与服务端测试夹具一致，可用于联调前验证。
- 版本号真相源：`project.yml` 的 `MARKETING_VERSION`/`CURRENT_PROJECT_VERSION` 与 `spec.json` 的 `identity.version`/`identity.build`，改版本两处同步。

## 联调步骤（模拟器双端）

1. 起服务端：`cd ../ios-server && cp .env.example .env`（按注释填测试值；`ENCRYPT_RESPONSES=true`、`TIANXU_ENV=test`）→ `.venv/bin/uvicorn app.main:app --host 127.0.0.1 --port 8000`。
2. 模拟器无 Apple ID：用服务端开发旁路（`scripts/dev_apple_auth.py serve` + `mint sim-parent|sim-child`，见服务端 README「模拟器联调登录」），App 用 Debug 构建以启动参数 `--dev-login <token>` 登录（`--ui-test` 下同样放行）。
3. `Resources/spec.local.json` 深合并覆盖 `spec.json`：本地联调把 `integrations.zhongtai.baseURL` 指到 `http://127.0.0.1:8000`（Debug 默认即是，占位值见 spec.json）。
4. 双模拟器：`scripts/simctl.sh` 拿设备 UDID → 各装一个 Debug 包，一个父母身份（GPX/自定义位置模拟上报），一个子女身份观看；推送用 `scripts/sim-push.sh`（Task 42 交付）。
5. 端到端脚本：`scripts/e2e.sh`（Task 42 交付；`[sim]`，SIM_READY=0 时 SKIPPED）。多台模拟器并存时用 `ZAIZHE_PARENT_UDID` / `ZAIZHE_CHILD_UDID` 指定父母机/子女机（未设保持「排序取前两台」的旧行为）。启动后**首次安装停在启动页，点「开始」才进引导**（引导完成的回访启动自动进入）。
6. 演示家庭（审核/单机走查）：服务端 `.env` 设 `DEMO_FAMILY_CODE=<6 位数字>` 启动即建——客户端无需配置，只需知道加入该码即可看到示例父母与动态。

## 上线前读我

- `docs/launch-checklist.md`：上线配置清单（spec §9 展开成可勾选项）。
- `docs/device-verification.md`：真机验证清单（后台定位 / 真实 APNs / 沙盒订阅 / Sign in with Apple / ATT）。
- `docs/simulator-retest.md`：模拟器可用后的补测清单（此前 SKIPPED(sim) 的全部项目）。
- 版本三处同步：`project.yml`（MARKETING_VERSION / CURRENT_PROJECT_VERSION）+ `spec.json` identity；ASC「必须高于已批准版本」。

## 文档

- `docs/SDK-BINARIES.md`：二进制台账（哪些不进 git、怎么恢复）
- 架构契约：`../docs/superpowers/notes/2026-12-19-ios-architecture-contract.md`
- 设计规格：`../docs/superpowers/specs/2026-12-18-zaizhe-app-design.md`
- 服务端：`../ios-server/`（README 含接口契约与联调方法）
