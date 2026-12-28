import Foundation

// MARK: - 订阅页套餐文案与价格格式化（spec §5.5 尾段 + 原型 pay.html；Task 28）
// 2026-12-28 产品裁定：终身买断下架，改为「周会员 / 年会员」双自动续期订阅（原型 6a89754f）。

/// 套餐价格配置（值来自 spec.json `monetization`；壳层 AppSpec 解码后组装传入）。
/// 订阅页价格**固定**取这里（人民币写死），不读 StoreKit displayPrice。
public struct PaywallPlanConfig: Equatable {
    /// 周卡 ASC 商品 id（自动续期订阅，首周优惠）
    public let weeklyProductID: String
    /// 周卡续费价（元）
    public let weeklyRenewPrice: Double
    /// 周卡首期优惠价（元，首周）
    public let weeklyIntroPrice: Double
    /// 年会员 ASC 商品 id（自动续期订阅，与周卡同一订阅组）
    public let yearlyProductID: String
    /// 年会员年价（元）
    public let yearlyPrice: Double

    public init(weeklyProductID: String, weeklyRenewPrice: Double, weeklyIntroPrice: Double,
                yearlyProductID: String, yearlyPrice: Double) {
        self.weeklyProductID = weeklyProductID
        self.weeklyRenewPrice = weeklyRenewPrice
        self.weeklyIntroPrice = weeklyIntroPrice
        self.yearlyProductID = yearlyProductID
        self.yearlyPrice = yearlyPrice
    }
}

/// 套餐档位（两张 radio 卡：周会员 / 年会员，均为自动续期订阅）
public enum PaywallPlan: String, CaseIterable, Equatable {
    case week
    case yearly

    /// 卡片套餐名
    public var name: String {
        switch self {
        case .week: return "周会员"
        case .yearly: return "年会员"
        }
    }

    /// 该档的 ASC 商品 id
    public func productID(in config: PaywallPlanConfig) -> String {
        switch self {
        case .week: return config.weeklyProductID
        case .yearly: return config.yearlyProductID
        }
    }
}

/// 一张套餐卡的展示产物（PaywallView 直接绑定渲染）
public struct PaywallPlanDisplay: Equatable {
    public let plan: PaywallPlan
    /// 套餐名（「周会员」/「年会员」）
    public let name: String
    /// 右上角角标（周卡有首周资格时「首周优惠」；年卡恒「年付更省」；周卡无资格时 nil）
    public let badgeText: String?
    /// 货币符号
    public let currency: String
    /// 金额文本（主数字，去尾零；如 "48" / "138"）
    public let priceText: String
    /// 计费周期后缀（`" / 周"` / `" / 年"`）
    public let periodText: String
    /// 价格下方副标题（周卡有资格「次周起 ¥48 / 周」；周卡无资格「按周订阅，灵活安排」；年卡「折合每月仅 ¥11.5」）
    public let subtitleText: String
    /// 卡片下方居中的续订说明（随选中套餐变化；见 `renewalNote(for:)`）
    public let renewalNote: String
    /// 订阅按钮文案（原型三种态均为「继续」）
    public let ctaText: String
}

/// 套餐文案与价格格式化纯函数（价格固定取 spec 配置价，不读 StoreKit——
/// PaywallViewModel 每次渲染时调用）
public enum PaywallPlanPresenter {
    /// 默认选中（原型 6a89754f：「年会员｜默认选中」）
    public static let defaultPlan: PaywallPlan = .yearly

    /// CTA 按钮文案（原型三态统一「继续」，与 pay.html 一致）
    public static let ctaContinue = "继续"

    // MARK: 价格文本

    /// StoreKit displayPrice（如 "¥18.00" / "US$ 1.99"）→ 纯金额文本。
    /// 取数字与小数点（丢弃货币符号/千分位逗号/空格），再去小数尾零（"48.00"→"48"，"8.00"→"8"）。
    /// 无数字时返回 nil。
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

    /// Double 价格 → 展示文本（去尾零；48 → "48"，8 → "8"，138 → "138"）
    public static func amountText(from value: Double) -> String {
        amountText(fromDisplayPrice: String(value)) ?? String(value)
    }

    /// 年价折合月价（元，保留 1 位小数；138 → "11.5"）
    public static func monthlyEquivalent(ofYearly yearly: Double) -> String {
        let m = (yearly / 12 * 10).rounded() / 10
        return amountText(from: m)
    }

    // MARK: 套餐卡展示

    /// 组装一张套餐卡的展示产物（价格全部来自 `config`，不读 StoreKit）。
    /// - Parameters:
    ///   - introEligible: StoreKit `isEligibleForIntroOffer`（订阅组级；false=用过首期价，
    ///     周卡必须按续费价展示——首期价对无资格用户不成立，实扣≠展示即误导）
    public static func display(for plan: PaywallPlan, config: PaywallPlanConfig,
                               introEligible: Bool) -> PaywallPlanDisplay {
        let renew = amountText(from: config.weeklyRenewPrice)
        switch plan {
        case .week:
            if introEligible {
                // 新人态（原型右上）：主价 = 首周价，角标「首周优惠」
                let intro = amountText(from: config.weeklyIntroPrice)
                return PaywallPlanDisplay(
                    plan: plan, name: plan.name, badgeText: "首周优惠", currency: "¥", priceText: intro,
                    periodText: "", subtitleText: "次周起 ¥\(renew) / 周",
                    renewalNote: "新人优惠首周¥\(intro)，次周起¥\(renew)/周，可随时取消",
                    ctaText: ctaContinue)
            }
            // 标准价（原型右下）：主价 = 续费价带周期，无角标
            return PaywallPlanDisplay(
                plan: plan, name: plan.name, badgeText: nil, currency: "¥", priceText: renew,
                periodText: " / 周", subtitleText: "按周订阅，灵活安排",
                renewalNote: "每周自动续订 ¥\(renew)，可随时取消",
                ctaText: ctaContinue)
        case .yearly:
            let price = amountText(from: config.yearlyPrice)
            return PaywallPlanDisplay(
                plan: plan, name: plan.name, badgeText: "年付更省", currency: "¥", priceText: price,
                periodText: " / 年", subtitleText: "折合每月仅 ¥\(monthlyEquivalent(ofYearly: config.yearlyPrice))",
                renewalNote: "每年一次性支付 ¥\(price)，自动续订，可随时取消",
                ctaText: ctaContinue)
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
    /// 恢复成功弹层正文前缀（后拼套餐名；「终身会员」同样适用，故用「会员记录」）
    public static func restoreSuccessBody(planName: String) -> String {
        "检测到有效会员记录（\(planName)），已为您恢复全部家庭守护权益。"
    }
    /// 恢复成功弹层按钮
    public static let restoreSuccessButtonTitle = "立即返回使用"
    /// 恢复失败弹层标题（pay.html `#restore` 无记录分支）
    public static let restoreEmptyTitle = "未检测到有效会员记录"
    /// 恢复失败弹层正文（原型括号里的「可在右侧审核控制台…」为审核稿引导语，不实现）
    public static let restoreEmptyBody = "当前 Apple ID 下暂无可恢复的家庭守护会员记录。"
    /// 恢复失败弹层按钮（pay.html `info` 的「知道了」）
    public static let restoreEmptyButtonTitle = "知道了"
    /// 恢复购买过程抛错（AppStore.sync/网络失败）的轻提示（自拟，任务报告列出）
    public static let restoreFailureToast = "恢复失败，请稍后重试"
}
