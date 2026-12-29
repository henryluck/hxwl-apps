import Capabilities
import Foundation

// MARK: - 订阅页套餐文案（多策略商品映射 A/B/C/D 渲染逻辑）
//
// 参考实现：《多策略商品映射-跨App移植参考.md》。纯逻辑零 UI 依赖，可单测。
//
// 三级兜底：服务端 copy（逐字段）→ 内置模板插值 → 全局配置价（现状 B 文案）。
// 价格来源优先级：StoreKit 实价 → 套餐 spec 配置价 → 全局配置价。

/// 周套餐展示数据（AppSpec.WeeklyPlan 的展示投影）。
public struct WeeklyPlanDisplay {
    public let planKey: String          // "A"|"B"|"C"|"D"
    public let productID: String
    public let intro: Double            // 0 = 试用型
    public let renew: Double
    public let trialDays: Int           // 试用型天数（非试用为 0）

    public init(planKey: String, productID: String, intro: Double, renew: Double, trialDays: Int = 0) {
        self.planKey = planKey
        self.productID = productID
        self.intro = intro
        self.renew = renew
        self.trialDays = trialDays
    }

    public var isTrial: Bool { intro == 0 && trialDays > 0 }
}

/// 周卡渲染文案（订阅页解析结果）。
public struct PaywallPlanCopy: Equatable {
    public let title: String            // 卡标题：「新人优惠首周」/「周会员」
    public let subtitle: String         // 卡说明：「之后¥58/周，自动续费」
    public let price: String            // 价格大字：「¥5.8」/「¥58」
    public let tag: String?             // 角标（nil = 不显示）
}

public enum PaywallPlanCopyResolver {

    /// 金额 → 展示串（去尾零）："5.8"→"5.8"、"58"→"58"、"0"→"0"。
    public static func yuan(_ value: Double) -> String {
        String(format: "%g", value)
    }

    /// StoreKit 价格串 → 展示串：去货币符号、去尾零（"¥58.00"→"58"、"¥5.80"→"5.8"）。
    /// 订阅页价格大字 / 卡标题 / 续费副标题统一走这里，避免页面出现「¥58.00」。
    public static func priceDigits(_ raw: String?) -> String? {
        guard let raw, !isZeroPrice(raw) else { return nil }
        var amount = raw.replacingOccurrences(of: "¥", with: "")
            .replacingOccurrences(of: "￥", with: "")
            .trimmingCharacters(in: .whitespaces)
        if amount.contains(".") {
            while amount.hasSuffix("0") { amount.removeLast() }
            if amount.hasSuffix(".") { amount.removeLast() }
        }
        return amount.isEmpty ? nil : amount
    }

    /// 价格展示串加货币符号（已带符号的原样返回）
    public static func withYuan(_ digits: String) -> String {
        digits.hasPrefix("¥") || digits.hasPrefix("￥") ? digits : "¥\(digits)"
    }

    /// StoreKit 零价/无效价判定。
    /// 免费试用商品的 introductoryOffer 会给出 "¥0.00"，商品未就绪或非中国店面也可能给出
    /// 外币串/空串；这些价格若直接进「首周 X」文案就会显示「首周 0.00」。
    /// 统一视为不可用价，交给配置价兜底（免费试用语义由 trialDays 文案表达，不靠 0 价）。
    public static func isZeroPrice(_ raw: String?) -> Bool {
        guard let raw else { return true }
        let digits = raw.replacingOccurrences(of: "¥", with: "")
            .replacingOccurrences(of: "￥", with: "")
            .trimmingCharacters(in: .whitespaces)
        guard let value = Double(digits), value > 0 else { return true }
        return false
    }

    /// 解析周卡文案（三级兜底 + 冻结语义共用）。
    ///
    /// - Parameters:
    ///   - plan: 展示中的套餐（分流模式传决策套餐；未分流传 nil）
    ///   - serverCopy: 服务端下发文案（可 nil）
    ///   - eligible: 首期资格（无资格用户周卡形态是客户端硬口径，不吃服务端文案）
    ///   - storeKitIntro / storeKitRenew: StoreKit 实价（可 nil，如非中国店面）
    ///   - fallbackIntro / fallbackRenew: 全局配置价（现状口径）
    public static func resolve(plan: WeeklyPlanDisplay?,
                               serverCopy: TianxuPaywallCopy?,
                               eligible: Bool,
                               storeKitIntro: String?,
                               storeKitRenew: String?,
                               fallbackIntro: String,
                               fallbackRenew: String) -> PaywallPlanCopy {
        // 零价（免费试用 intro ¥0.00 / 商品未就绪 / 外币串）一律不当作可用价
        // 【2026-12-29】可用价同时去尾零（StoreKit「¥58.00」→「¥58」），页面不出现 .00
        let skIntro = isZeroPrice(storeKitIntro) ? nil : storeKitIntro.flatMap(priceDigits).map(withYuan)
        let skRenew = isZeroPrice(storeKitRenew) ? nil : storeKitRenew.flatMap(priceDigits).map(withYuan)

        // 无资格（曾订阅）：客户端硬口径，统一「周会员」形态，不吃服务端 cardTitle/cardDesc
        guard eligible else {
            let renew = skRenew ?? (plan.map { "¥\(yuan($0.renew))" } ?? fallbackRenew)
            return PaywallPlanCopy(title: "周会员",
                                   subtitle: "每周自动续费，可随时取消",
                                   price: renew,
                                   tag: nil)
        }

        // 价格：StoreKit 实价 → 套餐配置价 → 全局配置价
        let introText: String
        let renewText: String
        if let plan {
            introText = skIntro ?? (plan.isTrial ? "¥0" : "¥\(yuan(plan.intro))")
            renewText = skRenew ?? "¥\(yuan(plan.renew))"
        } else {
            introText = skIntro ?? fallbackIntro
            renewText = skRenew ?? fallbackRenew
        }
        let isTrial = plan?.isTrial ?? false
        let trialDays = plan?.trialDays ?? 0

        // 一级：服务端 copy 逐字段兜底（tag 特殊：服务端 copy 在场时空 tag = 明确不显示）
        // 【2026-12-29 用户反馈】卡标题不再透传服务端 cardTitle：角标已写「新人优惠」，
        // 标题再写「新人优惠首周」即重复，统一用内置「首周优惠」（服务端文案只管
        // 副标题与价格行）。价格大字统一走 priceDigits 规整（去 ¥58.00 的尾零）。
        if let s = serverCopy {
            let subtitle = s.card_desc?.isEmpty == false ? s.card_desc! : defaultSubtitle(renewText: renewText)
            let price = s.launch_price_line?.isEmpty == false ? s.launch_price_line! : defaultPrice(isTrial: isTrial, trialDays: trialDays, intro: introText, renewText: renewText)
            let tag: String? = s.tag?.isEmpty == false ? s.tag! : nil   // 空 tag = 明确不显示
            return PaywallPlanCopy(title: defaultTitle(isTrial: isTrial, trialDays: trialDays, intro: introText),
                                   subtitle: subtitle,
                                   price: normalizedPrice(price, isTrial: isTrial),
                                   tag: tag)
        }

        // 二级：内置模板插值
        return PaywallPlanCopy(title: defaultTitle(isTrial: isTrial, trialDays: trialDays, intro: introText),
                               subtitle: defaultSubtitle(renewText: renewText),
                               price: defaultPrice(isTrial: isTrial, trialDays: trialDays, intro: introText, renewText: renewText),
                               tag: defaultTag(isTrial: isTrial))
    }

    // MARK: - 内置模板

    /// 价格大字规整：非试用套餐若串里含「¥数字」，统一成「¥<去尾零数字>」。
    /// 服务端 launchPriceLine 形如「新人优惠首周¥5.8，之后¥58/周」——价格大字位置只应
    /// 显示金额，取首期金额去尾零加货币符号（「¥5.8」）。
    static func normalizedPrice(_ raw: String, isTrial: Bool) -> String {
        guard !isTrial else { return raw }
        // 取首个「¥/￥ + 数字」段作为首期价
        if let r = raw.range(of: "[¥￥]?[0-9]+(\\.[0-9]+)?", options: .regularExpression) {
            let digits = priceDigits(String(raw[r]))
            if let digits { return withYuan(digits) }
        }
        return raw
    }

    /// 【R-075-04】对齐 v0.34 确认图：周卡标题「首周优惠」（试用套餐仍为「新人0元试用」）
    static func defaultTitle(isTrial: Bool, trialDays: Int, intro: String) -> String {
        isTrial ? "新人0元试用" : "首周优惠"
    }

    /// 「之后 ¥58/周，自动续费」（原型同款空格）
    static func defaultSubtitle(renewText: String) -> String {
        "之后 \(renewText)/周，自动续费"
    }

    /// 【2026-12-05 用户反馈】价格大字对齐：「¥5.8」——去「首周」前缀、加货币符号
    /// （标题「首周优惠」已含首周语义）；试用套餐仍显示试用天数文案
    static func defaultPrice(isTrial: Bool, trialDays: Int, intro: String, renewText: String) -> String {
        let digits = intro.replacingOccurrences(of: "¥", with: "").replacingOccurrences(of: "￥", with: "")
        return isTrial ? "免费试用\(trialDays)天" : "¥\(digits)"
    }

    static func defaultTag(isTrial: Bool) -> String? {
        isTrial ? "新人0元" : "新人优惠"
    }

    // MARK: - 冻结语义（终审 I-1：已渲染页面不热切换）

    /// 生效决策：冻结已施加后只认冻结值——冻结值为 nil（超时按兜底渲染）也不得被
    /// 晚到的活决策穿透，否则价格当着用户面 B→D 跳变。下一次展示（视图重建）才用新决策。
    public static func effectiveDecision(frozen: StrategyDecision?,
                                         freezeApplied: Bool,
                                         live: StrategyDecision?) -> StrategyDecision? {
        freezeApplied ? frozen : (live ?? frozen)
    }

    /// 【D1·1117 复盘移植】兜底→真实单向升级判定：I-1 红线只放开这一向。
    /// 冻结值是 nil 或兜底（= 展示的 B 只是「决策缺席」而非真实决策）且晚到的是
    /// 真实决策（isFallback == false）→ 放行升级（如 5.8 → 0 元试用，与广告锚点一致）。
    /// 真实→真实仍禁止（I-1：价格不得在两个真实决策间热切换）。
    public static func shouldUpgradeFrozenDecision(frozen: StrategyDecision?,
                                                   incoming: StrategyDecision?) -> Bool {
        guard let incoming, !incoming.isFallback else { return false }
        guard let frozen else { return true }              // 冻结 nil（超时兜底渲染）→ 可升
        return frozen.isFallback                            // 冻结兜底 → 可升；冻结真实 → 禁止
    }
}
