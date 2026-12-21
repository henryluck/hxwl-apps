import Combine
import Foundation
import GuardianCore
import StoreKit

// MARK: - 订阅能力协议层（Task 28 重写：spec §5.5 全链路；实现见 StoreKitPayService.swift）
// 旧参考实现（V1 验单/挽留/终身）已删；协议三态字段必须声明为协议要求（不能只写 extension——
// 只写 extension 时对 `any PayService` 静态派发，具体实现里的真值永远读不到，0918 定案沿用）。

/// 支付错误（购买流程对 UI 的可读反馈）
public enum PayError: LocalizedError {
    /// 商品信息未加载（StoreKit 未返回该 productID：沙盒/模拟器无 .storekit 配置或网络问题）
    case productNotFound
    /// 用户在系统支付框点了「取消」。不是失败——订阅页走「已取消支付」提示，不走报错
    case userCancelled
    public var errorDescription: String? {
        switch self {
        case .productNotFound: return "商品信息未加载，请检查网络后重试"
        case .userCancelled: return "支付未完成，请重试"
        }
    }
}

public extension Error {
    /// 是否为用户在系统支付框主动取消
    var isUserPurchaseCancel: Bool {
        (self as? PayError) == .userCancelled
    }

    /// 购买失败对用户展示的文案（参考工程口径：StoreKitError.unknown 的英文
    /// localizedDescription 不透给用户，统一映射中文可重试文案；原始错误只进日志）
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
        return "购买未完成，请稍后重试"
    }

    /// 是否值得自动重试一次的瞬时故障（unknown/network/system 多为环境抖动，
    /// 审核沙盒环境尤为常见）；userCancelled/商品未配置等重试无意义。
    /// （Step 12b 的 `performPurchase` 消费；计划 Step 9 清单漏列，按参考工程同名单移植。）
    var isTransientPurchaseFailure: Bool {
        guard let skError = self as? StoreKitError else { return false }
        switch skError {
        case .unknown, .networkError, .systemError: return true
        default: return false
        }
    }
}

/// 订阅页可购商品快照（StoreKit `Product` 的值拷贝；订阅页渲染与 PaywallPlanPresenter 用）
public struct PaywallProductInfo: Equatable, Identifiable {
    public let id: String
    public let displayName: String
    /// 中国店面的 StoreKit 展示价（如 "¥18.00"）；未加载/非中国店面 → nil（回退 spec 配置价）
    public let displayPrice: String?
    /// 首期优惠展示价（如 "¥15.80"）；无推介/非中国店面 → nil
    public let introDisplayPrice: String?

    public init(id: String, displayName: String, displayPrice: String?, introDisplayPrice: String?) {
        self.id = id
        self.displayName = displayName
        self.displayPrice = displayPrice
        self.introDisplayPrice = introDisplayPrice
    }
}

/// 订阅能力协议（完整要求见 `-d.md` 的 Produces 声明，此处与它逐字一致）
@MainActor
public protocol PayService: AnyObject, ObservableObject {
    var isSubscribed: Bool { get }
    var hasSubscriptionHistory: Bool { get }
    var isEntitlementReady: Bool { get }
    var productsLoading: Bool { get }
    var productsLoadFailed: Bool { get }
    var purchaseInProgress: Bool { get }
    var isEligibleForIntroOffer: Bool { get }
    var loadedProducts: [PaywallProductInfo] { get }
    var currentProductID: String? { get }
    func product(id: String) -> PaywallProductInfo?
    func loadProducts() async
    @discardableResult
    func purchase(_ productID: String) async throws -> Bool
    @discardableResult
    func restore() async throws -> Bool
    func refreshEntitlement() async
    func handleUnfinishedTransactions() async
    /// 9020 自愈（R-46-1）的静默补报：本机有有效订阅时向服务端补报一次权益
    /// （storeRestore 口径，不调 AppStore.sync()）。返回是否确有订单上报
    /// （未订阅/无订单/上报失败 = false，调用方据此决定是否重试原请求）。
    /// 默认实现见下方协议扩展（Null / 测试替身无需实现）。
    func reportEntitlementQuietly() async -> Bool
}

/// 协议要求（声明在上面的 protocol 体内）的默认实现：无补报动作。
/// 注意：方法本体在协议扩展里但**要求在协议体内声明**——只写 extension 时对
/// `any PayService` 静态派发，具体实现里的真值读不到（本文件头注释同口径）。
public extension PayService {
    func reportEntitlementQuietly() async -> Bool { false }
}

/// 空实现：权益恒未订阅（装配层只在「订阅功能整体不可用」的兜底分支使用）
@MainActor
public final class NullPayService: ObservableObject, PayService {
    public init() {}
    public var isSubscribed: Bool { false }
    public var hasSubscriptionHistory: Bool { false }
    public var isEntitlementReady: Bool { true }
    public var productsLoading: Bool { false }
    public var productsLoadFailed: Bool { false }
    public var purchaseInProgress: Bool { false }
    public var isEligibleForIntroOffer: Bool { true }
    public var loadedProducts: [PaywallProductInfo] { [] }
    public var currentProductID: String? { nil }
    public func product(id: String) -> PaywallProductInfo? { nil }
    public func loadProducts() async {}
    public func purchase(_ productID: String) async throws -> Bool { false }
    public func restore() async throws -> Bool { false }
    public func refreshEntitlement() async {}
    public func handleUnfinishedTransactions() async {}
}

#if DEBUG
/// UI 测试桩（`--ui-test` 下由壳层 AppContainer 装配——UI 测试不得构造 StoreKitPayService，
/// 它会启动 Transaction.updates 监听与商品加载）。purchase 行为：`purchaseError` 优先抛出；
/// 否则 `purchaseResult` true=成功 / false=未到账 / nil=抛 userCancelled。
@MainActor
public final class FakePayService: ObservableObject, PayService {
    public var purchaseResult: Bool?
    public var purchaseError: Error?
    public private(set) var isSubscribed: Bool
    public private(set) var hasSubscriptionHistory: Bool
    public private(set) var purchaseCalls: [String] = []
    public private(set) var refreshCalls = 0

    /// 三态默认值读环境变量 `ZAIZHE_UI_PAY_STATE`（subscribed | expired | 其它=未订阅，
    /// 与壳层桩后端 UITestSupport 同源，见 `-c17.md` Step 3a）；显式实参优先于环境变量。
    public init(isSubscribed: Bool? = nil, hasSubscriptionHistory: Bool? = nil) {
        switch ProcessInfo.processInfo.environment["ZAIZHE_UI_PAY_STATE"] {
        case "subscribed":
            self.isSubscribed = isSubscribed ?? true
            self.hasSubscriptionHistory = hasSubscriptionHistory ?? true
        case "expired":
            self.isSubscribed = isSubscribed ?? false
            self.hasSubscriptionHistory = hasSubscriptionHistory ?? true
        default:
            self.isSubscribed = isSubscribed ?? false
            self.hasSubscriptionHistory = hasSubscriptionHistory ?? false
        }
    }

    public var isEntitlementReady: Bool { true }
    public var productsLoading: Bool { false }
    public var productsLoadFailed: Bool { false }
    public var purchaseInProgress: Bool { false }
    public var isEligibleForIntroOffer: Bool { true }
    public var loadedProducts: [PaywallProductInfo] { [] }
    public var currentProductID: String? { nil }
    public func product(id: String) -> PaywallProductInfo? { nil }
    public func loadProducts() async {}
    @discardableResult
    public func purchase(_ productID: String) async throws -> Bool {
        purchaseCalls.append(productID)
        if let purchaseError { throw purchaseError }
        if let purchaseResult { return purchaseResult }
        throw PayError.userCancelled
    }
    @discardableResult
    public func restore() async throws -> Bool { isSubscribed }
    public func refreshEntitlement() async { refreshCalls += 1 }
    public func handleUnfinishedTransactions() async {}
}
#endif

// MARK: - 权益读取面（契约 §9：启动流程与锁态只依赖 EntitlementReading）

/// 包装任意 PayService，向锁态/启动流程提供三态与就绪信号。
/// 监听 wrapped 的 objectWillChange——权益异步到账会驱动 UI 刷新（参考工程实测教训沿用）。
@MainActor
public final class EntitlementStore: ObservableObject, EntitlementReading {
    // 本文件 import StoreKit；iOS 18.4 SDK 起.StoreKit 也有同名 typealias
    //（Product.SubscriptionInfo.Status）——裸名歧义，限定 GuardianCore。
    @Published public private(set) var status: GuardianCore.SubscriptionStatus = .unsubscribed
    @Published public private(set) var isReady = false
    private let pay: any PayService
    private var cancellable: AnyCancellable?

    public init(pay: any PayService) {
        self.pay = pay
        // any PayService 的 objectWillChange 是 Self.ObjectWillChangePublisher（关联类型），
        // 存在类型上不能直接 sink（编译器要求关联类型与 ObservableObjectPublisher 严格相等）。
        // 经泛型打开存在类型订阅（三个实现都是 ObservableObject 类），
        // 权益异步到账仍驱动 UI 刷新（参考工程实测教训沿用）。
        cancellable = Self.sinkWillChange(of: pay) { [weak self] in
            // R-iOS-34：objectWillChange 是 willSet 信号——此刻 sync() 读到的是旧值
            //（值要等下一次变更才对上；过期用户 isReady 恒滞后 → 冷启动必超时）。
            // 推到下一轮主 runloop 再同步，读到已生效的新值。init/refresh() 里的直接
            // sync() 不受影响（那两处读的就是当前值）。
            Task { @MainActor [weak self] in
                self?.sync()
            }
        }
        sync()
    }

    /// 刷新权益（9020 复核、启动补查的入口）
    public func refresh() async {
        await pay.refreshEntitlement()
        sync()
    }

    private func sync() {
        status = SubscriptionStatusResolver.resolve(
            hasValidTransaction: pay.isSubscribed,
            hasSubscriptionHistory: pay.hasSubscriptionHistory)
        isReady = pay.isEntitlementReady
    }

    /// 泛型打开 `any PayService` 的 ObservableObject 存在性，订阅其 objectWillChange。
    private static func sinkWillChange(of object: some ObservableObject,
                                       handler: @escaping () -> Void) -> AnyCancellable {
        object.objectWillChange.sink { _ in handler() }
    }
}

// MARK: - 权益刷新面（修复轮 F1：9020 复核需要「刷新返回即读到新值」）

/// EntitlementReading 的细化：加主动刷新，且 `refresh()` 返回时同步已完成。
/// 与裸 `any PayService.refreshEntitlement()` 的区别：后者只写 @Published，
/// EntitlementStore 经 `Task { @MainActor }` **入队** sync——同 actor 的 async 返回
/// 不重新排队，调用方随后（catch 里）读 status 读到的仍是刷新前的旧值。
/// `EntitlementStore.refresh()` 在 await 刷新后**内联** sync()，返回即新值。
@MainActor
public protocol EntitlementRefreshing: EntitlementReading {
    /// 刷新权益；返回即完成同步（此刻读 status 就是刷新后的值）
    func refresh() async
    /// 9020 自愈（R-46-1）的补报入口：本机有有效订阅时向服务端静默补报一次权益
    /// （storeRestore 口径，不调 AppStore.sync()）。返回是否确有订单上报
    /// （未订阅/无订单/上报失败 = false）。要求在协议体内声明 + 下方扩展给默认实现，
    /// 既有 Null / 测试替身无需改动。
    func reportEntitlementIfSubscribed() async -> Bool
}

public extension EntitlementRefreshing {
    /// 默认空实现：无 StoreKit 实现的替身 / Null 不产生补报动作。
    func reportEntitlementIfSubscribed() async -> Bool { false }
}

extension EntitlementStore: EntitlementRefreshing {
    /// R-46-1：本机权益为已订阅时经 PayService 静默补报（storeRestore 口径）。
    /// 未订阅 / 无订单 / 上报失败都返回 false——服务端状态未变，调用方不重试。
    public func reportEntitlementIfSubscribed() async -> Bool {
        guard status == .subscribed else { return false }
        return await pay.reportEntitlementQuietly()
    }
}
