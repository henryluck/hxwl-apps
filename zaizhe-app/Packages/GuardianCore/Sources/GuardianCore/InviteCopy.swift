import Foundation

// MARK: - 邀请页与邀请面板文案（Task 32；原型 family.html `family-invite` / `openV4InviteDialog`，逐字）

/// 邀请呈现位置：建家成功页（family-invite，inviteOrigin==='create'）/ 邀请面板（家庭内再邀请）。
public enum InviteOrigin: Equatable {
    case createdPage
    case panel
}

/// 建家成功页的呈现形态（原型 `canShareNow` / `mask08` 的组合判定）：
/// - `.unlocked`：真二维码 + 真码 + 分享按钮（已订阅；或面板）；
/// - `.masked`：码与二维码带锁标遮罩（建家成功页未订阅/过期——点二维码、锁标、复制、分享都拉订阅页）。
public enum InvitePageDisplay: Equatable {
    case unlocked
    case masked

    /// 原型判定：面板只在已订阅时可达（未订阅先被订阅页门挡住），恒解锁；
    /// 建家成功页按订阅三态：`.subscribed` → 解锁，其余（未订阅/过期）→ 遮罩。
    public static func resolve(origin: InviteOrigin, status: SubscriptionStatus) -> InvitePageDisplay {
        if origin == .panel { return .unlocked }
        return status == .subscribed ? .unlocked : .masked
    }
}

// MARK: - 文案与纯函数

public enum InviteCopy {
    /// 邀请码三三分组（原型 `INVITE_CODE.slice(0,3)+' '+INVITE_CODE.slice(3)`）
    public static func grouped(_ code: String) -> String {
        guard code.count == 6 else { return code }
        let index = code.index(code.startIndex, offsetBy: 3)
        return "\(code[..<index]) \(code[index...])"
    }

    /// 系统分享标题（原型 `navigator.share({title:'邀请加入我的家庭'})`）
    public static let shareTitle = "邀请加入我的家庭"
    /// 系统分享文案（原型 `shareInvite`，邀请码原样嵌入）
    public static func shareMessage(_ code: String) -> String {
        "家庭邀请码：\(code)。打开「在这儿吗」，选择「输入邀请码加入家庭」。"
    }
    /// 邀请深链（scheme 见 project.yml CFBundleURLSchemes；与 JoinFlow 的 onOpenURL 解析同口径）
    public static func shareURL(_ code: String) -> URL? {
        URL(string: "zaizhema://invite?code=\(code)")
    }
    /// 系统分享项（测试反馈 12.22 表 row=7：纯文本在微信侧不被接收——「功能无法使用」；
    /// 补一条带邀请深链的 URL，微信按链接处理）。`image` 传二维码图时一并带上。
    public static func shareItems(code: String, qrImage: Any? = nil) -> [Any] {
        var items: [Any] = [shareTitle]
        if let qrImage { items.append(qrImage) }
        items.append(shareMessage(code))
        if let url = shareURL(code) { items.append(url) }
        return items
    }
    /// 分享不可用/取消后的兜底弹层文案（原型 `shareFallback`）。
    /// 预留：原型 share 失败兜底；iOS 系统分享恒可用，当前无消费方。
    public static func fallbackMessage(_ code: String) -> String {
        "家庭邀请码：\(code)。复制后即可发送给家人。"
    }
    /// 复制成功的轻提示（原型 `showCopyToast`）
    public static let copiedToast = "已复制邀请码"
    /// 兜底弹层的主按钮（原型 `sheet('分享邀请码给家人', …, '复制邀请码', …)`）。
    /// 预留：原型 share 失败兜底；iOS 系统分享恒可用，当前无消费方。
    public static let fallbackCopyButton = "复制邀请码"
    /// 预留：原型 share 失败兜底；iOS 系统分享恒可用，当前无消费方。
    public static let fallbackTitle = "分享邀请码给家人"

    /// 顶部步号/语境（原型 family.html:1586
    /// `inviteOrigin==='create'?'创建家庭 · 2/2':'邀请家人'`——面板步号是「邀请家人」，
    /// 卡片标题（:1589）才是「邀请家人加入」，两者不同）
    public static func stepLabel(_ origin: InviteOrigin) -> String {
        origin == .createdPage ? "创建家庭 · 2/2" : "邀请家人"
    }

    /// 卡片标题（原型 `inviteOrigin==='create'?'家庭创建成功':'邀请家人加入'`）
    public static func heading(_ origin: InviteOrigin) -> String {
        origin == .createdPage ? "家庭创建成功" : "邀请家人加入"
    }

    /// 说明行（原型 `<p>`：解锁版与锁定版两段）
    public static func description(_ origin: InviteOrigin, display: InvitePageDisplay,
                                   familyName: String) -> String {
        if display == .unlocked {
            return "将二维码或邀请码发给家人，即可加入「\(familyName)」"
        }
        return "开通守护会员后，即可获取邀请码与二维码邀请家人加入「\(familyName)」"
    }

    /// 页脚注释。解锁版原型含审核示例字样（不实现），采用底座 C 骨架页同一句自拟口径。
    public static func footnote(_ display: InvitePageDisplay) -> String {
        display == .unlocked
            ? "后续可在「家庭设置」中随时查看二维码与邀请码。"
            : "仅创建家庭的家人可邀请成员；守护会员按个人订阅生效。"
    }

    // MARK: 遮罩态（建家成功页未订阅/过期）

    /// 遮罩态主按钮（原型 `expiredNow?'续费守护会员并邀请家人':'开通守护会员并邀请家人'`）
    public static func payButtonTitle(expired: Bool) -> String {
        expired ? "续费守护会员并邀请家人" : "开通守护会员并邀请家人"
    }
    /// 遮罩态无障碍标签（原型 aria-label）
    public static func lockVeilLabel(expired: Bool) -> String {
        expired ? "会员已过期 · 点击续费并邀请家人" : "开通守护会员后即可邀请家人"
    }
    /// 邀请码行的状态字（遮罩态「待解锁」；二维码无障碍标签）
    public static let maskedCodeBadge = "待解锁"
    /// 遮罩态二维码无障碍标签（R-48-16 清理：标签恒为常量串，`code:` 参数从未参与
    /// 拼接——真实邀请码不得经由无障碍标签出现在锁态）
    public static let maskedQRLabel = "邀请二维码已锁定，点击订阅"
    public static let maskedCodeCopyLabel = "复制"

    // MARK: 解锁态按钮（原型 family-invite 解锁版）

    public static let shareQRButton = "分享二维码"
    public static let shareCodeButton = "分享邀请码"
    /// 「稍后邀请」文字按钮（原型 `data-invite-finish`，建家成功页固定这句）
    public static let laterButton = "稍后邀请，进入家庭"

    // MARK: 二维码弹层（原型 `showInvitationQR`）

    public static let qrSheetTitle = "家庭邀请二维码"
    public static let qrSheetShareButton = "分享二维码"
    public static let qrSheetSaveButton = "保存二维码图片"
    /// 分享失败兜底提示（原型 `shareQrImage` 的 `qr-notice`）。
    /// 预留：原型 share 失败兜底；iOS 系统分享恒可用，当前无消费方。
    public static let qrShareFallbackNotice = "请保存二维码图片，再发给家人。"
    /// 保存成功的轻提示（自拟；原型下载无 toast）
    public static let qrSavedToast = "已保存二维码图片"

    // MARK: 邀请面板（原型 `openV4InviteDialog`）

    public static let panelTitle = "邀请家人加入"
    /// 面板邀请码标题（原型 `家庭邀请码（当前 N/6 位成员，仅创建者可邀请）`）
    public static func panelCodeTitle(memberCount: Int) -> String {
        "家庭邀请码（当前 \(memberCount)/\(FamilyCapacity.maxMembers) 位成员，仅创建者可邀请）"
    }
    public static let panelCopyButton = "复制"
    public static let panelShareCodeButton = "分享邀请码给家人"
    public static let panelGenerateQRButton = "生成邀请二维码"

    /// 非创建者点邀请的说明弹层（原型 `showMemberInvite` 的 sheet）
    public static func notOwnerMessage(familyName: String) -> String {
        "仅创建家庭的家人可以邀请新成员加入「\(familyName)」。"
    }

    /// 成员空位提示（原型 `还可加入 N 位`）
    public static func slotHint(remaining: Int) -> String {
        "还可加入 \(remaining) 位"
    }
}
