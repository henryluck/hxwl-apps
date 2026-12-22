import Capabilities
import CoreKit
import GuardianCore
import SwiftUI

/// 我的页（原型 profile / parent-profile，双端共用；父母端带返回入参由壳层控制）：
/// 个人名片 + 守护会员卡三态（已订阅/未订阅/过期）+ 隐私与协议 + 支持与关于 + 注销账号（A8）。
public struct ProfileView: View {
    @ObservedObject var router: AppRouter
    /// 保留：接口签名按前序计划冻结；当前实现未使用（会话态经 familyService/session 快照间接读）
    private let session: SessionStore
    private let familyService: FamilyService
    private let entitlement: any EntitlementReading
    /// Apple 账号绑定入口（方案 A）：isAppleLinked 决定「已绑定/未绑定」两态
    private let account: AccountService
    /// 绑定弹层的协议链接（ASC 备案 URL 由壳层注入）
    private let privacyURL: URL
    private let termsURL: URL
    /// 未订阅/过期点会员卡按钮 → 拉订阅页（壳层闭包）
    private let onPaywall: () -> Void
    /// 协议入口（收尾阶段换 App 内协议页；此前系统浏览器）
    private let onOpenLegal: (LegalKind) -> Void
    /// 父母端形态区分（nil = 子女端 Tab 形态）：保留接口签名按前序计划冻结；
    /// R-48-9 起「< 家庭设置」返回行已移除（原型 17 只有导航返回钮），本参数仅用于
    /// 判定导航标题形态（子女端 .large / 父母端 .inline），不再承担页面内入口。
    private let onOpenSettings: (() -> Void)?
    @State private var showDeleteConfirm = false

    public init(session: SessionStore, familyService: FamilyService,
                entitlement: any EntitlementReading, account: AccountService, router: AppRouter,
                privacyURL: URL, termsURL: URL,
                onPaywall: @escaping () -> Void,
                onOpenLegal: @escaping (LegalKind) -> Void,
                onOpenSettings: (() -> Void)? = nil) {
        self.session = session
        self.familyService = familyService
        self.entitlement = entitlement
        self.account = account
        self.router = router
        self.privacyURL = privacyURL
        self.termsURL = termsURL
        self.onPaywall = onPaywall
        self.onOpenLegal = onOpenLegal
        self.onOpenSettings = onOpenSettings
    }

    private var status: SubscriptionStatus { entitlement.status }
    private var isSubscribed: Bool { status == .subscribed }
    private var myRole: FamilyRole {
        familyService.snapshot.flatMap { SnapshotQueries.myRole(in: $0) } ?? .child
    }
    private var phone: String { familyService.snapshot?.me.phone ?? "" }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if onOpenSettings == nil {
                    Text("我的")
                        .font(.system(size: 25, weight: .medium))
                        .foregroundColor(GuardianTheme.textPrimary)
                }
                heroCard
                vipCard
                // 方案 A（2026-12-22）：Apple 账号从登录准入改为可选绑定——已绑显示「已绑定」
                // 不可点，未绑点开绑定弹层（换机/重装可凭 Apple ID 找回家庭与权益）
                serviceSection(title: "账号", rows: [
                    ServiceRow(symbol: account.isAppleLinked ? "checkmark.shield" : "apple.logo",
                               title: "Apple 账号",
                               detail: account.isAppleLinked ? "已绑定" : "未绑定") {
                        guard !account.isAppleLinked else { return }
                        router.present(sheet: .appleLogin(AppleLoginContext(
                            entry: .link, privacyURL: privacyURL, termsURL: termsURL,
                            onSignedIn: { router.showToast("Apple 账号已绑定") })))
                    },
                ])
                .accessibilityIdentifier("profile.accountSection")
                serviceSection(title: "隐私与协议", rows: [
                    ServiceRow(symbol: "lock", title: "隐私政策", detail: nil) {
                        onOpenLegal(.privacy)
                    },
                    ServiceRow(symbol: "doc.text", title: "用户协议", detail: nil) {
                        onOpenLegal(.terms)
                    },
                ])
                serviceSection(title: "支持与关于", rows: [
                    // 客服反馈图标 = 带三点气泡（原型 family.html:1847 support：气泡 + 三个
                    // 圆点 stroke 2.4；r2 R2-2「气泡内补三点」）——SF `ellipsis.bubble` 同形
                    ServiceRow(symbol: "ellipsis.bubble", title: "客服反馈", detail: nil) {
                        router.present(sheet: .feedback)
                    },
                    ServiceRow(symbol: "info.circle", title: "版本信息",
                               // 版本展示带 v 前缀（原型 v4-ver-tag「v1.0.0」）
                               detail: "v" + (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString")
                                   as? String ?? "1.0.0")) {
                        router.present(sheet: .versionInfo)
                    },
                ])
                deleteEntry
            }
            .padding(.horizontal, GuardianTheme.hMargin)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .background(GuardianTheme.background.ignoresSafeArea())
        // 子女端 Tab 根页 = 大号左对齐标题（审核稿 26 A-1）——标题画进滚动内容、
        // 系统导航栏隐藏（.large 显示模式在这条自定义 Tab 的 NavigationStack 根上
        // 不生效，实测仍渲染居中小标题；改用与动态页头部同款的内容内标题，效果确定）。
        // 父母端推入页 = 导航栏居中小标题（审核稿 17），仅用导航返回钮——
        // 「< 家庭设置」返回行已按 R-48-9 移除。
        .toolbar(onOpenSettings == nil ? .hidden : .automatic, for: .navigationBar)
        .navigationTitle("我的")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("profile.root")
        .alert("注销账号", isPresented: $showDeleteConfirm) {
            Button("取消", role: .cancel) {}
            Button("确认注销", role: .destructive) {
                Task {
                    if let error = await deleteAccount() {
                        router.showToast(error)
                    }
                }
            }
        } message: {
            Text("注销后将退出家庭并删除你的账号数据，此操作无法恢复。")   // 自拟（A8）
        }
    }

    /// 个人名片（原型 v4-prof-hero：头像 + 称呼 + 角色徽 + 电话 + 家庭徽）
    private var heroCard: some View {
        HStack(spacing: 14) {
            MemberAvatar(name: familyService.snapshot?.me.displayName ?? "家人", role: myRole, diameter: 54)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 7) {
                    Text(familyService.snapshot?.me.displayName ?? "家人")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundColor(GuardianTheme.textPrimary)
                        .accessibilityIdentifier("profile.name")
                    roleBadge
                }
                HStack(spacing: 8) {
                    Text(phone.isEmpty ? "未设置电话" : phone)
                        .font(.system(size: 13))
                        .foregroundColor(GuardianTheme.textSecondary)
                    Text(familyService.snapshot?.family.name ?? "家庭")
                        .font(.system(size: 12))
                        .foregroundColor(GuardianTheme.textPurple)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color(hex: "F5F1FC")))   // 原型色，无对应令牌
                        .overlay(Capsule().stroke(Color(hex: "E5DDF4"), lineWidth: 1))   // 原型色，无对应令牌
                }
            }
            Spacer()
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: GuardianTheme.cardCorner, style: .continuous)
                .fill(GuardianTheme.card)
                .overlay(RoundedRectangle(cornerRadius: GuardianTheme.cardCorner, style: .continuous)
                    .stroke(GuardianTheme.separator, lineWidth: 1))
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("profile.heroCard")
    }

    /// 守护会员卡（原型 v4-vip-box 三态：已订阅紫渐变 / 未订阅白卡 / 过期红卡；文案经 VipCardCopy。
    /// R-48-9：图标改「会员卡 + 星形」（#acct-member 移植）、状态胶囊带对勾、副标题单行、
    /// 权益标签已订阅态半透明实底无边框、卡面补淡色圆环装饰）
    private var vipCard: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(alignment: .top, spacing: 10) {
                vipIcon
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(VipCardCopy.title)
                            .font(.system(size: 17.5, weight: .medium))
                            .foregroundColor(isSubscribed ? .white : GuardianTheme.textPrimary)
                        Spacer(minLength: 8)
                        statusPill
                    }
                    // 副标题横贯卡面宽度（状态胶囊只占标题行右侧），SE 宽度下保持单行
                    Text(VipCardCopy.subtitle(status))
                        .font(.system(size: 12))
                        .foregroundColor(isSubscribed ? .white.opacity(0.86) : GuardianTheme.textSecondary)
                        .lineLimit(1)
                }
            }
            HStack(spacing: 4) {
                ForEach(VipCardCopy.perks, id: \.self) { perk in
                    Text(perk)
                        .font(.system(size: 11.5))
                        .foregroundColor(isSubscribed ? .white : GuardianTheme.textSecondary)
                        .lineLimit(1)   // 「常用地点围栏」等标签不折行（审核稿 17 B-5）
                        .padding(.horizontal, 6)   // 略收内边距保四枚单行排下（原型单行为准）
                        .padding(.vertical, 3)
                        .background(
                            // 已订阅：半透明浅紫实底、无边框（原型 rgba(255,255,255,.16)）；
                            // 未订阅/过期：白底描边（原型 .is-unpaid/.is-expired 口径）
                            Capsule().fill(isSubscribed ? Color.white.opacity(0.16) : GuardianTheme.card)
                                .overlay(Capsule().stroke(
                                    isSubscribed ? Color.clear
                                    : (status == .expired ? Color(hex: "F2DFDF") : Color(hex: "E7DFF5")),   // 原型色，无对应令牌
                                    lineWidth: 1))
                        )
                }
            }
            HStack(spacing: 10) {
                Button {
                    if isSubscribed {
                        router.present(sheet: .memberBenefits)
                    } else {
                        onPaywall()   // 未订阅/过期 → profileVip 订阅页
                    }
                } label: {
                    Text(VipCardCopy.primaryButton(status))
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(isSubscribed ? GuardianTheme.textPurple : .white)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 39)
                        .background(Capsule().fill(isSubscribed ? GuardianTheme.card
                                                   : (status == .expired ? GuardianTheme.sosRed
                                                                        : GuardianTheme.primary)))
                }
                .accessibilityIdentifier("profile.vipPrimary")
                Button {
                    if isSubscribed {
                        router.present(sheet: .subscriptionManage)
                    } else {
                        onPaywall()
                    }
                } label: {
                    Text(VipCardCopy.secondaryButton)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(isSubscribed ? .white
                                         : (status == .expired ? Color(hex: "C23838") : GuardianTheme.textPurple))   // 原型色，无对应令牌
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 39)
                        .background(Capsule().fill(isSubscribed ? Color.white.opacity(0.18)
                                                   : (status == .expired ? GuardianTheme.card
                                                                        : GuardianTheme.lightPurple)))
                        .overlay(Capsule().stroke(isSubscribed ? Color.white.opacity(0.32)
                                                  : (status == .expired ? Color(hex: "F2D4D4")   // 原型色，无对应令牌
                                                                       : Color(hex: "D6CBEA")),   // 原型色，无对应令牌
                                                  lineWidth: 1))
                }
                .accessibilityIdentifier("profile.vipSecondary")
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(cardGradient)
                vipRings   // 卡面淡色圆环装饰（原型 ::before/::after，审核稿 17/26 B-4）
            }
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(status == .subscribed ? Color.clear
                        : (status == .expired ? Color(hex: "F2D4D4") : Color(hex: "DFD5F2")),   // 原型色，无对应令牌
                        lineWidth: 1))
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("profile.vipCard")
    }

    /// 卡面图标（原型 .v4-vip-ico：40×40 圆角 13 容器 + 22pt 线性图标）
    private var vipIcon: some View {
        VipMemberIcon(color: isSubscribed ? .white
                      : (status == .expired ? GuardianTheme.sosRed : GuardianTheme.primary))
            .frame(width: 40, height: 40)
            .background(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(status == .subscribed ? Color.white.opacity(0.2)
                          : (status == .expired ? Color(hex: "FCE7E7") : GuardianTheme.lightPurple))   // 原型色，无对应令牌
            )
    }

    /// 状态胶囊（原型 .v4-vip-st：已订阅带对勾图标——审核稿 17 B-3「✓ 已订阅」）
    private var statusPill: some View {
        HStack(spacing: 4) {
            if isSubscribed {
                Image(systemName: "checkmark")
                    .font(.system(size: 11, weight: .semibold))
            }
            Text(VipCardCopy.statusPill(status))
                .font(.system(size: 12, weight: .medium))
        }
        .foregroundColor(isSubscribed ? .white
                         : (status == .expired ? Color(hex: "C23838") : GuardianTheme.textPurple))   // 原型色，无对应令牌
        .padding(.horizontal, 10)
        .padding(.vertical, 3)
        .background(Capsule().fill(status == .subscribed ? Color.white.opacity(0.22)
                                   : (status == .expired ? Color(hex: "FCE7E7")   // 原型色，无对应令牌
                                                        : GuardianTheme.lightPurple)))
        .accessibilityIdentifier("profile.vipStatus")
    }

    /// 卡面淡色圆环装饰（原型 .v4-vip-box::before/::after：右上 140 环（right:-36 top:-44）、
    /// 右下 86 环（right:18 bottom:-36）；环色随卡片三态——原型 1172–1178）
    private var vipRings: some View {
        Color.clear
            .overlay(alignment: .topTrailing) {
                ring(size: 140)
                    .offset(x: 36, y: -44)
            }
            .overlay(alignment: .bottomTrailing) {
                ring(size: 86)
                    .offset(x: -18, y: 36)
            }
    }

    private func ring(size: CGFloat) -> some View {
        Circle()
            .stroke(ringStroke, lineWidth: 1)
            .background(Circle().fill(ringFill))
            .frame(width: size, height: size)
    }

    private var ringStroke: Color {
        status == .subscribed ? Color.white.opacity(0.18)
            : (status == .expired ? GuardianTheme.sosRed.opacity(0.12) : GuardianTheme.primary.opacity(0.12))
    }

    private var ringFill: Color {
        status == .subscribed ? Color.white.opacity(0.06)
            : (status == .expired ? GuardianTheme.sosRed.opacity(0.04) : GuardianTheme.primary.opacity(0.04))
    }

    private var cardGradient: some ShapeStyle {
        LinearGradient(colors: isSubscribed ? [Color(hex: "6B51BC"), Color(hex: "8E74DC")]   // 原型色，无对应令牌
                       : (status == .expired ? [Color(hex: "FFF8F8"), Color(hex: "FCEEEE")]   // 原型色，无对应令牌
                          : [Color.white, Color(hex: "F4EFFC")]),   // 原型色，无对应令牌
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    /// 服务列表段（原型 account-group：隐私与协议 / 支持与关于）
    private func serviceSection(title: String, rows: [ServiceRow]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 15, weight: .medium))
                .foregroundColor(GuardianTheme.textPrimary)
            VStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    HStack(spacing: 10) {
                        Image(systemName: row.symbol)
                            .font(.system(size: 16))
                            .foregroundColor(GuardianTheme.textPurple)
                            .frame(width: 32, height: 32)
                            .background(RoundedRectangle(cornerRadius: 10).fill(Color(hex: "F5F2FA")))   // 原型色，无对应令牌
                        Text(row.title)
                            .font(.system(size: 15))
                            .foregroundColor(GuardianTheme.textPrimary)
                        Spacer()
                        if let detail = row.detail {
                            Text(detail)
                                .font(.system(size: 13))
                                .foregroundColor(Color(hex: "877B97"))   // 原型色，无对应令牌
                        }
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12))
                            .foregroundColor(Color(hex: "B9B2C4"))   // 原型色，无对应令牌
                    }
                    .frame(minHeight: 54)
                    .contentShape(Rectangle())
                    .onTapGesture { row.action?() }
                    .disabled(row.action == nil)
                    if index < rows.count - 1 {
                        Rectangle().fill(Color(hex: "EEE9F4")).frame(height: 1)   // 原型色，无对应令牌
                    }
                }
            }
            .padding(.horizontal, 15)
            .background(
                RoundedRectangle(cornerRadius: GuardianTheme.cardCorner, style: .continuous)
                    .fill(GuardianTheme.card)
                    .overlay(RoundedRectangle(cornerRadius: GuardianTheme.cardCorner, style: .continuous)
                        .stroke(GuardianTheme.separator, lineWidth: 1))
            )
        }
    }

    /// 注销账号（A8；文案自拟）
    private var deleteEntry: some View {
        Button {
            showDeleteConfirm = true
        } label: {
            Text("注销账号")
                .font(.system(size: 15))
                .foregroundColor(GuardianTheme.sosRed)
                .frame(maxWidth: .infinity)
                .frame(minHeight: 50)
                .background(
                    RoundedRectangle(cornerRadius: GuardianTheme.cardCorner, style: .continuous)
                        .fill(GuardianTheme.card)
                        .overlay(RoundedRectangle(cornerRadius: GuardianTheme.cardCorner, style: .continuous)
                            .stroke(Color(hex: "F2D4D4"), lineWidth: 1))   // 原型色，无对应令牌
                )
        }
        .padding(.top, 4)
        .accessibilityIdentifier("profile.deleteAccount")
    }

    /// 注销（直接走 FamilyService.deleteAccount；本页持服务引用）
    private func deleteAccount() async -> String? {
        do {
            try await familyService.deleteAccount()
            return nil
        } catch let error as APIError {
            return error.message
        } catch {
            return "网络不给力，请稍后重试"   // 自拟
        }
    }

    private var roleBadge: some View {
        Text(JoinedCopy.roleText(myRole))
            .font(.system(size: 12))
            .foregroundColor(GuardianTheme.textPurple)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(Capsule().fill(Color(hex: "F4F0FA")))   // 原型色，无对应令牌
    }
}

/// 服务行数据（本文件私有；action 为 nil 的行不可点）
private struct ServiceRow {
    let symbol: String
    let title: String
    let detail: String?
    let action: (() -> Void)?
}

/// 守护会员卡图标（原型 #acct-member 内联 SVG 移植，child.html:528 / family.html 同款：
/// 会员卡轮廓 + 两行文本 + 右下五角星，线性描边圆角连接；审核稿 17/26 B-2「会员卡+星形」，
/// 无贴切 SF Symbol（crown 已按裁定弃用）故按简报移植路径；24×24 视图坐标 → 22pt 呈现，
/// 颜色随卡片三态换色——原型 .v4-vip-ico currentColor 口径，经 color 入参注入）。
private struct VipMemberIcon: View {
    let color: Color

    var body: some View {
        GeometryReader { proxy in
            let scale = min(proxy.size.width, proxy.size.height) / 24
            cardPath
                .stroke(color, style: StrokeStyle(lineWidth: 1.65, lineCap: .round, lineJoin: .round))
                .scaleEffect(scale, anchor: .topLeading)
                .frame(width: 24, height: 24, alignment: .topLeading)
        }
    }

    private var cardPath: Path {
        var path = Path()
        // 卡轮廓
        path.addRoundedRect(in: CGRect(x: 2.6, y: 5.1, width: 18.8, height: 14.8),
                            cornerSize: CGSize(width: 3, height: 3))
        // 两行文本
        path.move(to: CGPoint(x: 6.3, y: 9.2))
        path.addLine(to: CGPoint(x: 11.6, y: 9.2))
        path.move(to: CGPoint(x: 6.3, y: 12.4))
        path.addLine(to: CGPoint(x: 10.2, y: 12.4))
        // 五角星（原型 star 相对路径自 (16.5, 9.7) 起）
        let star = [CGPoint(x: 16.5, y: 9.7), CGPoint(x: 17.6, y: 11.9), CGPoint(x: 19.9, y: 12.3),
                    CGPoint(x: 18.2, y: 13.9), CGPoint(x: 18.6, y: 16.2), CGPoint(x: 16.5, y: 15.1),
                    CGPoint(x: 14.4, y: 16.2), CGPoint(x: 14.8, y: 13.9), CGPoint(x: 13.1, y: 12.3),
                    CGPoint(x: 15.4, y: 11.9)]
        path.move(to: star[0])
        star.dropFirst().forEach { path.addLine(to: $0) }
        path.closeSubpath()
        return path
    }
}
