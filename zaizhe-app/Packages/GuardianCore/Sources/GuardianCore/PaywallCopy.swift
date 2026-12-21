import Foundation

// MARK: - 订阅页套餐文案与价格格式化（spec §5.5 尾段 + 原型 pay.html；Task 28）

/// 套餐价格配置（值来自 spec.json `monetization`；壳层 AppSpec 解码后组装传入）。
/// StoreKit 商品加载失败/非中国店面时的展示兜底。
public struct PaywallPlanConfig: Equatable {
    /// 周卡 ASC 商品 id（StoreKit displayPrice 的兜底来源）
    public let weeklyProductID: String
    /// 周卡续费价（元）
    public let weeklyRenewPrice: Double
    /// 周卡首期优惠价（元，首周）
    public let weeklyIntroPrice: Double
    /// 年卡 ASC 商品 id
    public let yearlyProductID: String
    /// 年卡续费价（元）
    public let yearlyRenewPrice: Double

    public init(weeklyProductID: String, weeklyRenewPrice: Double, weeklyIntroPrice: Double,
                yearlyProductID: String, yearlyRenewPrice: Double) {
        self.weeklyProductID = weeklyProductID
        self.weeklyRenewPrice = weeklyRenewPrice
        self.weeklyIntroPrice = weeklyIntroPrice
        self.yearlyProductID = yearlyProductID
        self.yearlyRenewPrice = yearlyRenewPrice
    }
}

/// 套餐档位（原型 pay.html 的两张 radio 卡：`value="week"` / `value="year"`）
public enum PaywallPlan: String, CaseIterable, Equatable {
    case week
    case year

    /// 卡片套餐名（pay.html `plan-name`）
    public var name: String {
        switch self {
        case .week: return "周会员"
        case .year: return "年会员"
        }
    }

    /// 该档的 ASC 商品 id
    public func productID(in config: PaywallPlanConfig) -> String {
        switch self {
        case .week: return config.weeklyProductID
        case .year: return config.yearlyProductID
        }
    }
}

/// 一张套餐卡的展示产物（PaywallView 直接绑定渲染）
public struct PaywallPlanDisplay: Equatable {
    public let plan: PaywallPlan
    /// 套餐名（「周会员」/「年会员」）
    public let name: String
    /// 货币符号（pay.html `price .currency`）
    public let currency: String
    /// 金额文本（pay.html price 主数字，去尾零；如 "18" / "138"）
    public let priceText: String
    /// 计费周期后缀（pay.html `.period`，前导空格保留：`" / 周"` / `" / 年"`）
    public let periodText: String
    /// 卡片备注行（pay.html `.note`；周卡=「首周优惠¥15.8/ 周」，年卡=「折合 ¥11.5 / 月」）
    public let noteText: String
    /// 推荐角标（pay.html `.featured`；仅年卡 true，文案「推荐」由 PaywallView 写死）
    public let isRecommended: Bool
    /// 订阅按钮文案（pay.html `updateCtaCopy`）
    public let ctaText: String
}

/// 套餐文案与价格格式化纯函数（文案逐字 pay.html；价格优先 StoreKit displayPrice，
/// 缺商品/解析失败回退 spec 配置价——PaywallViewModel 每次渲染时调用）
public enum PaywallPlanPresenter {
    /// 默认选中（pay.html 年卡 radio `checked`）
    public static let defaultPlan: PaywallPlan = .year

    // MARK: 价格文本

    /// StoreKit displayPrice（如 "¥18.00" / "US$ 1.99"）→ 纯金额文本。
    /// 取数字与小数点（丢弃货币符号/千分位逗号/空格），再去小数尾零（"18.00"→"18"，"15.80"→"15.8"）。
    /// 无数字时返回 nil（调用方回退 spec 配置价）。
    public static func amountText(fromDisplayPrice displayPrice: String?) -> String? {
        guard let displayPrice, !displayPrice.isEmpty else { return nil }
        var digits = ""
        var dotSeen = false
        for ch in displayPrice {
            if ch.isNumber {
                digits.append(ch)
            } else if ch == ".", !dotSeen {
                dotSeen = true
                digits.append(ch)
            }
        }
        while digits.hasSuffix("0") { digits.removeLast() }
        if digits.hasSuffix(".") { digits.removeLast() }
        return digits.isEmpty ? nil : digits
    }

    /// Double 价格 → 展示文本（去尾零；18 → "18"，15.8 → "15.8"，11.5 → "11.5"）
    public static func amountText(from value: Double) -> String {
        amountText(fromDisplayPrice: String(value)) ?? String(value)
    }

    /// 卡片主价格：优先 StoreKit 展示价，缺商品/解析失败回退 spec 配置价
    /// （参考工程同口径：非中国店面 displayPrice 是外币，回退配置价统一显示 ¥）
    public static func priceText(storeDisplayPrice: String?, fallback: Double) -> String {
        amountText(fromDisplayPrice: storeDisplayPrice) ?? amountText(from: fallback)
    }

    /// 年卡「折合 ¥x / 月」的月均价文本（yearlyPrice / 12，一位小数去尾零）
    public static func monthlyText(yearlyPrice: Double) -> String {
        amountText(from: (yearlyPrice / 12 * 10).rounded() / 10)
    }

    // MARK: 套餐卡展示

    /// 组装一张套餐卡的展示产物。
    /// - Parameters:
    ///   - storeDisplayPrice: 该商品 StoreKit `displayPrice`（未加载/非中国店面传 nil）
    ///   - storeIntroPrice: 该商品 StoreKit `subscription.introductoryOffer.displayPrice`
    ///   - introEligible: StoreKit `isEligibleForIntroOffer`（订阅组级；false=用过首期价，
    ///     周卡必须按续费价展示——首期价对无资格用户不成立，实扣≠展示即误导）
    public static func display(for plan: PaywallPlan, config: PaywallPlanConfig,
                               storeDisplayPrice: String?, storeIntroPrice: String?,
                               introEligible: Bool) -> PaywallPlanDisplay {
        switch plan {
        case .week:
            let price = priceText(storeDisplayPrice: storeDisplayPrice, fallback: config.weeklyRenewPrice)
            let intro = amountText(fromDisplayPrice: storeIntroPrice) ?? amountText(from: config.weeklyIntroPrice)
            if introEligible {
                return PaywallPlanDisplay(
                    plan: plan, name: plan.name, currency: "¥", priceText: price,
                    periodText: " / 周", noteText: "首周优惠¥\(intro)/ 周",
                    isRecommended: false, ctaText: "首周特惠订阅 · ¥\(intro)")
            }
            // 无首购资格（自拟文案，任务报告列出）：卡片备注与按钮都按续费价口径
            return PaywallPlanDisplay(
                plan: plan, name: plan.name, currency: "¥", priceText: price,
                periodText: " / 周", noteText: "¥\(price) / 周，到期自动续费",
                isRecommended: false, ctaText: "立即订阅 · ¥\(price) / 周")
        case .year:
            let price = priceText(storeDisplayPrice: storeDisplayPrice, fallback: config.yearlyRenewPrice)
            return PaywallPlanDisplay(
                plan: plan, name: plan.name, currency: "¥", priceText: price,
                periodText: " / 年", noteText: "折合 ¥\(monthlyText(yearlyPrice: config.yearlyRenewPrice)) / 月",
                isRecommended: true, ctaText: "立即订阅 · ¥\(price) / 年")
        }
    }

    // MARK: 订阅页其余固定文案（pay.html 逐字；集中一处供 PaywallView / 测试引用）

    /// 页面标题（pay.html `#pay-title`）
    public static let title = "守护家庭，安心常伴"
    /// 协议行固定文字（pay.html `.terms`；链接名由 PaywallView 拆分渲染）
    public static let agreedPrefix = "已阅读并同意"
    /// 未勾选协议点订阅：卡片抖动 + 轻提示（pay.html `next.onclick`）
    public static let needAgreementToast = "请先阅读并勾选《隐私政策》及《用户协议》"
    /// 隐私政策链接名 / 用户协议链接名（pay.html `data-legal`）
    public static let privacyTitle = "隐私政策"
    public static let termsTitle = "用户协议"
    /// 恢复购买按钮常态文案（pay.html `#restore`）
    public static let restoreButtonTitle = "恢复购买"
    /// 恢复购买进行中文案（pay.html 点击后 `btn.textContent='校验中…'`）
    public static let restoreInProgressTitle = "校验中…"
    /// 购买进行中按钮文案（pay.html `next.onclick`）
    public static let purchaseInProgressTitle = "正在连接 App Store…"
    // 购买成功不在订阅页内提示：路由在订阅页关闭后给通用提示「订阅成功，已解锁全部守护区块」
    //（Task 26），各入口专属文案经 PostPaywallAction.toast（Task 23）——订阅页不自带成功 toast。
    /// 用户取消支付轻提示（pay.html 模拟取消分支「已取消支付，保留当前套餐」）
    public static let purchaseCancelledToast = "已取消支付，保留当前套餐"
    /// 支付失败弹层标题（pay.html `executeFailure`；原型在审核稿形态下的专用标题字样属
    /// 审核稿不实现，真实产物即失败口径）
    public static let purchaseFailureTitle = "支付未完成"
    /// 支付失败弹层正文（换行保留原型 `\n` 分行）
    public static let purchaseFailureBody = "Apple ID 扣款失败或网络超时。\n当前仍停留在订阅页，套餐选择已保留。"
    /// 支付失败弹层按钮（pay.html：返回套餐页 secondary / 重新尝试 primary）
    public static let purchaseFailureDismissTitle = "返回套餐页"
    public static let purchaseFailureRetryTitle = "重新尝试"
    /// 恢复成功弹层标题（pay.html `#restore` 成功分支）
    public static let restoreSuccessTitle = "已恢复购买"
    /// 恢复成功弹层正文前缀（后拼套餐名；原型「检测到有效订阅记录（年会员），已为您恢复全部家庭守护权益。」）
    public static func restoreSuccessBody(planName: String) -> String {
        "检测到有效订阅记录（\(planName)），已为您恢复全部家庭守护权益。"
    }
    /// 恢复成功弹层按钮
    public static let restoreSuccessButtonTitle = "立即返回使用"
    /// 恢复失败弹层标题（pay.html `#restore` 无记录分支）
    public static let restoreEmptyTitle = "未检测到有效会员记录"
    /// 恢复失败弹层正文（原型括号里的「可在右侧审核控制台…」为审核稿引导语，不实现）
    public static let restoreEmptyBody = "当前 Apple ID 下暂无可恢复的家庭守护会员订阅记录。"
    /// 恢复失败弹层按钮（pay.html `info` 的「知道了」）
    public static let restoreEmptyButtonTitle = "知道了"
    /// 恢复购买过程抛错（AppStore.sync/网络失败）的轻提示（自拟，任务报告列出）
    public static let restoreFailureToast = "恢复失败，请稍后重试"
}
