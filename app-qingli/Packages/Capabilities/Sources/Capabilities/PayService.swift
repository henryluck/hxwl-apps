import CoreKit
import StoreKit

/// 支付错误（购买流程对 UI 的可读反馈）
public enum PayError: LocalizedError {
    /// 商品信息未加载（StoreKit 未返回该 productID，常见于沙盒/模拟器无 .storekit 配置或网络问题）
    case productNotFound
    public var errorDescription: String? {
        switch self {
        case .productNotFound: return "商品信息未加载，请检查网络后重试"
        }
    }
}

// MARK: - 购买错误的用户可读映射 + 瞬时故障判定

public extension Error {
    /// 购买失败对用户展示的文案。
    /// 背景：App Review 实拍「购买失败 / Unable to Complete Request」——
    /// 那是 StoreKitError.unknown 的英文 localizedDescription，直接透出体验差且不可操作。
    /// 统一映射为中文可重试文案；原始错误只进日志，不透给用户。
    var payUserMessage: String {
        if let payError = self as? PayError, let desc = payError.errorDescription {
            return desc
        }
        if let skError = self as? StoreKitError {
            switch skError {
            case .networkError:
                return "网络连接异常，请检查网络后重试"
            case .notAvailableInStorefront:
                return "该商品在当前地区暂不可用"
            case .unknown, .systemError:
                return "商店服务暂时不可用，请稍后重试"
            default:
                return "购买未完成，请稍后重试"
            }
        }
        // SKErrorDomain(StoreKit 1)/Product.PurchaseError/其他：兜底文案，不透内部细节
        return "购买未完成，请稍后重试"
    }

    /// 是否值得自动重试一次的瞬时故障（unknown/network/system 多为环境抖动，
    /// 审核沙盒环境尤为常见）；userCancelled/商品未配置等重试无意义。
    var isTransientPurchaseFailure: Bool {
        guard let skError = self as? StoreKitError else { return false }
        switch skError {
        case .unknown, .networkError, .systemError: return true
        default: return false
        }
    }
}

// MARK: - QingliPayService 真实实现：StoreKit 2（从魔盒桌面提炼，productID 由说明书注入）

@MainActor
public final class QingliStoreKitPayService: NSObject, ObservableObject, QingliPayService {
    @Published public private(set) var isPro = false
    /// 首期优惠资格：新用户 true；同订阅组有历史交易（复订）false。
    /// 订阅页大数字据此显示首期价或续费价。默认 true（按新用户展示）。
    @Published public private(set) var isIntroEligible = true
    /// 是否有订阅历史（含已到期未续）。refreshEntitlement 时由本地已验证交易计算
    /// （Transaction.latest 不受是否到期影响，比沙盒 isEligibleForIntroOffer 可靠）。
    @Published public private(set) var hasSubscriptionHistory = false
    @Published public private(set) var product: Product?
    @Published public private(set) var purchaseInProgress = false
    /// StoreKit 真实展示价（订阅页优先用，未加载则回退 spec 配置价）。
    /// 首期价：取主商品的 introductory offer（首期优惠统一走 ASC introductory offer）。
    /// 产品要求：订阅页价格**统一人民币展示，不随手机语言/国家（App Store 店面）变化**。
    /// StoreKit 的 displayPrice 按店面结算货币格式化（美区 US$、日区 JP¥ 等），
    /// 故仅当「店面=中国大陆(CHN) 且 商品结算货币=CNY」时才采用真实价（与 ASC 改价同步）；
    /// 其余语言/国家一律返回 nil，订阅页回退 spec 配置价（¥8/¥48）—— 任何店面都显示人民币。
    public var introDisplayPrice: String? {
        guard isChinaStorefront, isCNYBilling else { return nil }
        return products[productID]?.subscription?.introductoryOffer?.displayPrice
    }
    public var renewDisplayPrice: String? {
        guard isChinaStorefront, isCNYBilling else { return nil }
        return products[productID]?.displayPrice
    }

    /// 当前店面结算货币是否人民币：取商品价格格式样式里的真实货币代码（iOS 15+）。
    /// 未加载/取不到视为非 CNY → 走配置价，宁可显示稳定的人民币配置价也不用外币。
    private var isCNYBilling: Bool {
        products[productID]?.priceFormatStyle.currencyCode == "CNY"
    }

    /// 当前 App Store 店面是否为中国大陆（结算货币为人民币 CNY 的唯一店面）。
    /// displayPrice 按店面结算货币格式化，仅中国店面能产出人民币价，其余回退配置价（¥）。
    /// Storefront.current 是 async，故在 loadProducts 中拉取后缓存，供同步计算属性读取。
    private var isChinaStorefront: Bool {
        storefrontCountryCode == "CHN"
    }

    private let productID: String                // 常规商品（订阅页默认/续费；首期优惠走其 introductory offer）
    private let retentionProductID: String?      // 挽留商品（诱导页，可选）
    /// 渠道低价墙商品（独立订阅组，移植文档 §5；nil = 功能关闭）
    private let saleProductID: String?
    private var products: [String: Product] = [:]
    /// 当前店面区域码（loadProducts 异步拉取 Storefront.current 后缓存；nil=未拉取，按非中国店面兜底显示配置价 ¥）
    private var storefrontCountryCode: String?
    private var updatesTask: Task<Void, Never>?
    /// 服务端验单+下单+埋点（可选）。注入后走文档 8.5 全链路：
    /// 购买前服务端下单（orderId）→ 苹果支付 → 支付状态上报 → 验单（失败重试 3 次）
    /// + app_purchase 七态埋点。全部为「加法、非阻塞」：失败不影响本地放权。
    private let iapVerifier: (any QingliZhongtaiService)?
    /// commodityId（中台商品 id）↔ iosProductId（StoreKit 商品 id）映射。
    /// 下单用 commodityId，购买用 iosProductId —— 中台商品列表返回后建立。
    private var commodityByProductID: [String: String] = [:]
    /// transactionId ↔ orderId 本地关联（文档 8.5.2/8.5.3：验单需要）。
    private var orderIDByTransactionID: [String: String] = [:]
    /// 当前购买会话的 orderId（purchase 前下单拿到，支付回调/验单时消费）。
    private var pendingOrderID: String?
    /// 【文档 8.4.3】购买成功钩子：金额（分）回调给壳层 QingliAnchorReporter 做首日/24h Arpu 锚点。
    /// 由壳层注入（FactoryApp 装配 QingliAnchorReporter 时赋值）；nil 时购买链路不受影响。
    public var anchorPurchaseHook: ((UInt64) -> Void)?

    // MARK: - 渠道低价墙（广点通首周 ¥1.8，移植文档 §5）

    /// sale 商品首期展示价（限中国店面；其余店面返回 nil 让订阅页回退配置价 ¥——
    /// displayPrice 按店面格式化，美区沙盒会出 US$，展示口径要求统一人民币）。
    public var saleIntroDisplayPrice: String? {
        guard let id = saleProductID, let product = products[id],
              storefrontCountryCode == "CHN" else { return nil }
        return product.subscription?.introductoryOffer?.displayPrice
    }

    /// sale 商品续费展示价（同上，仅中国店面）。
    public var saleRenewDisplayPrice: String? {
        guard let id = saleProductID, let product = products[id],
              storefrontCountryCode == "CHN" else { return nil }
        return product.displayPrice
    }

    /// sale 订阅组首期资格（三段式，见 refreshSaleEligibility）。
    @Published public private(set) var isSaleIntroEligible = true

    /// 展示价字符串 → 分（取数字与小数点，四舍五入到分；对齐 wxdh 口径）。
    static func amountCents(from displayPrice: String) -> UInt64 {
        let digits = displayPrice.filter { "0123456789.".contains($0) }
        guard let value = Double(digits) else { return 0 }
        return UInt64((value * 100).rounded())
    }

    public init(productID: String, retentionProductID: String? = nil,
                saleProductID: String? = nil,
                iapVerifier: (any QingliZhongtaiService)? = nil) {
        self.productID = productID
        self.iapVerifier = iapVerifier
        if let retentionProductID, !retentionProductID.isEmpty {
            self.retentionProductID = retentionProductID
        } else {
            self.retentionProductID = nil
        }
        // 移植文档 §5：空串归一为 nil（功能关闭）
        if let saleProductID, !saleProductID.isEmpty {
            self.saleProductID = saleProductID
        } else {
            self.saleProductID = nil
        }
        super.init()
        // 中台商品列表：建立 commodityId ↔ iosProductId 映射（下单用；失败静默降级为无订单购买）
        if let verifier = iapVerifier {
            Task { [weak self] in
                if let list = try? await verifier.iapProducts(type: .autoRenewable) {
                    guard let self else { return }
                    for item in list {
                        if let cid = item.commodityId, let pid = item.iosProductId {
                            self.commodityByProductID[pid] = cid
                        }
                    }
                }
            }
        }
        updatesTask = Task { [weak self] in
            for await result in Transaction.updates {
                guard let self else { continue }
                if let transaction = try? Self.checkVerified(result) {
                    // 与 purchase 路径同策略：verified 即放权，finish/重查/上报随后。
                    // 已撤销（退款/家庭共享收回）的交易不放权。
                    // isPro 是 @Published：赋值必须在主线程（objectWillChange 在后台
                    // 线程发射会让 SwiftUI 视图崩溃），Task {} 默认不继承 MainActor
                    if transaction.revocationDate == nil,
                       self.entitlementIDs.contains(transaction.productID) {
                        await MainActor.run { self.isPro = true }
                    }
                    await transaction.finish()
                    await self.refreshEntitlement()
                    await self.reportServerVerification(transaction)
                }
            }
        }
        Task { [weak self] in
            await self?.loadProducts()
            await self?.refreshEntitlement()
        }
    }

    deinit { updatesTask?.cancel() }

    private func loadProducts() async {
        var ids = [productID]
        if let retentionProductID { ids.append(retentionProductID) }
        if let saleProductID { ids.append(saleProductID) }   // 渠道低价墙商品一并拉取（§5）
        do {
            let fetched = try await Product.products(for: ids)
            for p in fetched { products[p.id] = p }
            if fetched.isEmpty {
                // 首次拉取为空时延时重试一次：沙盒/弱网下启动即查常返回空，
                // 数百 ms 后重试往往能拿到（ASC 商品未配置/协议未签时始终为空）
                try? await Task.sleep(nanoseconds: 800_000_000)
                let retried = try await Product.products(for: ids)
                for p in retried { products[p.id] = p }
                if retried.isEmpty {
                    print("[Pay] ⚠️ 商品列表仍为空 —— 依次排查：①ASC「付费App协议」未签/未生效 ②商品(com.hxwl.qlzs.weekly / .weekly.sale)未创建或缺元数据(名称/价格/审核截图) ③商品ID与bundle不匹配 ④真机未登录沙盒账号/网络不通")
                    print("[Pay]    storefront=\(storefrontCountryCode ?? "nil(未取到)") ids=\(ids)")
                }
            }
        } catch {
            print("[Pay] ❌ loadProducts error: \(error)")
        }
        product = products[productID]   // 常规商品（订阅页回退/续费用）
        // 缓存店面区域：订阅页价格统一人民币 —— 仅「中国店面 + 商品 CNY 结算」用 StoreKit
        // 真实价（与 ASC 改价同步），其余手机语言/国家一律回退 spec 配置价 ¥8/¥48
        storefrontCountryCode = await Storefront.current?.countryCode
        await refreshIntroEligibility()
        await refreshSaleEligibility()
    }

    /// 首期优惠资格三段式判定（my-rules.md #1）：
    /// ① `hasSubscriptionHistory`（currentEntitlements/latest 命中，在订或已取消未到期）
    ///    → 无资格（Apple：现有订阅者不享首期；兼挡沙盒误报 isEligible=true）；
    /// ② 历史交易中**已领过**首期优惠（Transaction.all 里 offerType == .introductory）
    ///    → 无资格——Apple 政策「从未领过才可享」，已领过又取消/过期的用户不可再享，
    ///    而 isEligibleForIntroOffer 对该人群会误报 true（¥8 显示实扣 ¥48 的坑）；
    /// ③ 其余（真新用户/沙盒重置资格）→ 以 Apple 实时 isEligibleForIntroOffer 为准。
    /// 需在商品加载后调用；商品未加载或主商品未配首期优惠时保持默认 true。
    private func refreshIntroEligibility() async {
        // UI 测试/截屏钩子：-uitest-force-renewal 强制按复购态（无首期资格）展示，
        // 用于截取《复购订阅页面》原型对照，不影响真实用户逻辑
        if ProcessInfo.processInfo.arguments.contains("-uitest-force-renewal") {
            isIntroEligible = false
            return
        }
        // ① 在订/未到期挡
        if hasSubscriptionHistory {
            isIntroEligible = false
            return
        }
        // ② 历史已领过首期挡（Transaction.all 全量扫描，含已过期交易）；
        //    首次调用前先做一次扫描（懒执行，开销大的全量扫描只跑一次）
        if !introHistoryScanned {
            await scanIntroOfferHistory()
        }
        if hasUsedIntroOffer {
            isIntroEligible = false
            return
        }
        // ③ 其余以 Apple 为准
        guard let sub = products[productID]?.subscription,
              sub.introductoryOffer != nil else { return }
        isIntroEligible = await sub.isEligibleForIntroOffer
    }

    /// sale 订阅组首期资格三段式（移植文档 §5；随主组资格一并刷新——分开挂会漏刷新点）：
    /// ① 在订（任一权益商品）→ 无资格（防并行双订阅；isPro 时不弹墙，此条兜边角）
    /// ② 本地铁证：Transaction.all 中 sale 商品已领过 introductory → 无资格——
    ///    Apple 的 isEligibleForIntroOffer 对「已领过又取消」会误报 true，不能只信它
    /// ③ 其余以 Apple 对 sale 商品的实时判定为准
    /// 主组历史不影响 sale 组资格，反之亦然（独立订阅组语义）。
    /// 商品未加载时问不到 Apple：沿用现值（默认 true 按可享展示，购买时再报错）。
    private func refreshSaleEligibility() async {
        guard let saleProductID else { return }
        // ① 在订挡（与主组同口径）
        if hasSubscriptionHistory {
            isSaleIntroEligible = false
            return
        }
        // ② 本地铁证：扫全量交易中 sale 商品且领过首期优惠（懒扫描一次，与主组共用一次遍历的成本可忽略）
        var usedSaleIntro = false
        for await result in Transaction.all {
            if let t = try? Self.checkVerified(result),
               t.productID == saleProductID,
               t.offerType == .introductory {
                usedSaleIntro = true
                break
            }
        }
        if usedSaleIntro {
            isSaleIntroEligible = false
            return
        }
        // ③ Apple 实时判定
        guard let sub = products[saleProductID]?.subscription,
              sub.introductoryOffer != nil else { return }
        isSaleIntroEligible = await sub.isEligibleForIntroOffer
    }

    private var hasUsedIntroOffer = false
    private var introHistoryScanned = false

    /// 扫描历史交易中是否领过首期优惠（规则 #1②）
    private func scanIntroOfferHistory() async {
        var used = false
        for await result in Transaction.all {
            if let transaction = try? Self.checkVerified(result),
               transaction.offerType == .introductory {
                used = true
                break
            }
        }
        hasUsedIntroOffer = used
        introHistoryScanned = true
    }

    public func purchase() async throws {
        // 订阅页主 CTA：买主商品。StoreKit 自动应用其 introductory offer
        // （首期优惠价），offer 到期后自动恢复原价 —— 实现「首期价 → 续费价」。
        try await purchase(productID: productID)
    }

    public func purchase(productID: String) async throws {
        guard !purchaseInProgress else { return }
        // 已是会员（取消续费未到期/续订到账/恢复完成）：StoreKit 对已有有效订阅的
        // purchase() 不弹支付框、直接返回现有交易，会被误判为"新购买成功"。
        // 此处短路，由订阅页收起页面，不再走"购买成功"提示。
        guard !isPro else {
            print("[Pay] purchase skipped: already pro")
            return
        }
        // 置位必须在 loadProducts 的 await 之前，否则商品未加载时两个快速调用
        // 可在 await 期间双双穿过 guard，并发触发两次 product.purchase()
        purchaseInProgress = true
        defer { purchaseInProgress = false }
        if products[productID] == nil {
            // 可能是启动时加载失败/未完成，点击时再补加载一次
            await loadProducts()
        }
        guard let product = products[productID] else {
            print("[Pay] ❌ purchase(productID:\(productID)) 商品不存在；已加载=\(products.keys.joined(separator: ",")) storefront=\(storefrontCountryCode ?? "nil")")
            reportPurchaseEvent(state: 2, orderId: "", transactionId: "", sandbox: false, msg: "product not found: \(productID)")
            throw PayError.productNotFound
        }
        // 文档 8.5.2：用户发起购买前先服务端下单（拿 orderId；失败降级为无订单购买，不阻断）
        let orderId = await createServerOrder(productID: productID)
        pendingOrderID = orderId
        let result: Product.PurchaseResult
        do {
            reportPurchaseEvent(state: 3, orderId: orderId ?? "", transactionId: "", sandbox: Self.isSandboxEnv, msg: "")
            result = try await product.purchase()
        } catch {
            // 沙盒/审核环境常见 StoreKitError.unknown("Unable to Complete Request") 等
            // 瞬时故障：自动重试一次再向用户报错（抛错即未扣款，重试安全；不弹第二次
            // 支付确认框以外的副作用）。非瞬时错误（用户取消不走到这/商品问题）直接抛。
            guard error.isTransientPurchaseFailure else {
                print("[Pay] ❌ purchase failed (non-retryable): \(error)")
                reportPurchaseEvent(state: 5, orderId: orderId ?? "", transactionId: "", sandbox: Self.isSandboxEnv, msg: error.localizedDescription)
                reportPayState(.failure, orderId: orderId, tranId: nil)
                throw error
            }
            print("[Pay] ⚠️ purchase transient failure, auto-retry once: \(error)")
            try? await Task.sleep(nanoseconds: 800_000_000)
            result = try await product.purchase()
        }
        if case .success(let verification) = result {
            let transaction = try Self.checkVerified(verification)
            // 已验证交易即放权凭证：立即置 isPro 解除订阅墙遮罩；
            // finish()/权益重查/服务端验单挪后台，失败自愈（finish 未完成会在下次
            // 启动经 Transaction.updates 重投，由监听补 finish）
            if entitlementIDs.contains(transaction.productID) { isPro = true }
            let txid = String(transaction.id)
            // 文档 8.5.3：本地保存 transactionId↔orderId 关系（验单用）
            if let oid = orderId { orderIDByTransactionID[txid] = oid }
            reportPurchaseEvent(state: 4, orderId: orderId ?? "", transactionId: txid,
                                sandbox: transaction.environment == .sandbox, msg: "")
            reportPayState(.success, orderId: orderId, tranId: txid)
            // 【文档 8.4.3】锚点：Arpu 累计回传（首日/24h 窗口，金额=展示价换算分）
            anchorPurchaseHook?(Self.amountCents(from: product.displayPrice))
            Task { [weak self] in
                await transaction.finish()
                await self?.refreshEntitlement()
                await self?.reportServerVerification(transaction)
            }
        }
        // .userCancelled / .pending 是 PurchaseResult 的非 success 分支，静默不抛；
        // 系统级错误由 try 向上抛，供订阅页给用户提示。
    }

    public func restore() async {
        try? await AppStore.sync()
        await refreshEntitlement()
        // 文档 8.5.6：恢复购买上报 —— 列出有交易 id 的历史交易（orderInfoList）。
        // AppStore.sync 后 currentEntitlements 已刷新；恢复成功与否由权益变化体现。
        if let verifier = iapVerifier {
            var orderInfoList: [[String: Any]] = []
            for id in entitlementIDs {
                if let latest = await Transaction.latest(for: id),
                   let verified = try? Self.checkVerified(latest) {
                    orderInfoList.append([
                        "transactionId": String(verified.id),
                        "originTransactionId": String(verified.originalID),
                    ])
                }
            }
            if !orderInfoList.isEmpty {
                try? await verifier.iapRestore(orderInfoList: orderInfoList)
            }
        }
    }

    public func refreshEntitlement() async {
        // 订阅历史：任一权益商品存在已验证交易即算（含已到期——latest 不受过期影响）。
        // 先算历史再查资格：refreshIntroEligibility 用它做本地兜底。
        var had = false
        for id in entitlementIDs {
            if let latest = await Transaction.latest(for: id),
               (try? Self.checkVerified(latest)) != nil {
                had = true
                break
            }
        }
        hasSubscriptionHistory = had
        var pro = false
        for await result in Transaction.currentEntitlements {
            if let transaction = try? Self.checkVerified(result),
               entitlementIDs.contains(transaction.productID) {
                pro = true
            }
        }
        isPro = pro
        // 购买/恢复/退订后资格会变化，随权益刷新一并重查（商品未就绪时静默跳过）
        await refreshIntroEligibility()
        await refreshSaleEligibility()
    }

    /// 计入 pro 权益的商品集合（主商品/挽留/sale，任一有效订阅即 pro——
    /// sale 购买成功同样解锁，移植文档 §5）
    private var entitlementIDs: Set<String> {
        var ids: Set<String> = [productID]
        if let retentionProductID { ids.insert(retentionProductID) }
        if let saleProductID { ids.insert(saleProductID) }
        return ids
    }

    // MARK: - 服务端链路（加法、非阻塞）

    /// 文档 8.5.2：服务端下单。iosProductId → commodityId 映射缺失（中台商品列表
    /// 未拉到/未配置该商品）时返回 nil，购买继续走无订单模式（状态上报会报订单不存在，
    /// 属中台侧配置问题，不阻断用户支付）。
    private func createServerOrder(productID: String) async -> String? {
        guard let verifier = iapVerifier else { return nil }
        // 映射未建立时补拉一次商品列表
        if commodityByProductID.isEmpty {
            if let list = try? await verifier.iapProducts(type: .autoRenewable) {
                for item in list {
                    if let cid = item.commodityId, let pid = item.iosProductId {
                        commodityByProductID[pid] = cid
                    }
                }
            }
        }
        guard let commodityId = commodityByProductID[productID] else {
            print("[Pay] ⚠️ 中台无 \(productID) 的商品映射，跳过服务端下单")
            return nil
        }
        do {
            let orderId = try await verifier.iapCreateOrder(commodityId: commodityId, userId: verifier.userId)
            if let orderId {
                reportPurchaseEvent(state: 1, orderId: orderId, transactionId: "", sandbox: Self.isSandboxEnv, msg: "")
            }
            return orderId
        } catch {
            // 下单失败埋点（状态 2 由 reportPurchaseEvent 统一口径：下单失败）
            reportPurchaseEvent(state: 2, orderId: "", transactionId: "", sandbox: Self.isSandboxEnv,
                                msg: "create order failed: \(error.localizedDescription)")
            print("[Pay] ⚠️ 服务端下单失败（继续无订单购买）: \(error)")
            return nil
        }
    }

    /// 购买/恢复成功后异步上报：票据验单（失败重试 3 次，文档 8.5.4）+ 支付状态。
    /// 失败静默，绝不影响 isPro。
    private func reportServerVerification(_ transaction: Transaction) async {
        // 【server 日志 8.5.4 排查】0 次 store/verify 的门控点全部留痕：
        // ①iapVerifier 未注入 ②receipt 读不到（SK2 沙盒新装首笔 receipt 可能延迟生成）
        guard let verifier = iapVerifier else {
            Log.warn("[验单] 跳过：iapVerifier 未注入（中台未配置）")
            return
        }
        // SK2 沙盒新装环境首笔交易后 receipt 文件可能延迟生成——直接读会 nil →
        // 静默 return → server 侧 0 次 store/verify（wxdh 曾踩过同坑）。
        // 修：有界等待重试读 receipt（3 次 × 2s），仍空则留痕放弃。
        var receipt: String?
        for attempt in 1...3 {
            if let r = Self.appReceiptBase64(), !r.isEmpty {
                receipt = r
                break
            }
            Log.info("[验单] receipt 未就绪（第 \(attempt)/3 次），2s 后重读")
            try? await Task.sleep(nanoseconds: 2_000_000_000)
        }
        guard let receipt else {
            Log.warn("[验单] receipt 持续为空，放弃验单 txid=\(transaction.id)（下次启动补单链会重投）")
            return
        }
        let txid = String(transaction.id)
        let orderId = orderIDByTransactionID[txid] ?? pendingOrderID
        // 文档 8.5.4：验单带商品金额/币种/推介优惠（首购优惠价 promotionAmount）。
        // StoreKit2 的 Transaction.offer 只有 id/type/paymentMode，无价格——
        // 推介优惠价从 Product.subscription.introductoryOffer.price 取（即 SK1 的
        // introductoryPrice 等价物）；金额 Product.price（Decimal）；币种用店面
        // countryCode（服务端按店面解析）。
        // 【2026-11-28 文档核对】309-601 中 amount/currency 是**必填**——
        // 补单/续订/恢复路径的交易可能先于 loadProducts 到达（products 字典无该
        // 商品），此处现查一次 Apple 商品兜底；仍取不到才允许缺省（服务端按店面兜底）。
        var product = products[transaction.productID]
        if product == nil {
            // 现查兜底（失败静默——验单字段缺省由服务端店面兜底）
            product = (try? await Product.products(for: [transaction.productID]))?.first
        }
        // 币种兜底：店面码未缓存（loadProducts 未跑）时现取一次
        var currencyCode = storefrontCountryCode
        if currencyCode == nil {
            currencyCode = (try? await Storefront.current)?.countryCode
        }
        let hasOffer: Bool
        if #available(iOS 17.2, *) {
            hasOffer = transaction.offer != nil
        } else {
            hasOffer = transaction.offerType != nil
        }
        let promoAmount: Decimal? = (hasOffer ? product?.subscription?.introductoryOffer?.price : nil)
        Task {
            var retry = 0
            while retry <= 3 {
                do {
                    try await verifier.iapVerify(
                        receiptData: receipt,
                        transactionId: txid,
                        orderId: orderId,
                        isSandbox: transaction.environment == .sandbox,
                        amount: product?.price,
                        currency: currencyCode,
                        promotionAmount: promoAmount
                    )
                    reportPurchaseEvent(state: 6, orderId: orderId ?? "", transactionId: txid,
                                        sandbox: transaction.environment == .sandbox, msg: "")
                    return
                } catch {
                    retry += 1
                    if retry > 3 {
                        reportPurchaseEvent(state: 7, orderId: orderId ?? "", transactionId: txid,
                                            sandbox: transaction.environment == .sandbox,
                                            msg: error.localizedDescription)
                        return
                    }
                    // 文档：失败 5s 后重试
                    try? await Task.sleep(nanoseconds: 5_000_000_000)
                }
            }
        }
    }

    /// 文档 8.5.3：上报苹果购买状态（PAY_SUCCESS / PAY_FAILURE；platform=apple 服务端补）。
    private func reportPayState(_ state: TianxuPayState, orderId: String?, tranId: String?) {
        guard let verifier = iapVerifier else { return }
        Task { try? await verifier.iapReportPayState(state: state, orderId: orderId, tranId: tranId) }
    }

    /// 文档 8.5.7：app_purchase 七态埋点
    ///（1下单成功 2下单失败 3支付中 4支付成功 5支付失败 6验证成功 7验证失败）。
    /// 实时上报失败 → 入批量队列重传（文档 8.6.2⑤）。
    private func reportPurchaseEvent(state: Int, orderId: String, transactionId: String,
                                     sandbox: Bool, msg: String) {
        guard let verifier = iapVerifier else { return }
        let params: [String: Any] = [
            "state": state,
            "orderId": orderId,
            "transactionIdentifier": transactionId,
            "sandbox": sandbox,
            "msg": msg,
        ]
        Task {
            do {
                try await verifier.reportEvent(name: "app_purchase", params: params)
            } catch {
                QingliTelemetryBatchQueue.shared.enqueue(name: "app_purchase", offset: 0, params: params)
            }
        }
    }

    /// 票据 URL 是否沙盒环境（StoreKit 1 receipt 路径含 sandbox）。
    private static var isSandboxEnv: Bool {
        Bundle.main.appStoreReceiptURL?.lastPathComponent == "sandboxReceipt"
            || Bundle.main.appStoreReceiptURL?.path.contains("sandboxReceipt") == true
    }

    /// 读取 App Store 票据并 base64（匹配 ios-server /api/v1/store/verify 的 receiptData 契约）。
    private static func appReceiptBase64() -> String? {
        guard let url = Bundle.main.appStoreReceiptURL,
              let data = try? Data(contentsOf: url) else { return nil }
        return data.base64EncodedString()
    }

    private static func checkVerified<T>(_ result: VerificationResult<T>) throws -> T {
        switch result {
        case .unverified(_, let error): throw error
        case .verified(let value): return value
        }
    }
}
