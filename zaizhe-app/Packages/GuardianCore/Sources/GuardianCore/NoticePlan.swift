import Foundation

// MARK: - SOS 全屏警示层的弹框判定（测试反馈 12.22/12.24 表 row=16）

/// 判断「新出现的待响应求助」是否应弹全屏警示层。
///
/// 抽成纯函数便于单测：`RootView` 的 `onChange(of: pendingSos)` 每次快照更新时调用，
/// 传入当前待响应列表、上一轮已见 id 集合与当前时间。
///
/// 口径：
/// - **只弹新鲜的**：`createdAt` 距 `now` 不超过 `freshWindowMs`（默认 2 分钟）——
///   避免冷启动/回前台时把几十分钟前的旧求助当新事件弹出来打断用户；
/// - **非本人发起**：自己发的求助不弹给自己；
/// - **本轮新出现**：`seen` 非 nil 时要求不在上一轮集合里；`seen == nil` 表示首次建立
///   基线——此时**仍允许弹**新鲜且非本人的求助（冷启动时父母刚发的 SOS 不能只留一条
///   首页横幅，见 row=16「若在 app 内应弹出框」），但不新鲜的只记基线不弹。
public enum SOSAlertPolicy {

    /// 新鲜窗口：求助创建后多久内仍视为「新事件」（毫秒）
    public static let freshWindowMs: Int64 = 2 * 60 * 1000

    /// 返回应弹框的那条求助；nil = 本轮不弹
    public static func pick(_ pending: [SOSItem], seen: Set<Int>?, now: Int64,
                            freshWindowMs: Int64 = SOSAlertPolicy.freshWindowMs) -> SOSItem? {
        let freshCutoff = now - freshWindowMs
        return pending.first { item in
            item.createdAt >= freshCutoff
                && !item.isSelf
                && (seen == nil || !seen!.contains(item.id))
        }
    }
}

// MARK: - 推送呈现与跳转计划（Task 42；spec §5.7；V4.12.2 按通知矩阵分级)

/// 前台收到推送的呈现计划（V4.12.2 通知矩阵：普通互动底栏 / 重要事件横幅 / 求助强弹窗）。
/// 分级按推送 `data.code`（60 场景编号）；无 code 的旧载荷按 `data.type` 兼容。
/// 标题与正文取推送 alert 原文（服务端拼好），本计划只决定呈现形态。
public enum ForegroundNoticePlan: Equatable {
    /// 全屏警示层（带 sosId 打开求助详情）
    case sosAlert(sosId: Int)
    /// 顶部横幅（久未出门 / 求助已响应 / 失权等 P1 重要事件）
    case banner
    /// 底栏轻提示（普通互动：问候 / 报平安 / 回复 / 到离家 / 新成员）
    case toast
    /// 只刷新数据，不打扰
    case silentRefresh

    /// - Parameters:
    ///   - dataType: 推送自定义键 `type`（family|feed|message|sos）
    ///   - code: 推送自定义键 `code`（通知矩阵编号，如 M01 / L05 / S04）
    ///   - sosId: 推送自定义键 `sosId`
    ///   - timeSensitive: 通知内容 interruptionLevel == .timeSensitive
    public static func resolve(dataType: String?, code: String? = nil, sosId: Int?,
                               timeSensitive: Bool) -> ForegroundNoticePlan {
        // 求助强提醒：S04/S05（时效性推送）；旧载荷无 code 时按 type=sos + timeSensitive 兼容
        if code == "S04" || code == "S05" || (code == nil && dataType == "sos" && timeSensitive) {
            if let sosId { return .sosAlert(sosId: sosId) }
            return .banner
        }
        // 旧载荷的 SOS 响应推送（active 级、非 time-sensitive）→ 横幅
        if code == nil && dataType == "sos" { return .banner }
        if NoticeMatrix.isBanner(code: code, dataType: dataType) { return .banner }
        if NoticeMatrix.isToast(code: code, dataType: dataType) { return .toast }
        return .silentRefresh
    }
}

/// 点击通知的跳转（V4.12.2：点击直达原事件）。
public enum PushTapRoute: Equatable {
    case openSOS(sosId: Int)
    case openActivity
    case openHome
    /// 打开指定消息的回复弹层（原问候 → 回复 / 已回则看原记录）
    case openMessageReply(messageId: Int)

    /// - Parameters:
    ///   - dataType: 推送自定义键 `type`
    ///   - code: 推送自定义键 `code`
    ///   - sosId: 推送自定义键 `sosId`（sos 推送缺 sosId 时无法路由 → nil）
    ///   - messageId: 推送自定义键 `messageId`
    public static func resolve(dataType: String?, code: String? = nil, sosId: Int?,
                               messageId: Int? = nil) -> PushTapRoute? {
        switch dataType {
        case "sos":
            // S04/S05 发起求助 → 求助详情；S08/S09 响应/状态 → 原求助记录
            guard let sosId else { return nil }
            return .openSOS(sosId: sosId)
        case "feed":
            return .openActivity
        case "message":
            // M01–M06：原消息 → 回复弹层 / 回复结果；缺 messageId 回首页
            if let messageId { return .openMessageReply(messageId: messageId) }
            return .openHome
        case "family":
            // F02 新成员加入 → 家庭设置对应记录；F07/F17 失权 → 未加入家庭页（由壳层按会话态渲染）
            return .openActivity
        default:
            return nil
        }
    }
}

/// V4.12.2 通知矩阵（60 场景）：按编号决定前台呈现级别与手机渠道。
/// 数据源：需求包 `01-需求与测试/交互字典.json → notifications`。
public enum NoticeMatrix {

    /// 呈现级别（前台）
    public enum Level: Equatable {
        /// 底栏轻提示（P2 普通互动）
        case toast
        /// 顶部横幅（P1 重要事件）
        case banner
        /// 全屏强弹窗（P0 求助）
        case alert
        /// 不推送 / 静默（家庭消息、页面反馈等 38 项不发手机通知，前台由业务自身反馈）
        case silent
    }

    /// 强弹窗（P0，时效性推送）
    public static let alertCodes: Set<String> = ["S04", "S05"]
    /// 横幅（P1）：久未出门、位置共享变更、联系提醒、求助已响应、失权
    public static let bannerCodes: Set<String> = ["M07", "L05", "L08", "S08", "F07", "F17"]
    /// 底栏（P2）：问候 / 报平安 / 回复 / 关怀 / 到离家常去地 / 新成员 / 成员变更 / SOS 状态
    public static let toastCodes: Set<String> = [
        "M01", "M02", "M03", "M04", "M05", "M06",
        "L01", "L02", "L03", "L04",
        "S09",
        "F02", "F05",
    ]

    /// 旧载荷（无 code）按 type 兼容的呈现级别
    static func legacyLevel(dataType: String?) -> Level {
        switch dataType {
        case "sos": return .alert
        case "message", "family": return .toast
        default: return .silent
        }
    }

    /// 按编号（无 code 时按 type）取前台呈现级别
    public static func level(code: String?, dataType: String?) -> Level {
        guard let code, !code.isEmpty else { return legacyLevel(dataType: dataType) }
        if alertCodes.contains(code) { return .alert }
        if bannerCodes.contains(code) { return .banner }
        if toastCodes.contains(code) { return .toast }
        // 矩阵里不发手机通知的编号（家庭消息/页面反馈等）或未知编号：静默刷新
        return .silent
    }

    static func isBanner(code: String?, dataType: String?) -> Bool {
        level(code: code, dataType: dataType) == .banner
    }

    static func isToast(code: String?, dataType: String?) -> Bool {
        level(code: code, dataType: dataType) == .toast
    }

    /// 前台收到推送时交给系统的呈现选项（`UNNotificationPresentationOptions` 的字符串形态，
    /// 本包不引 UserNotifications）。测试反馈（12.24 表 row=31「接收信息没有提示音，只有打开
    /// 手机查看才知道有消息」）：此前前台一律 `[]`——App 自绘的横幅/轻提示是**无声**的，
    /// 用户在 App 内时收不到任何声音提示。
    /// 口径：非静默级别都交 `.sound`（系统默认提示音，与锁屏/后台一致）；P0 求助再加
    /// `.banner`（强提醒在 App 内也要有系统级横幅）；`.list` 不给（在 App 内不堆通知中心）。
    public static func foregroundPresentationOptions(code: String?, dataType: String?) -> Set<String> {
        switch level(code: code, dataType: dataType) {
        case .silent: return []
        case .toast, .banner: return ["sound"]
        case .alert: return ["sound", "banner"]
        }
    }
}

/// 成员加入差分：创建者视角快照轮询发现新增成员 → 轻提示条（推送不可用时的兜底，联调用）。
public enum FamilyJoinDiff {

    /// 恰好新增一名成员时返回其称呼；首帧无基线、无变化、一次多人变动均返回 nil。
    public static func joinedMemberName(previousIds: [Int], currentMembers: [Member]) -> String? {
        guard !previousIds.isEmpty else { return nil }
        let previous = Set(previousIds)
        let added = currentMembers.filter { !previous.contains($0.userId) }
        guard added.count == 1, currentMembers.count > previousIds.count else { return nil }
        return added[0].displayName
    }
}

/// 轻提示条文案（原型 family.html notice 逐字；标题/正文也直接采用推送 alert 原文，二者同源）。
public enum NoticeBannerCopy {
    /// 收到问候/报平安的标题（推送 title 原文）
    public static let greetingTitle = "收到家人问候"
    /// 家人加入的标题（推送 title 原文）
    public static let familyJoinTitle = "家庭成员加入"
    /// 家人加入正文（推送 body 原文：`{name}加入了你创建的家庭`）
    public static func familyJoinBody(joinedName: String) -> String {
        "\(joinedName)加入了你创建的家庭"
    }
    /// 问候/报平安正文（推送 body 原文：`{sender}：{body}`）。
    /// 保留（Task 42 审查 O5，收尾 Task 44 6h-1 口径）：生产横幅的正文直接用推送 alert 原文、
    /// 不经本拼接，当前无生产调用方——有测试钉死文案形态，横幅若改走同源拼接可直接复用。
    public static func greetingBody(senderName: String, body: String) -> String {
        "\(senderName)：\(body)"
    }
}
