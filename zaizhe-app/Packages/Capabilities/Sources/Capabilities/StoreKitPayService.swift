import CoreKit
import Foundation
import GuardianCore
import StoreKit
import UIKit

// MARK: - StoreKit 2 订阅全链路（spec §5.5 八条；store 五接口经 ZhongtaiService 协议——
// Task 25 已定义 storeCatalog/storeOrder/storeVerify/storeRestore/storeState（-c3.md Step 7），
// 本类不直连 EncryptedAPIClient，也不自己拼天枢载荷）
//
// 商品：周会员 + 年会员（均为自动续期订阅，同一订阅组；2026-12-28 终身买断下架）；
// 历史终身买断（非消耗型）用户的权益仍识别为永久有效，不下架权益。
//
// 流程对照（spec §5.5）：
//  1. zhongtai.storeCatalog（自动续期 + 一次性买断）→ iosProductId → Product.products(for:)
//  2. 购买 = zhongtai.storeOrder(type:3, commodityId, commoditNum:"1", identifier: zhongtai.userId)
//     与 product.purchase() 并行有界（≤3s，参考工程 1010 口径）
//  3. 成功 → zhongtai.storeState（PAY_SUCCESS、orderId、tranId、oriTranId、uuidString）
//     → zhongtai.storeVerify（transactionId、simulatesAskToBuyInSandbox、identifier、uuidString、
//     orderId、expiresAtMs）失败重试 3 次 → finish()
//  4. 失败 → zhongtai.storeState（PAY_FAILURE）+ app_purchase 埋点 5
//  5. Transaction.updates 常驻监听：续费/退款/降级 → 再验单 → 更新权益
//  6. 恢复购买：AppStore.sync() → zhongtai.storeRestore(orderInfoList) → 验单；启动不自动恢复
//  7. 补单：Transaction.unfinished（启动与进入订阅页时）
//  8. 埋点 app_purchase 7 个状态（经 ZhongtaiService.reportEvent）

@MainActor
public final class StoreKitPayService: NSObject, ObservableObject, PayService {
    // MARK: 可观察状态

    @Published public private(set) var isSubscribed = false
    @Published public private(set) var hasSubscriptionHistory = false
    @Published public private(set) var isEntitlementReady = false
    @Published public private(set) var productsLoading = false
    @Published public private(set) var productsLoadFailed = false
    @Published public private(set) var purchaseInProgress = false
    @Published public private(set) var loadedProducts: [PaywallProductInfo] = []
    @Published public private(set) var isEligibleForIntroOffer = true
    @Published public private(set) var currentProductID: String?

    // MARK: 依赖

    /// 天枢客户端（store 五接口与埋点；identifier 取 zhongtai.userId）
    private let zhongtai: any ZhongtaiService
    private let weeklyProductID: String
    /// 年会员（自动续期订阅）ASC 商品 id
    private let yearlyProductID: String
    /// 历史终身买断（非消耗型，已下架）ASC 商品 id；空串 = 不识别
    private let legacyLifetimeProductID: String

    // MARK: 内部状态

    /// iosProductId → Product（经 StoreKit 校验过的可购商品）
    private var storeProducts: [String: Product] = [:]
    /// iosProductId → 天枢 commodityId（zhongtai.storeCatalog 拉取；空=未配置则跳过下单，fail-open）
    private var commodityMap: [String: String] = [:]
    /// 店面区域码（loadProducts 拉取缓存；非 "CHN" 时 displayPrice 视为 nil——外币价回退配置价）
    private var storefrontCountryCode: String?
    /// Transaction.updates 常驻监听任务
    private var updatesTask: Task<Void, Never>?

    /// 本产品权益商品全集：周会员 + 年会员（在售）+ 历史终身买断（已下架，仅识别）
    /// （放权/验单/恢复/补单的过滤集合）
    private var ownedProductIDs: Set<String> {
        Set([weeklyProductID, yearlyProductID, legacyLifetimeProductID].filter { !$0.isEmpty })
    }
    /// 在售商品（loadProducts 拉取集合）
    private var purchasableProductIDs: [String] { [weeklyProductID, yearlyProductID] }

    public init(zhongtai: any ZhongtaiService,
                weeklyProductID: String,
                yearlyProductID: String,
                legacyLifetimeProductID: String = "") {
        self.zhongtai = zhongtai
        self.weeklyProductID = weeklyProductID
        self.yearlyProductID = yearlyProductID
        self.legacyLifetimeProductID = legacyLifetimeProductID
        super.init()
        // spec §5.5 第 5 条：updates 常驻监听（续费/退款/降级 → 再验单 → 更新权益）
        updatesTask = Task { [weak self] in
            for await result in Transaction.updates {
                guard let self else { continue }
                await self.handleTransactionUpdate(result)
            }
        }
        // 启动：权益复核 → 商品加载（两次防抖）→ 补单（spec §5.5 第 7 条「启动时补单」）。
        // R-iOS-35：权益复核不依赖商品，必须先于 loadProducts()——商品加载含
        // Product.products + 天枢 catalog 两次网络，压后会让 Splash 的 1.5 秒窗口
        // 错过权益就绪。冷启动 StoreKit 偶发空结果（真机实测），2 秒后补查一次商品；
        // 首查未订阅时本地交易库回填有延迟，3 秒后补刷一次权益（参考工程同口径）。
        Task { [weak self] in
            await self?.refreshEntitlement()
            await self?.loadProducts()
            if self?.storeProducts.isEmpty == true {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                await self?.loadProducts()
            }
            if self?.isSubscribed != true {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                await self?.refreshEntitlement()
            }
            await self?.handleUnfinishedTransactions()
        }
    }

    deinit { updatesTask?.cancel() }

    // MARK: PayService —— 商品

    public func product(id: String) -> PaywallProductInfo? {
        loadedProducts.first(where: { $0.id == id })
    }

    public func loadProducts() async {
        guard !productsLoading else { return }
        productsLoading = true
        defer { productsLoading = false }
        let ids = purchasableProductIDs
        var fetched: [Product] = []
        do {
            fetched = try await Product.products(for: ids)
        } catch {
            productsLoadFailed = storeProducts.isEmpty
            Log.error("[Pay] 商品加载失败: \(error)")
            return
        }
        for p in fetched {
            storeProducts[p.id] = p
        }
        // 店面区域：displayPrice 按店面格式化，非中国店面是外币 → 订阅页回退 spec 配置价（统一显示 ¥）
        storefrontCountryCode = await Storefront.current?.countryCode
        let chinaStorefront = storefrontCountryCode == "CHN"
        loadedProducts = ids.compactMap { pid in
            guard let p = storeProducts[pid] else { return nil }
            return PaywallProductInfo(
                id: p.id,
                displayName: p.displayName,
                displayPrice: chinaStorefront ? p.displayPrice : nil,
                introDisplayPrice: chinaStorefront ? p.subscription?.introductoryOffer?.displayPrice : nil)
        }
        productsLoadFailed = loadedProducts.isEmpty
        // 首购资格（订阅组级，Apple 判定；取不到保持 true=按有资格展示）
        if let subscription = storeProducts[weeklyProductID]?.subscription {
            // 本工具链下 isEligibleForIntroOffer 不抛不返错（收尾 Task 44：Release -O 曾提示
            // try 表达式内无 throwing 调用），直接 await；if let 已兜住商品缺失
            isEligibleForIntroOffer = await subscription.isEligibleForIntroOffer
        }
        // 商品到货后补拉一次天枢商品映射（失败不阻塞，下单时 ensureCommodityMap 再兜底）
        await ensureCommodityMap()
    }

    // MARK: PayService —— 权益（spec §5.4：宽限期/账单重试期算已订阅）

    public func refreshEntitlement() async {
        var hasValid = false
        var legacyLifetimeOwned = false
        var latestExpiry: Date?
        var latestProductID: String?
        // currentEntitlements 含有效自动续期订阅（subscribed/inGracePeriod/inBillingRetry）与
        // 非消耗型买断（历史终身会员，无 expirationDate）；不再对 expirationDate>now 过滤——
        // 账单重试期的交易到期时间可能已过但仍算已订阅（spec §5.4）
        for await result in Transaction.currentEntitlements {
            guard let t = try? Self.checkVerified(result) else { continue }
            guard t.revocationDate == nil, ownedProductIDs.contains(t.productID) else { continue }
            if !legacyLifetimeProductID.isEmpty, t.productID == legacyLifetimeProductID {
                // 历史终身买断：无到期时间，永久有效；优先级高于订阅
                legacyLifetimeOwned = true
                continue
            }
            hasValid = true
            if let exp = t.expirationDate, exp > (latestExpiry ?? .distantPast) {
                latestExpiry = exp
                latestProductID = t.productID
            }
        }
        if legacyLifetimeOwned {
            isSubscribed = true
            currentProductID = legacyLifetimeProductID
        } else {
            isSubscribed = hasValid
            currentProductID = hasValid ? (latestProductID ?? weeklyProductID) : nil
        }
        // 快路径（R-iOS-33）：已订阅不必等历史扫描即就绪；未订阅/过期的就绪由
        // refreshSubscriptionHistory 扫描结束无条件置位。
        if hasValid { isEntitlementReady = true }
        // 慢路径并发：订阅组历史扫描（决定 hasSubscriptionHistory 与未订阅态的就绪）
        Task { [weak self] in
            await self?.refreshSubscriptionHistory()
        }
    }

    /// Transaction.all 里本订阅组任一已验证交易 → hasSubscriptionHistory（含过期/撤销历史）。
    /// R-iOS-33：就绪语义 = 「三态已判定」——扫描结束（无论有无历史）都置 isEntitlementReady，
    /// 否则从未订阅的新用户两处都不置位 → 恒未就绪 → Splash 必超时 → 引导「继续」拿不到
    /// 三态（nil）→ 不弹订阅页（违反 spec §5.3）。
    private func refreshSubscriptionHistory() async {
        var history = false
        for await result in Transaction.all {
            guard let t = try? Self.checkVerified(result) else { continue }
            if ownedProductIDs.contains(t.productID) {
                history = true
                break
            }
        }
        hasSubscriptionHistory = history
        isEntitlementReady = true
    }

    // MARK: PayService —— 购买（spec §5.5 第 2/3/4 条）

    public func purchase(_ productID: String) async throws -> Bool {
        guard !purchaseInProgress else { return false }
        // 已订阅时 StoreKit 的 purchase() 不弹支付框直接返回现有交易，会被误判为新购买——短路。
        // 周/年同订阅组：有效期内买另一档走 StoreKit 升降级（会弹确认框，不算误判）；
        // 历史终身买断已拥有则任何商品都短路；买当前已持有的同一商品短路。
        if isSubscribed, currentProductID == productID
            || (!legacyLifetimeProductID.isEmpty && currentProductID == legacyLifetimeProductID) {
            return true
        }
        purchaseInProgress = true
        defer { purchaseInProgress = false }

        await ensureProductLoaded()
        guard let product = storeProducts[productID] else {
            throw PayError.productNotFound
        }

        // spec §5.5 第 2 条：下单与支付并行有界（≤3s）；先发「支付中」埋点（orderId 此刻为空，
        // 服务端已兼容空 orderId，参考工程同口径）
        let orderTask = Task { [weak self] () -> String? in
            await self?.createServerOrderBounded(productID: productID)
        }
        purchaseEvent(3, orderId: nil, tranId: nil)

        do {
            let granted = try await performPurchaseFlow(product, orderTask: orderTask)
            return granted
        } catch {
            // 失败/取消：埋点 5 + store/state PAY_FAILURE（尽量带上并行下单的 orderId，≤3s 有界）
            let orderId = await orderTask.value
            purchaseEvent(5, orderId: orderId, tranId: nil,
                          msg: error.isUserPurchaseCancel ? "user cancelled" : error.localizedDescription)
            reportPayState("PAY_FAILURE", orderId: orderId, tranId: nil,
                           oriTranId: nil, uuidString: nil)
            throw error
        }
    }

    /// 购买主体：排空遗留交易 → 等 active → purchase → 成功后 state → verify(重试) → finish。
    /// 返回 true=购买成功；false=Ask to Buy 等待审批（.pending，等 updates 或补单自愈）；取消/失败抛错
    private func performPurchaseFlow(_ product: Product,
                                     orderTask: Task<String?, Never>) async throws -> Bool {
        // product.purchase() 可能不弹框、直接把上次安装遗留的未 finish 交易当 .success 返回——
        // 有界排空（≤3 笔）直到拉起真实购买流程/取消/报错（参考工程同坑同解）
        let purchaseUUID = UUID()
        var result = try await performPurchase(product, purchaseUUID: purchaseUUID)
        for _ in 0..<3 {
            guard case .success(let verification) = result,
                  let stale = try? Self.checkVerified(verification),
                  !Self.isGrantable(stale, productIDs: ownedProductIDs) else { break }
            Log.info("[Pay] purchase 返回非活跃交易(id=\(stale.id))，finish 后重试")
            await stale.finish()
            result = try await performPurchase(product, purchaseUUID: purchaseUUID)
        }
        // join 并行下单：用户在系统弹窗停留期间下单通常早已返回；弱网最多补等尾延迟（有界 3s）
        let orderId = await orderTask.value
        guard case .success(let verification) = result else {
            // userCancelled 对齐参考口径计为支付失败并向上抛（外层统一埋点/上报）
            if case .userCancelled = result {
                throw PayError.userCancelled
            }
            // .pending（Ask to Buy）不算成功：等待审批，updates/补单自愈后由监听处理
            return false
        }
        let transaction = try Self.checkVerified(verification)
        let facts = Self.facts(of: transaction)
        // 立即放权（不阻塞支付结果回调）；finish/state/verify 挪后台
        if Self.isGrantable(transaction, productIDs: ownedProductIDs) {
            isSubscribed = true
            isEntitlementReady = true
            currentProductID = transaction.productID
        }
        // transactionId ↔ orderId 本地映射（跨启动补单自愈时也能回查订单号）
        if let orderId {
            Self.saveOrderMapping(transactionId: facts.transactionID, orderId: orderId)
        }
        purchaseEvent(4, orderId: orderId, tranId: facts.transactionID,
                      sandbox: IAPPayload.isSandbox(environment: facts.environment))
        // spec §5.5 第 3 条：state → verify（重试 3 次）→ finish；全部后台，失败自愈。
        // R-iOS-14：验单成功才 finish——最终失败不 finish，等补单/updates 自愈。
        Task { [weak self] in
            self?.reportPayState("PAY_SUCCESS", orderId: orderId, tranId: facts.transactionID,
                                 oriTranId: facts.originalTransactionID, uuidString: facts.uuidString)
            let verified = await self?.verifyWithRetry(facts, orderId: orderId) ?? false
            if verified {
                // 收入锚点（spec §6 通用锚点：10029 24h 收入 / 10 首日收入）——
                // 收尾 Task 44 补接线，只在购买路径上报（R-wrap-12：验单出口是购买/补单/
                // updates/恢复四路共用，恢复与续费不在购买路径重复计锚点）；
                // 价目取不到（商品未加载）时 cents==0 跳过上报，仅打日志。
                self?.noteRevenueAnchor(productID: facts.productID)
                await transaction.finish()
            }
            await self?.refreshEntitlement()
        }
        return true
    }

    /// 单次 product.purchase()（等 active + 瞬时故障自动重试一次，参考工程口径）
    private func performPurchase(_ product: Product, purchaseUUID: UUID) async throws -> Product.PurchaseResult {
        await waitForActiveState()
        do {
            // appAccountToken：verify/state 的 uuidString 来源（updates 回放可从 transaction 取回）
            return try await product.purchase(options: [.appAccountToken(purchaseUUID)])
        } catch {
            // 沙盒/审核环境常见的 StoreKitError.unknown("Unable to Complete Request") 等瞬时
            // 故障：自动重试一次（抛错即未扣款，重试安全）；非瞬时直接抛
            guard error.isTransientPurchaseFailure else { throw error }
            Log.warn("[Pay] purchase 瞬时失败，自动重试一次: \(error)")
            try? await Task.sleep(nanoseconds: 800_000_000)
            await waitForActiveState()
            return try await product.purchase(options: [.appAccountToken(purchaseUUID)])
        }
    }

    /// 系统支付框只在 App active 时才会真正拉起；未 active 轮询最多 2s 兜底放行（参考工程同口径）
    private func waitForActiveState(maxWait: TimeInterval = 2) async {
        let start = Date()
        while UIApplication.shared.applicationState != .active,
              Date().timeIntervalSince(start) < maxWait {
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
    }

    // MARK: 服务端验单（spec §5.5 第 3 条：失败重试 3 次，间隔 5s；走 zhongtai.storeVerify）

    /// R-iOS-14：返回 true = 验单成功（调用方才允许 finish）；false = 重试 3 次仍失败
    /// （**不 finish**，等启动/进订阅页补单与 updates 自愈）。
    @discardableResult
    private func verifyWithRetry(_ facts: IAPTransactionFacts, orderId: String?) async -> Bool {
        let sandbox = IAPPayload.isSandbox(environment: facts.environment)
        var failures = 0
        while true {
            do {
                let request = IAPPayload.verify(facts: facts, orderId: orderId,
                                                identifier: zhongtai.userId)
                try await zhongtai.storeVerify(request)
                purchaseEvent(6, orderId: orderId, tranId: facts.transactionID, sandbox: sandbox)
                return true
            } catch {
                failures += 1
                purchaseEvent(7, orderId: orderId, tranId: facts.transactionID, sandbox: sandbox,
                              msg: "attempt \(failures)/\(IAPRetryPolicy.maxRetries): \(error.localizedDescription)")
                guard IAPRetryPolicy.shouldRetry(afterFailures: failures) else {
                    Log.error("[Pay] 验单重试 3 次仍失败 txid=\(facts.transactionID)（保持未 finish，等补单/updates 自愈）")
                    return false
                }
                try? await Task.sleep(nanoseconds: UInt64(IAPRetryPolicy.delayMillis(afterFailures: failures)) * 1_000_000)
            }
        }
    }

    // MARK: PayService —— 恢复购买（spec §5.5 第 6 条：订阅页常驻按钮；启动不自动恢复）

    public func restore() async throws -> Bool {
        // R-fix-m1：AppStore.sync 失败（网络/未登录 App Store）向外抛——订阅页据此走
        // 「恢复失败，请稍后重试」分支；「未检测到有效会员记录」弹层只对应真实无交易，
        // 不得把失败伪装成无记录。（参考工程是 try? 吞错且 restore 不抛——本产品订阅页
        // 有失败三分支文案，按控制方裁定改为传播。）
        try await AppStore.sync()
        await refreshEntitlement()
        // 本订阅组全部已验证历史交易 → store/restore（订单组装与 9020 静默补报共用）
        let orders = await collectRestoreOrders()
        guard !orders.isEmpty else { return false }
        do {
            // storeRestore 只是把 orderInfoList 记到服务端：失败不阻塞本地权益判断
            //（权益以 StoreKit 本地交易为准），吞错记日志；下次恢复/验单仍会上报。
            //（与参考工程 try? 吞错同口径。）
            try await zhongtai.storeRestore(IAPPayload.restore(orders: orders))
        } catch {
            Log.warn("[Pay] store/restore 上报失败: \(error)")
        }
        // 恢复后对到期最晚的一笔再走 V2 验单（spec §5.5 第 6 条「→ 验单」）。
        // 返回值只用于埋点口径——恢复流程不 finish 本地交易（R-iOS-14 只约束
        // 购买/补单/updates 路径），本地权益以下方 refreshEntitlement 为准。
        if let primary = IAPPayload.primaryEntitlementFacts(in: orders) {
            _ = await verifyWithRetry(primary, orderId: Self.orderId(forTransaction: primary.transactionID))
        }
        await refreshEntitlement()
        return isSubscribed
    }

    /// 本订阅组全部已验证历史交易 → 恢复订单列表（权益字段取到期最晚一笔）。
    /// `restore()` 与 9020 静默补报（R-46-1）共用的组装口径：`Transaction.all` +
    /// `shouldVerify`（组内、未撤销、值得上报）。
    private func collectRestoreOrders() async -> [IAPPayload.RestoreOrder] {
        var orders: [IAPPayload.RestoreOrder] = []
        for await result in Transaction.all {
            guard let t = try? Self.checkVerified(result) else { continue }
            let facts = Self.facts(of: t)
            guard IAPPayload.shouldVerify(productID: facts.productID,
                                          subscriptionProductIDs: ownedProductIDs,
                                          isRevoked: facts.isRevoked) else { continue }
            orders.append(IAPPayload.RestoreOrder(facts: facts,
                                                  orderId: Self.orderId(forTransaction: facts.transactionID)))
        }
        return orders
    }

    /// 9020 自愈（R-46-1）：本机有有效订阅时向服务端静默补报一次权益。
    /// 与 `restore()` 的区别：**不调 `AppStore.sync()`**（规格 §5.5 第 6 条「启动不自动
    /// 恢复」；sync 可能弹系统框）、不做验单、不发埋点——只按 storeRestore 口径把
    /// 订单列表记到服务端（`_sync_entitlement` 由此写入权益，家庭业务的 9020 随之解除）。
    /// 失败吞错记日志不阻塞：调用方按返回 false 走既有分支重抛，下次 9020 或手动恢复购买再报。
    public func reportEntitlementQuietly() async -> Bool {
        guard isSubscribed else { return false }
        let orders = await collectRestoreOrders()
        guard !orders.isEmpty else { return false }
        do {
            try await zhongtai.storeRestore(IAPPayload.restore(orders: orders))
            return true
        } catch {
            Log.warn("[Pay] 9020 静默补报失败（不阻塞，下次 9020 或手动恢复购买再报）: \(error)")
            return false
        }
    }

    // MARK: PayService —— 补单（spec §5.5 第 7 条：启动与进入订阅页时）

    public func handleUnfinishedTransactions() async {
        for await result in Transaction.unfinished {
            guard let t = try? Self.checkVerified(result) else { continue }
            let facts = Self.facts(of: t)
            if IAPPayload.shouldVerify(productID: facts.productID,
                                       subscriptionProductIDs: ownedProductIDs,
                                       isRevoked: facts.isRevoked) {
                // R-iOS-14：验单成功才 finish——最终失败不 finish，留在 unfinished
                // 队列里等下次启动/进订阅页补单与 updates 自愈。
                if await verifyWithRetry(facts, orderId: Self.orderId(forTransaction: facts.transactionID)) {
                    await t.finish()
                }
            } else {
                // 不值得验单（非本订阅组/已撤销）：直接 finish 清队列
                await t.finish()
            }
            await refreshEntitlement()
        }
    }

    /// updates 监听（新交易：续费/退款/降级）→ 先刷新权益，再按验单结果 finish（R-iOS-14）：
    /// 组内未撤销交易验单成功才 finish；最终失败不 finish（本监听与补单会再投）；
    /// 非组内/已撤销交易直接 finish。
    private func handleTransactionUpdate(_ result: VerificationResult<Transaction>) async {
        guard let transaction = try? Self.checkVerified(result) else { return }
        let facts = Self.facts(of: transaction)
        await refreshEntitlement()
        if IAPPayload.shouldVerify(productID: facts.productID,
                                   subscriptionProductIDs: ownedProductIDs,
                                   isRevoked: facts.isRevoked) {
            if await verifyWithRetry(facts, orderId: Self.orderId(forTransaction: facts.transactionID)) {
                await transaction.finish()
            }
        } else {
            await transaction.finish()
        }
        await refreshEntitlement()
    }

    // MARK: 天枢下单与商品映射（best-effort：未配置/失败 fail-open，权益以 StoreKit 为准）

    /// zhongtai.storeCatalog → iosProductId → commodityId 映射（一次进程一次）。
    /// 同时拉自动续期（周/年会员）与一次性买断（历史终身会员，天枢归 TYPE_COMSUMABLE 目录）两类；
    /// 任一类型失败不影响另一类，下单时 commodityMap 缺项按未配置跳过（fail-open）。
    private func ensureCommodityMap() async {
        guard commodityMap.isEmpty else { return }
        for property in ["TYPE_AUTO_RENEWAL", "TYPE_COMSUMABLE"] {
            let products = (try? await zhongtai.storeCatalog(commodityProperty: property)) ?? []
            for p in products {
                guard let iosID = p.iosProductId, !iosID.isEmpty else { continue }
                commodityMap[iosID] = p.commodityId ?? ""
            }
        }
    }

    /// zhongtai.storeOrder（type=3、commodityId、commoditNum、identifier=天枢 userId）→ orderId；
    /// 埋点 1=下单成功 / 2=下单失败（spec §5.5 第 8 条）
    private func createServerOrder(productID: String) async -> String? {
        await ensureCommodityMap()
        guard let commodityId = commodityMap[productID], !commodityId.isEmpty else {
            purchaseEvent(2, orderId: nil, tranId: nil, msg: "commodity not configured in tianxu")
            return nil
        }
        do {
            let orderId = try await zhongtai.storeOrder(type: 3, commodityId: commodityId,
                                                        commoditNum: "1",
                                                        identifier: zhongtai.userId)
            purchaseEvent(1, orderId: orderId, tranId: nil)
            return orderId
        } catch {
            purchaseEvent(2, orderId: nil, tranId: nil, msg: error.localizedDescription)
            return nil
        }
    }

    /// 有界下单（≤3s，与系统弹窗并行；超时 cancel 网络子任务——参考工程 1010 口径）
    private func createServerOrderBounded(productID: String) async -> String? {
        await withTaskGroup(of: String?.self) { group in
            group.addTask { await self.createServerOrder(productID: productID) }
            group.addTask {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    // MARK: store/state 与埋点

    private func reportPayState(_ orderState: String, orderId: String?, tranId: String?,
                                oriTranId: String?, uuidString: String?) {
        Task { [weak self] in
            guard let self else { return }
            let request = IAPPayload.state(orderState, orderId: orderId, tranId: tranId,
                                           oriTranId: oriTranId, uuidString: uuidString)
            try? await self.zhongtai.storeState(request)
        }
    }

    /// app_purchase 埋点（spec §5.5 第 8 条 7 态：1 下单成功 / 2 下单失败 / 3 支付中 /
    /// 4 支付成功 / 5 支付失败 / 6 验证成功 / 7 验证失败；带 orderId、transactionIdentifier、
    /// sandbox、msg）经 ZhongtaiService.reportEvent
    private func purchaseEvent(_ state: Int, orderId: String?, tranId: String?,
                               sandbox: Bool = false, msg: String = "") {
        let params: [String: Any] = ["state": state,
                                     "orderId": orderId ?? "",
                                     "transactionIdentifier": tranId ?? "",
                                     "sandbox": sandbox,
                                     "msg": msg]
        Task { try? await zhongtai.reportEvent(name: "app_purchase", params: params) }
    }

    /// 收入锚点（spec §6 通用锚点：10029 24h 收入 / 10 首日收入）——只在购买路径上报
    /// （R-wrap-12：验单出口为购买/补单/updates/恢复四路共用，调用点在 purchase 路径
    /// `verifyWithRetry` 成功之后；参考工程同口径只在购买流程记一次，恢复/续费不重复计）。
    private func noteRevenueAnchor(productID: String) {
        guard let product = storeProducts[productID] else {
            Log.warn("[Pay] 收入锚点跳过：商品价目未加载 pid=\(productID)")
            return
        }
        let cents = Int(truncating: NSDecimalNumber(decimal: product.price)
            .multiplying(byPowerOf10: 2).rounding(accordingToBehavior: nil))
        guard cents > 0 else {
            Log.warn("[Pay] 收入锚点跳过：价目为零 pid=\(productID)")
            return
        }
        AnchorReporter.shared.notePurchaseRevenue(cents: cents)
    }

    // MARK: 商品补载与纯工具

    /// 商品未加载时补载一次（订阅页进页自愈；沙盒/TestFlight 启动加载偶发失败）
    private func ensureProductLoaded() async {
        guard storeProducts.isEmpty else { return }
        await loadProducts()
    }

    /// 交易事实提取（本 SDK 的 `Transaction.environment` 是非 Optional 的 AppStore.Environment；
    /// 计划按 Optional 口径写 `?.rawValue`，实机工具链直接报错——改为直取 rawValue）
    private static func facts(of transaction: Transaction) -> IAPTransactionFacts {
        IAPTransactionFacts(
            transactionID: String(transaction.id),
            originalTransactionID: String(transaction.originalID),
            productID: transaction.productID,
            environment: transaction.environment.rawValue,
            expiresAtMs: transaction.expirationDate.map { Int64($0.timeIntervalSince1970 * 1000) },
            isRevoked: transaction.revocationDate != nil,
            uuidString: transaction.appAccountToken?.uuidString ?? "")
    }

    /// 放权口径：未撤销 + 商品在本订阅组（到期与否由 currentEntitlements 判，见 refreshEntitlement）
    private static func isGrantable(_ transaction: Transaction, productIDs: Set<String>) -> Bool {
        transaction.revocationDate == nil && productIDs.contains(transaction.productID)
    }

    private static func checkVerified<T>(_ result: VerificationResult<T>) throws -> T {
        switch result {
        case .unverified(_, let error): throw error
        case .verified(let value): return value
        }
    }

    /// transactionId ↔ orderId 本地映射（UserDefaults；跨启动补单自愈时回查订单号）
    private static func saveOrderMapping(transactionId: String, orderId: String) {
        UserDefaults.standard.set(orderId, forKey: "zaizhe.pay.order.\(transactionId)")
    }

    private static func orderId(forTransaction txid: String) -> String? {
        UserDefaults.standard.string(forKey: "zaizhe.pay.order.\(txid)")
    }
}
