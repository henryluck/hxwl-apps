# 上线配置清单（收尾 Task 44；spec §9 展开——逐项勾选，缺一项不提审）

## A. 天枢（yingzhongshare）

- [ ] 测试环境 prdId（现占位 `TODO_PRD_ID`）
- [ ] 正式环境 prdId
- [ ] AppKey / AppSecret → 服务端 `.env`（`TIANXU_APP_KEY` / `TIANXU_APP_SECRET`），客户端不持有
- [ ] 天枢侧接口授权（session/start、device/union、action/report、install/attribute、store/*、telemetry/*、support/feedback）
- [ ] 北极星内购基础配置（商品与 prdId 绑定）
- [ ] 从苹果同步商品（自动续期两组 SKU 同步成功）
- [ ] 服务端 `.env`：`TIANXU_ENV=prod`、`TIANXU_BASE_URL_PROD`、`SESSION_SECRET`、`ENCRYPT_RESPONSES=true`

### A2. 天枢接入要求逐条对照（执行前扫描 (x)；以接入文档「iOS-基础服务对接中台服务Api（新版）」617 及其引用篇为准；落点为 `911cfc8` 现状）

- [x] SDK 初始化 / 数盟 / ATT：`AppContainer` 装配（`ZhongtaiRuntime` init + `ShumengService` setup/retry + 2s 数盟等待定时器 `ZhongtaiRuntime.swift:104/:212`；ATT 经 `PermissionSequencer` 唯一请求口）——文档 8.1/8.3
- [x] 登录：`session/start`（`ZhongtaiService.login`，adhead userId 回写）——文档 8.2
- [ ] **与中台确认数盟「风控子模块」不上线**（R-wrap-8）：文档 8.2 的 `tongdunTimeout` 定时器更新属数盟风控子模块（天枢文档 361-617 §8.1–8.2 标注「风控」；§3 备注允许不接风控时去除该段；参考工程与官方 Demo 同样屏蔽）——底座阶段按 spec §5.2「复制并裁剪」未接（`RiskShumeng/Package.swift` 头注释有记载），现实现解码 `tongdunTimeout` 并打日志但不驱动 2s 定时器（固定 2s 兜底）。**不是接入缺口**；与中台确认后勾选关闭
- [x] 归因 + 风控 extras：`install/attribute`（`idfv/isVpn/isSimCardReady/riskExtras/adsToken/caid`，`ZhongtaiService.reportAttribution`；`RiskExtras` 是文档 8.4.1 的 Swift 移植）——文档 8.4.1
- [x] 第三方归因 SDK 与 deeplink 转发：巨量 clickid 采集 + 广点通 START_APP 上报在 `.onOpenURL` 最前（Task 42 收口，天枢文档 2.6 口径；两道邀请 guard 在其后）——文档 8.4.2
- [x] 锚点：心跳 10030（`AnchorReporter.noteHeartbeat`）+ 收入 10029/首日 10（Task 44 Step 1c 补接线，仅购买路径 R-wrap-12）——文档 8.4.3
- [x] Apple 支付全链路：商品/下单/购买状态/验单/补单/恢复（`ZhongtaiService` store/* 五端点 + `StoreKitPayService`）——文档 8.5.1–8.5.6
- [x] 埋点：`$AppStart`、`sdk_heartbeat`、`app_purchase` 7 态、批量上报、失败入队（`ZhongtaiRuntime`/`EventBatchQueue`）——文档 8.6 与神策篇；神策 SDK 不客户端集成（S2S，identify 由服务端口径承担）
- [x] 设备注册（推送）：`device/register`（Task 42 两条注册路径 + 会话建立时机补报）

## B. Apple / ASC

- [ ] Bundle ID `com.hxwl.zaizem` 注册，开启能力：Sign in with Apple、Push Notifications、Time Sensitive Notifications
- [ ] Team ID → App 签名（project.yml `DEVELOPMENT_TEAM`，现为占位）
- [ ] APNs Auth Key（.p8 + Key ID + Team ID）→ 服务端 `keys/`（不进仓库）+ `.env` 四项 `APNS_KEY_ID`/`APNS_TEAM_ID`/`APNS_PRIVATE_KEY_PATH`/`APNS_TOPIC`（topic = Bundle ID）
- [ ] **`aps-environment` 生产态核对**（执行前扫描 (w)）：工程是单一 entitlements 文件（`project.yml` `entitlements.properties` 内联，`aps-environment: development`，Debug/Release 共用）。Release / Archive 签名时 `aps-environment` 必须是 `production`——自动签名（CODE_SIGN_STYLE=Automatic + 分发描述文件）下 Xcode 按描述文件覆盖该键，本机无法验证；**归档后用 `codesign -d --entitlements :- build/产物.app` 核对 embedded entitlements 为 `production`**；若走手动签名/按配置区分，需要为 Release 配独立 entitlements 文件。列为真机 / ASC 核对项
- [ ] **描述文件能力开通核对**（本机无法验证，开发者后台 / ASC 核对）：`UIBackgroundModes: [location, remote-notification]`（`project.yml` info.properties 已配）与 `com.apple.developer.usernotifications.time-sensitive`（entitlements 已写 true）在签名描述文件里均已开通——任一缺失则后台定位上报与时间敏感横幅失效
- [ ] `LSApplicationQueriesSchemes` 保持 `[weixin]`（执行前扫描 (t) 结论：全仓 `canOpenURL` 仅 `RiskExtras.isInstalledWeChat()` 查 `weixin://`，已在白名单；拨号经 R-rt-17 用 `open` 完成回调判失败，**不需要也不得加 `tel`**——加了反而向审核暴露未使用的查询声明）
- [ ] ASC 两个商品（与 2026-12-22 ASC 后台配置一致）：
  - 周会员（自动续期订阅）`com.hxwl.zaizem.weekly`：首周 ¥8（推介优惠）/ 续费 ¥48/周，订阅组「在这儿吗守护会员」
  - 终身会员（非消耗型）`com.hxwl.zaizem.unlimited`：¥198 一次买断
- [ ] 周卡首周推介优惠（introductory offer ¥8，1 周）配置并审核通过
- [ ] **天枢商品目录同步配置**：`store/catalog` 按 `TYPE_AUTO_RENEWAL`（周会员）与 `TYPE_COMSUMABLE`（终身会员）分别返回并绑定 `commodityId`（`iosProductId` 与上列一致）；未配置时客户端下单跳过（fail-open），但无服务端订单与收入锚点
- [ ] **服务端权益记录支持终身会员**：`ios-server/app/family/entitlement.py` 的 `LIFETIME_PRODUCT_IDS` 含 `com.hxwl.zaizem.unlimited`，验单/恢复无 `expiresAtMs` 时记为永久有效（`LIFETIME_EXPIRES_AT_MS`）；部署后需与客户端同版上线，否则终身会员家庭业务会被 9020 拦截
- [ ] 沙盒测试账号 ≥2（父母/子女各一，`docs/device-verification.md` 用）
- [ ] 协议/税务/银行信息（付费 App 必填）
- [ ] 隐私政策 URL（正式域名，填 ASC「App 隐私」与 spec.json `compliance.privacy_url`）
- [ ] App 隐私问卷（与 `Resources/PrivacyInfo.xcprivacy` 审计结论一致：精确位置/姓名/其他用户内容 linked=功能用途；设备 ID tracking=分析+广告；产品交互=分析）
- [ ] 首图/截图/关键词/描述（四层差异化自查，App工厂 §二）；商店副标题/关键词/描述见 F 节（工厂 V4.11 文案）

## C. 归因

- [ ] 广点通 actionSetId / secretKey → spec.local.json `ads.gdt`（现占位 `TODO_GDT_ACTION_SET_ID` / `TODO_GDT_SECRET_KEY`）
- [ ] **广点通 SDK 隐私清单**（R-wrap-3，上线前行动项）：GDTAction.xcframework 现版本不带任何隐私清单（GDT 属 Apple「常用 SDK」名单，硬要求）——向厂商索取带清单与签名的 SDK 版本并替换，或取得书面口径；SPM `.copy` 落嵌套 bundle 的清单聚合器可能不读，以 ASC 上传反馈（ITMS 邮件）为准
- [ ] **AMapKit 静态库申报口径**：静态库并入 App 主体申报（无自带清单）——若 ASC 上传反馈要求补 Required Reason API 类别，按 ITMS 邮件补 `Resources/PrivacyInfo.xcprivacy` 后重传（SDK-BINARIES.md 审计补记同源）
- [ ] 巨量：无凭据（SDK 自采集）；确认 deeplink scheme（包名 scheme）与 `LSApplicationQueriesSchemes: weixin` 保持
- [ ] 数盟：固定 CustomerId 在 SDK 内（参考工程口径）；ATS 放开口径保持

## D. 地图

- [x] 高德 iOS Key → 已写入本机 `Resources/spec.local.json` 的 `integrations.amap.key`（2026-12-21，不入库；`scripts/check-spec.sh` 缺省即深合并该文件、不再报该键为空）。高德 Key 与 Bundle ID 绑定——本工程现为 `com.hxwl.zaizem`，换包名后必须在高德控制台复核下一项
- [ ] 高德控制台域名/包名备案与 Key 类型（iOS）核对

## E. 服务端

- [ ] 域名 + 服务器 + TLS 证书（`scripts/deploy_prod.sh` 的 `DEPLOY_HOST`/`DEPLOY_DOMAIN`；域名 A 记录先指服务器）
- [ ] `.env` 生产全套（见 README 配置表；`AES_KEY`/`AES_IV` 为本产品独立新钥，不复用其他产品）
- [ ] `APPLE_BUNDLE_ID=com.hxwl.zaizem`（identityToken aud 校验）
- [ ] 演示家庭（可选，A11）：`DEMO_FAMILY_CODE` 设 6 位数字；不设则功能关闭
- [ ] 部署后健康检查：`/docs` 关闭（`DOCS_ENABLED=false`）、限流与租约任务日志正常
- [ ] **App 备案（工信部）与服务器域名备案核对**（补充：Task 44 修复轮控制方补充；国内上架要求，按 App工厂 流程）

## F. 内容与物料

- [ ] 正式《隐私政策》《用户协议》全文已上线（2026-12-26）：正文以 server 在线 HTML 为唯一事实源 `ios-server/app/static/zaizhe/{privacy,terms}.html`（线上 https://znwxdh.gzhuanxiwl.com/zaizhe/privacy.html / terms.html）。App 内协议页在线优先 + 磁盘缓存；`Resources/Legal/{privacy,terms}.html` 是随包离线兜底副本——**改法条时两处同步更新**（服务端部署 + App 包内副本随下个版本）
- [ ] ASC「App 隐私」里的隐私政策 URL 与 App 内页文本一致
- [ ] 工厂 V4.11 动效物料已接入：`Resources/Motion/` 5 段（splash / guide-01~03 / paywall，H.264 30fps 无音轨）；静图兜底 `SplashLoad`/`SplashStill`/`GuideFamily`/`GuideLocation`/`GuideCare`/`PaywallHeader`。工厂备选 `variants/guide-0x-intro.mp4`、`variants/paywall-clean.mp4`（无标签版）**未使用**——如需切换须同步替换并复测（订阅头图现用自带「已到家」「今日平安」标签与波纹的 `paywall.mp4`）
- [ ] App 图标：已替换为工厂 V4.11 候选图标（`在这儿吗-马甲工厂-V4.11/assets/icon.png`，1024×1024 RGB，紫底白盾+心形）→ `Resources/Assets.xcassets/AppIcon.appiconset/icon.png`；**工厂标注为候选、商用授权待核**，提审前确认权属
- [ ] spec.json `compliance.privacy_url` / `terms_url` 指向 `https://znwxdh.gzhuanxiwl.com/zaizhe/{privacy,terms}.html`（App 协议页在线源 + ASC 备案同一地址）；`compliance.legal.*.html` 保持空串（未消费）
- [ ] **关于我们入口关闭、客服邮箱留空**（工厂 V4.11）：客户端无「关于我们」入口（「我的」页仅保留客服反馈 / 版本信息），不展示客服邮箱；`spec.json compliance.support_email` 仅备案占位，客户端代码不读取
- [ ] **ASC 商店文案（工厂 V4.11，默认简体中文；描述为待核稿，上架前在末尾加入有效隐私政策及使用条款地址）**：
  - 副标题：`和父母报平安，看今天的出行与问候`
  - 关键词：`亲情关怀,位置共享,到家提醒,报平安,长辈出行,电子围栏,日常问候`
  - 商店描述：

    ```
    爸妈到家了吗？发句问候，等他们回声平安。
    经父母同意共享位置后，可以查看最近一次更新和当天的出行记录。
    守护服务按账号订阅，父母和子女需各自开通。

    【一起建立家庭】
    选择父母或子女身份，通过邀请码或二维码加入。每个家庭最多 6 人。创建者可维护家庭成员、常用地点和提醒。

    【看看今天的行程】
    查看父母共享的位置、更新时间和今日轨迹。轨迹每天零点清空。设置常用地点后，可留意到家、离开和久未记录到外出的提醒。

    【日常联系】
    父母可以报平安，子女可以发问候。在动态里按人查看近 7 天的报平安天数、外出记录天数和问候回复情况。

    【需要家人时】
    父母按住求助键 3 秒向家人发出联系请求，提前松开取消。收到请求的子女可查看当时成功上报的位置。发起与响应均需要本人已订阅。定位与消息可能受授权、网络和设备状态影响，无法保证送达或有人响应。本功能仅用于家庭联系，不能替代专业紧急救援。

    【订阅说明】
    守护会员按当前账号生效，家人各自订阅。创建家庭后分享邀请、使用邀请加入家庭和使用守护服务需要有效订阅。周会员自动续订，首周优惠资格与续费金额以购买确认页为准，可在 Apple 账户订阅设置中管理或取消；终身会员一次买断，无需续订。
    ```

## G. 客户端发布参数

- [ ] 版本三处同步：project.yml `MARKETING_VERSION`/`CURRENT_PROJECT_VERSION` + `spec.json` `identity.version`/`identity.build`（build 必须为 Int）
- [ ] spec 占位值清零：`scripts/check-spec.sh` 输出 `OK: spec 无 TODO 占位残留（必填键均已就位）`（凡包含 `TODO_` 或 `TODO-` **子串**的值都算残留——含被 URL / 邮箱包裹的占位，如 `https://TODO-PROD-HOST.example.com`；必填键空串〔至少 `integrations.amap.key`〕同样算；正式值写入 spec.local.json，勿入库）
- [ ] Release 构建验证：`scripts/release-check.sh` 输出 `OK:`（du 存根壳已拆）
- [ ] `xcodebuild archive`（Release + 真签名）→ 组织者校验无 dSYM 缺失警告 → ASC 上传无 ITMS 隐私清单警告（archive postAction 会自动拆归档内的 du.framework 存根；上传前若仍有存根先手动拆除）
- [ ] **首次真实归档后复核存根已拆**（显式勾选项，Task 44 修复轮）：归档完成后检查 `.xcarchive` 内 `Products/Applications/Zaizhe.app/Frameworks/` 无 `du.framework`。说明：archive postAction（拆存根）在归档签名**之后**执行——标准 `exportArchive` 导出会用分发证书重签，重签发生在拆除之后，流程成立；若改用其他方式重签或直接上传未导出的归档，需人工确认重签发生在存根拆除之后（重签不会重新生成存根，但顺序颠倒会让带存根的产物进入签名流程）
- [ ] **拆存根后的 Release 包真机能正常启动、数盟 CDID 仍可取**（Task 44 修复轮显式化；存根拆除对运行时零影响是参考工程盘点口径，本机无法实测，真机实证一次）；亦见 `docs/device-verification.md` 对应勾选项
- [x] **`Resources/spec.local.json` 不入库、但作为可选资源随构建进包**（2026-12-21 定）：`.gitignore` 忽略该文件；`project.yml` 把它列为 `optional: true` 的资源——文件存在时进包，`AppContainer` 启动时深合并覆盖 `spec.json`；不存在时只用 `spec.json`。**发版注入方式由此确定**：打包机上放好含全部正式值的 `spec.local.json`（prdId、生产 baseURL、广点通、合规链接、高德 Key）后直接归档，无需改 `spec.json`、不得把真实值提交进仓库。打出的包用两个文件一起复核：`scripts/check-spec.sh <产物>.app/spec.json <产物>.app/spec.local.json` 须输出 `OK`（只传 `spec.json` 会因占位值失败，那是预期的）

## H. 上线后观察项（收尾裁定记录与保留的差异）

- [ ] 验单失败退避：**暂不实现**（Task 28 修复轮复审裁定）——观察 event-7（app_purchase 验证失败）的 msg 分布；确认存在永久失败交易再加跨会话退避（UserDefaults 按 transactionId 记上次尝试时间）
- [ ] `setProfile` 支付用户属性：**不接线**（R-wrap-1）——spec §6 未列；如运营侧确认要 first_pay 漏斗再补（接点与收入锚点同处，购买路径验单成功后）
- [ ] 页面/点击事件：**不新增**（R-wrap-2）——spec 与 App工厂规范均未定义事件集；如天枢运营侧下发点码需求再补
- [ ] 高德 logo：spec 要求保留（R-iOS-16）；参考工程曾与高德协商隐藏——约束是否及于本产品需上线前确认（最终汇报疑点）
- [ ] 推送与加入差分的同内容双提示**不去重**（R-wrap-9）：双通道是有意冗余（推送可能不到，轮询差分兜底），重复只多显示一次、不丢信息；观感走查见 `docs/simulator-retest.md` B 节——是否去重留给产品决定

### 保留的差异（登记，不改码）

- `SubscriptionManageSheet` 以 `pay as? StoreKitPayService` 观察变更（Task 43 M-1，与 `UnjoinedFlowModel` 先例一致，生产唯一实现；日后引入第二个真实 `PayService` 需改泛型打开）
- `FeedbackSheet` 以 key `"content"` 决定多行（Task 43 M-3，spec 驱动表单里的一处硬编码，纯外观）
- RootView `.feedback` 分支每次 body 求值内联构造 `FeedbackModel`（`@StateObject` 只取首个实例，无谓分配）
- R-wrap-5：SOS 回弹登记（`sosAlertReturnPending`）与 lookup 标志（`lastSOSLookupStillPending`）维持单槽——两个窄窗口（并发 `sosCall`、`.call` 与 lookup 之间开关路由级 sheet）可达但无害；对 `.legal` 协议页同样适用（SOS / 订阅页到达时协议页先呈现一拍、后者延后不丢失）；走查见 `docs/simulator-retest.md`
- Task 41 审查 O4：警示层发起人行恒「{name} · 刚刚」——推送载荷与 `SOSItem` 都没有角色字段，角色无法在数据层区分；如产品要区分需服务端先在载荷加字段
- **(z) `reopenSOS` 落地写死 `incoming: false` 与回弹快照留档**（Task 41 修复轮登记，Task 44 修复轮补录）：经警示层进入的 SOS 详情走完 9020 订阅往返后，标题会从「收到 SOS 求助」变成列表式「{name}的 SOS 求助」（详情重新拉取，incoming 归位为非推送形态）；回弹用的 pending 判定是拨号前那次 `sos/get` 的快照（警示层本身无状态展示，点「去处理」后详情重新拉取，自愈）。SIM 走查对照见 `docs/simulator-retest.md`
- `testWrapupSheetsFromProfile` 关弹层后无中间等待（Task 43 M-B；`[sim]` 可运行后若 flaky 按计划注③加等待）

## 附录 A. 埋点核对表（Task 44 Step 1a；对照 App工厂规范与原型，真实行号为 HEAD `f98c68c` 基线现仓）

| # | 事件 / 通道 | 规格依据 | 代码落点（Task 44 核对） | 核对结论 |
|---|---|---|---|---|
| 1 | `$AppStart`（神策 reportEvent；首传 + 后台≥30s 回前台补传） | spec §6「必报」 | `ZhongtaiRuntime.swift:283`（reportEvent）、`:150-154`（AppStartPolicy.decide）、`:78-79`（firstAppStartUploaded） | 已接，带公共属性（makeCommonProps） |
| 2 | `sdk_heartbeat`（5min 首发 / 25min 后续；后台暂停、回前台补发） | spec §6「必报」 | `ZhongtaiRuntime.swift:317`（reportEvent）、`:74`（HeartbeatScheduler）、`:315`（`AnchorReporter.noteHeartbeat()`） | 已接；每次心跳记锚点 |
| 3 | `app_purchase` 7 态（state 1–7，带 orderId / transactionIdentifier / sandbox / msg） | spec §5.5 第 8 条 | `StoreKitPayService.swift` `purchaseEvent`（`:468` 定义）；调用点 `:203`（3 支付中）、`:211`（5 支付失败）、`:256`（4 支付成功）、`:311`（6 验证成功）、`:315`（7 验证失败）、`:424/:434`（2 下单失败）、`:431`（1 下单成功） | 7 态齐全 |
| 4 | 锚点 10030 心跳次数 | spec §6 锚点行 | `AnchorReporter.swift:20` `noteHeartbeat()`；调用点 `ZhongtaiRuntime.swift:315` | 已接 |
| 5 | 锚点 10029 24h 收入 / 锚点 10 首日收入 | spec §6 锚点行；`AnchorReporter.notePurchaseRevenue(cents:)` | **原本无调用点（缺）** → Task 44 Step 1c 补接线：`StoreKitPayService` 购买路径后台 Task 内 `verifyWithRetry` 成功后、`finish()` 前（R-wrap-12：仅购买路径，恢复购买与续费不重复计；价目取不到时 cents==0 跳过并打日志） | 已补 |
| 6 | 实时事件失败入队（20 条/15s/启动/回前台 flush；文件持久化） | spec §6 神策行 | `ZhongtaiService.swift:234`（catch → `eventQueue.enqueue`）、`GuardianCore/EventFileStore.swift` | 已接（Task 25 审查确认批量队列修复） |
| 7 | 支付用户属性 `setProfile`（first_pay_\* / last_pay_\* / pay_count / is_paid_user） | 参考工程行为（盘点 §6），spec §6 未列 | 协议已有（`ZhongtaiService.swift:53/:245`）、零调用点 | **不接线**（R-wrap-1：规格未要求；见 H 节疑点） |
| 8 | 页面 / 点击事件 | 原型为 Web 页面、无事件；spec 与 App工厂规范均未定义页面级事件集 | 全仓无 reportEvent 页面调用（除 1–3） | **不新增**（R-wrap-2：无规格依据；运营侧后续下发点码需求再补） |
| 9 | 设备登记 / 位置 / 家庭业务上报 | spec §4.5 接口表（非埋点通道） | `FamilyService.registerDevice`（`:292`）/ `LocationService` / `device/register` | 归类为业务接口（不在埋点范畴） |

两条「不实现/不新增」的理由（Step 1b）：见 H 节第 2、3 条与第 1 条退避裁定。
