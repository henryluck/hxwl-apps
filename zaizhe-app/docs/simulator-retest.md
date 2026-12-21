# 模拟器可用后的补测清单（收尾 Task 44；执行时先 `scripts/check-sim.sh`，SIM_READY=1 才开始）

> 此前各任务报告里所有 SKIPPED(sim) 项在此补跑；本清单是账本各任务遗留 `[sim]` 项的汇总，不替代 `scripts/test-ui.sh` 本身。

## A. 测试套件

- [ ] `scripts/test-ui.sh` 全量（Zaizhe.xctestplan：宿主单测 + UI 测试）通过
  - UI 靶用例数口径：**27 = 16 条功能用例 + 11 条截图导览 skipped**（导览类只经 `scripts/snap-screens.sh <输出目录> [UDID]` 跑——独立测试计划 `ZaizheScreens`，PNG 与原型清单同名配对；也可用 `ZAIZHE_TEST_UDID=<UDID>` 指定 `test-ui.sh` 的模拟器，缺省 iPhone 18 Pro）
  - 重点回归（账本挂起项）：EventBatchQueue 失败退回/成功解锁 flushing；BootRestoreHostTests（老用户直达 main）；EntitlementStoreHostTests（新用户迟到就绪 → 引导后弹订阅页手测）；SessionStore/PermissionSequencer/ZhongtaiRuntime 三套宿主测试
  - 实时业务（Task 42 `RealtimeUITests`）与 `scripts/e2e.sh` 双模拟器端到端
  - 启动口径（R-48-1 修订）：**首次启动停在启动页等点击「开始」才进引导**；引导完成的回访启动权益就绪或 1.5 秒超时后自动进入——所有需要走引导的人工步骤先点「开始」
- [ ] 手测 9 项（Task 28 遗留，含 `_failTransactionsEnabled` 复测）
- [ ] 收尾 Task 43 的 `testWrapupSheetsFromProfile`（协议页/四弹层走查；Task 43 修复轮落盘）与断言更新后的 `testProfileVipCardSubscribedState` 实跑（Task 43 小修提交 `dfe42a5`）

## B. 推送与联调

- [ ] `scripts/sim-push.sh`（Task 42）：模拟 SOS / 动态 / 问候三类推送 → 前台横幅/警示层、后台点击跳转
  - **前置（R-47-7）**：目标模拟器上的 App 需已获**通知授权**（App 首次启动走完权限序列时点「允许」；未授权时报 `UNErrorDomain 2003 Source is not authorized`、退出码 211——脚本会提示此前置）。未授权的影响范围：**系统通知收不到**（横幅 / 锁屏 / 后台点击跳转）；前台运行的 App 仍经 willPresent 收到载荷并自绘警示层，应用内 SOS 警示不受影响
- [ ] 双模拟器端到端：父母（GPX 定位移动）→ 子女端地图/动态/统计更新；围栏进出动态与推送
  - **角色机选择（Task 48 收尾）**：`scripts/e2e.sh` 可用 `ZAIZHE_PARENT_UDID` / `ZAIZHE_CHILD_UDID` 指定父母机/子女机（未设保持「排序取前两台」旧行为——多台模拟器并存时角色会随 UDID 漂移）
  - **人工走查含启动页**（R-48-1 修订）：脚本装机启动后首次安装停在启动页，**先点「开始」**进引导再做后续走查
  - **令牌与断言（R-47-6）**：`scripts/e2e.sh` 未提供 `ZAIZHE_DEV_TOKEN_PARENT/CHILD` 时自动在服务端仓库（`ZAIZHE_SERVER_ROOT`，缺省兄弟目录 `../ios-server`）现场签发开发令牌（`dev_apple_auth.py mint`，默认有效期 **3600 秒**，跨小时复跑请重新签发或让脚本现签）；提供了则先校验 `exp`（过期 → 退出码 6）。启动后脚本读取两台机的 App 日志，必须看到「[Account] 开发登录成功」才通过（失败或超时 → 退出码 7）——开发登录失败不再静默空心绿
- [ ] `--dev-login` 与 `--ui-test --reset-state` 四种启动组合行为矩阵（Task 26 复审口径）
- [ ] **双提示观感确认**（R-wrap-9）：推送正常时创建者先后收到推送横幅与加入差分两条同内容提示（约 4.3 秒间隔）——确认观感可接受（有意冗余：推送可能不到，轮询差分兜底；是否去重留给产品决定，见 launch-checklist H 节）
- [ ] **9020 自愈·未登录先购买**（Task 46c，R-46-1；`Products.storekit` 沙盒配置）：未登录在引导后订阅页购买 → 完成支付与 `finish()` → 登录 → 建家**不弹订阅页**（家庭业务 9020 → 静默补报权益 → 重试成功；全程无 `AppStore.sync()` 系统框）；对照：未购买账号同流程正常弹订阅页。宿主单测已覆盖判定与重试路径（`AccountFamilyServiceTests` 9020 自愈 4 条），此处补端到端走查

## C. 收尾弹层与表单走查（Task 43 登记项并入）

- [ ] **协议页三处呈现**：登录弹层内嵌协议页（点《隐私政策》《用户协议》即在登录弹层上方打开）；订阅页内嵌协议页（购买成功 / 订阅页关闭时嵌套页连带消失的时序走查）；版本信息弹层协议行走「关闭后动作」（`.legal` 在版本信息弹层关闭后呈现，R-wrap-10 机制）
- [ ] **反馈表单三条**：不动问题类型只填内容 → 提交成功（默认选项经 `FeedbackForm.resolvedValue` 成为事实值）；内容留空提交 → 表单内提示（`feedback.error`）；断网提交 → 表单内「网络不给力，请稍后重试」或服务端 message、弹层不关、输入保留（Task 43 补修 `f98c68c`）
- [ ] **SOS 回弹登记单槽窄窗口走查**（R-wrap-5 登记）：并发 `sosCall`（只活最后一次）；`.call` 拨号弹层与 lookup 完成之间开关任意路由级 sheet（警示层提前回弹一拍）；对 `.legal` 协议页同样适用（SOS / 订阅页到达时协议页先呈现一拍、后者延后不丢失）——确认均可达但无害
- [ ] **(z) `reopenSOS` 标题形态与回弹快照对照**（Task 41 修复轮登记，Task 44 修复轮补录；保留的差异详见 launch-checklist H）：警示层进入的 SOS 详情走完 9020 订阅往返后，标题从「收到 SOS 求助」变为列表式「{name}的 SOS 求助」（详情重新拉取后 incoming 归位）；回弹用的 pending 判定是拨号前那次 `sos/get` 快照——点「去处理」后详情重新拉取自愈，确认警示层无残留旧状态

## D. 本机环境收尾

- [ ] `sudo xcodebuild -runFirstLaunch` 完成（CoreSimulator 1215.3+）后，`scripts/check-sim.sh` 输出 `SIM_READY=1`
- [ ] `xcrun simctl` 恢复可用后，本计划 Global Constraints 里「禁用 xcrun simctl」的临时口径解除（以 check-sim/simctl.sh 为准的历史脚本可保留不动）

## E. 账本各任务登记的 SIM 实测项汇总（执行前扫描 (p)；逐条来自 progress.md，只增不删——与 A/B/C 节重复的以 A/B/C 为准）

- [ ] **底座（Task 25–30）**：EventBatchQueue 失败退回/成功解锁 flushing（宿主）；`EntitlementStoreHostTests` 2 条 + 「新用户迟到就绪 → 引导后弹订阅页」手测；`BootstrapRetryHostTests` 3 条；Task 28 手测 9 项（含 `_failTransactionsEnabled` 复测）；地图必测 5 项——成员钉移动、围栏「圆动钉也动」、editable 翻转后可拖、延迟 `viewFor` 的 drop 动画、「回到最新位置」（Task 30 冒烟 2/3/6/7）；另点名 Task 30 冒烟第 3 项「拖动/缩放/蓝点授权联动」（对照修复轮 M2：蓝点双向开关）与第 4 项「POI 搜索两轮与强匹配置顶」（对照修复轮 M1 在途请求身份校验 / M7 跳过无 location 的 POI）——Task 45 对账时发现底座段漏点名，此处补齐
- [ ] **账号与家庭（Task 29 / 32 / 33）**：`testSubscriptionRequiredRethrowSeesRefreshedStatus` 等 F1/F2 三条运行时断言；呈现时序门走查——订阅成功自动弹邀请面板、在屏 sheet 上拉订阅页、toast 投射层位置、弹层开着订阅过期；分享二维码双 sheet 呈现顺序；JoinFlowUITests 全链路（输入码 → 查码 → 登录 → 订阅 → 选身份 → 欢迎加入）；扫码页（相机授权、拒绝态、识别帧率）；登录后自动续接扫码；深链三态（冷启动早期、归因链接不误截）
- [ ] **家庭流程（Task 34–36）**：SOS 长按单次手势只发一次；子女端下拉刷新；sibling 卡锁态文案「日常快捷联系 · 点击解锁」；`ParentFeedView` 只剩自绘返回的手感；清空电话、移出成员、注销后回未加入首页（`SettingsUITests` 2 条）；围栏/久未出门/家庭消息四页与围栏总览图（多钉取景、点选、气泡）+ `FamilyPagesUITests` 4 条（含 50 条列表「加载更早」可达性）；R-fam-20 等待页 → 设置/我的往返；R-fam-23 各 Tab 滚到底最后一行完整、过期态续费入口可点、推入/返回时底栏行为
- [ ] **实时业务（Task 37–42）**：`LocationServiceHostTests` 4 条（Task 37 起挂起）；授权两步全流程（首次授权/拒绝、第二步「始终」升级、升级框选「保持仅使用期间」后**冷启动不重弹**、拒绝后在系统设置开启）；首页 15 秒轮询与退后台门控（sceneActive 生效——Task 44 6g-3 修复后须实测）；轨迹页双返回隐藏与鲜度老化节奏；动态页切换连点 / reset 窗口滚动 / 解锁回填时机 / 恢复购买与过期续费路径 / 行动距；拨号全链路（真机出系统拨号确认、模拟器出失败 toast）、选中子女成员时首页只剩兄弟姐妹卡、设置页样式号码前缀；SOS 详情与警示层（邀请面板内开二维码/分享弹层不被连带关掉、警示层拨号往返窗口、首页多条待响应逐行卡、兜底路径「暂无法获取发起人电话」、下滑关闭放行时序）；`RealtimeUITests`；`scripts/sim-push.sh` 三类推送；`scripts/e2e.sh` 双模拟器端到端
