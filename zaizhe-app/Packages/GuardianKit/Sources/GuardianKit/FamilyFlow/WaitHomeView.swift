import CoreKit
import GuardianCore
import SwiftUI

/// 等待家人加入页（家庭仅剩创建者时；「+ 添加家庭成员」「邀请家人加入」未订阅拉订阅页、
/// 支付后自动弹邀请面板——AppRouter.perform 的 invite 续接）。
/// R-48-13(12/13) 结构对齐原型审核稿：家庭名头部（子女端裸齿轮 / 父母端白圆底齿轮 + 头像）、
/// 「紧急求助」「今日动态」分区标题移到卡片外；今日动态空态直接置于白色圆角卡（去掉浅紫内嵌条）；
/// 父母端 SOS 区块改整块暖米色圆角卡（#FFFBFB / #EFDEE3），家人未加入时 SOS 大圆置灰（#B9A5AD）；
/// 空态插画改原型同款（12：双环 + 房子定位点；13：双环 + 双人链条）；「邀请家人加入」中等定宽居中。
/// 头部右侧动作（R-fam-20）：父母端齿轮 + 「我的」头像、子女端单个齿轮；对应回调 nil 时不渲染。
public struct WaitHomeView: View {
    let role: FamilyRole
    let familyName: String
    let isOwner: Bool
    let onInviteTap: () -> Void
    let onAddMemberTap: () -> Void
    /// 头像称呼（「{称呼}，进入我的」无障碍标签用）
    let memberName: String
    /// 我的头像绝对 URL（「我的」头像钮；nil 用默认插画）
    let memberAvatarURL: URL?
    /// 我的系统头像（V4.12.2）
    let memberAvatarId: String?
    let memberPlaceholderSlot: Int
    let onOpenSettings: (() -> Void)?
    let onOpenProfile: (() -> Void)?

    public init(role: FamilyRole, familyName: String, isOwner: Bool,
                onInviteTap: @escaping () -> Void, onAddMemberTap: @escaping () -> Void,
                memberName: String = "家人",
                memberAvatarURL: URL? = nil,
                memberAvatarId: String? = nil, memberPlaceholderSlot: Int = 0,
                onOpenSettings: (() -> Void)? = nil,
                onOpenProfile: (() -> Void)? = nil) {
        self.role = role
        self.familyName = familyName
        self.isOwner = isOwner
        self.onInviteTap = onInviteTap
        self.onAddMemberTap = onAddMemberTap
        self.memberName = memberName
        self.memberAvatarURL = memberAvatarURL
        self.memberAvatarId = memberAvatarId
        self.memberPlaceholderSlot = memberPlaceholderSlot
        self.onOpenSettings = onOpenSettings
        self.onOpenProfile = onOpenProfile
    }

    public var body: some View {
        // 审核 ≤670 断言：GeometryReader 全屏高（审查 M-2 同类清理——iOS 26+ 已废弃
        // UIScreen.main，与 OnboardingFlow / RolePickerView 取值方式一致）
        GeometryReader { geo in
            let fullH = geo.size.height + geo.safeAreaInsets.top + geo.safeAreaInsets.bottom
            let compactScreen = fullH <= 700   // 审核 @media(max-height:670/700px)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    header
                    if role == .parent {
                        heroCard
                            .padding(.top, 6)
                        sosSection
                            .padding(.top, 22)   // .pe-sos margin-top clamp(18,3.3dvh,28)
                        feedSection(compact: compactScreen)
                            .padding(.top, 18)   // .pe-feed-section margin-top 18
                    } else {
                        heroCard
                            .padding(.top, 6)
                        feedSection(compact: compactScreen)
                            .padding(.top, compactScreen ? 10 : 18)   // ≤670: ce-feed 10
                    }
                }
                .padding(.horizontal, GuardianTheme.hMargin)
                .padding(.top, 6)
                .padding(.bottom, compactScreen ? 14 : 24)
            }
            .background(GuardianTheme.background.ignoresSafeArea())
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("wait.root")
    }

    // MARK: - 头部（原型 familyHomeHeader：家庭名 + 右侧动作 + 添加成员胶囊行）

    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text(familyName)
                    .font(.system(size: 25, weight: .medium))
                    .foregroundColor(GuardianTheme.textPrimary)
                Spacer()
                if role == .parent {
                    // 父母端：白圆底齿轮（.v4-top-gear 38pt 白底描边）+ 「我的」头像 39pt
                    if let onOpenSettings {
                        Button(action: onOpenSettings) {
                            IconAsset("IconGearOutline", size: 20)
                                .foregroundColor(GuardianTheme.textPurple)
                                .frame(width: 38, height: 38)
                                .background(Circle().fill(GuardianTheme.card))
                                .overlay(Circle().stroke(GuardianTheme.separator, lineWidth: 1))
                        }
                        .accessibilityIdentifier("wait.settingsButton")
                        .accessibilityLabel("家庭设置")
                    }
                    if let onOpenProfile {
                        Button(action: onOpenProfile) {
                            MemberAvatar(name: memberName, role: .parent, diameter: 39,
                                         avatarURL: memberAvatarURL, avatarId: memberAvatarId,
                                         placeholderSlot: memberPlaceholderSlot)
                        }
                        .accessibilityIdentifier("wait.profileButton")
                        .accessibilityLabel("\(memberName)，进入我的")
                    }
                } else if let onOpenSettings {
                    // 子女端：裸齿轮（.ce-settings 透明底 44pt，图标 24）
                    Button(action: onOpenSettings) {
                        IconAsset("IconGearOutline", size: 24)
                            .foregroundColor(GuardianTheme.textPurple)
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityIdentifier("wait.settingsButton")
                    .accessibilityLabel("家庭设置")
                }
            }
            addMemberRow
                .padding(.top, 2)
                .padding(.bottom, 7)   // ≤670: ce-family-header padding-bottom 7
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var addMemberRow: some View {
        HStack {
            if isOwner {
                Button(action: onAddMemberTap) {
                    HStack(spacing: 6) {
                        Image(systemName: "plus")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(Color(hex: "9C88BC"))   // 原型色，无对应令牌
                        Text("添加家庭成员")
                            .font(.system(size: 14))
                            .foregroundColor(GuardianTheme.textSecondary)
                    }
                    .padding(.horizontal, 12)
                    .frame(minHeight: 32)
                    .background(
                        Capsule().fill(Color(hex: "F8F5FC"))
                            .overlay(Capsule().stroke(Color(hex: "D3C7E4"),
                                                      style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                    )
                }
                .accessibilityIdentifier("wait.addMember")
            } else {
                Text("等待家人加入")
                    .font(.system(size: 13))
                    .foregroundColor(GuardianTheme.textSecondary)
                    .padding(.horizontal, 11)
                    .frame(minHeight: 30)
                    .background(Capsule().fill(Color(hex: "F6F3FC")))
            }
            Spacer()
        }
    }

    // MARK: - 主卡（等待家人加入；两端说明文案不同，逐字原型）

    private var heroCard: some View {
        VStack(spacing: 0) {
            emblem
                .padding(.top, role == .parent ? 18 : 20)
                .padding(.bottom, role == .parent ? 8 : 3)
            Text("等待家人加入")
                .font(.system(size: 21, weight: .medium))
                .foregroundColor(GuardianTheme.textPrimary)
                .padding(.top, role == .parent ? 11 : 20)
                .accessibilityIdentifier("wait.title")
            Text(role == .parent
                 ? "邀请家人加入后，即可一键打电话和报平安"   // 原型 family.html parentWaitHome（wait-child）
                 : "邀请父母加入后，即可查看实时位置并随时联系")   // 原型 child.html empty（双端近同取 child.html 口径）
                .font(.system(size: 14))
                .foregroundColor(GuardianTheme.textSecondary)
                .multilineTextAlignment(.center)
                .lineSpacing(3)
                .padding(.top, 5)
                .frame(maxWidth: 235)   // ≤670: ce-hero p max-width 235
            if isOwner {
                Button(action: onInviteTap) {
                    Text("邀请家人加入")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundColor(.white)
                        .padding(.horizontal, 25)
                        .frame(minWidth: role == .parent ? 146 : 145, minHeight: 44)
                        .background(Capsule().fill(GuardianTheme.primary))
                }
                .buttonStyle(.plain)   // 中等定宽居中（.ce-primary），不用全宽 InvitePrimaryStyle
                .padding(.top, role == .parent ? 19 : 24)
                .accessibilityIdentifier("wait.inviteButton")
            } else {
                Text("等待建家家人邀请更多家人加入")
                    .font(.system(size: 13))
                    .foregroundColor(GuardianTheme.textSecondary)
                    .padding(.top, 10)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
        .padding(.horizontal, 16)
        .background(cardBackground(fill: GuardianTheme.card, border: GuardianTheme.separator))
    }

    /// 空态徽标（R-48-13(12/13)：同心双圆环 + 原型同款图形——
    /// 12 子女端：房子 + 定位点（IconWaitChild56）；13 父母端：双人链条（IconWaitParent48）。
    /// 双环取审核稿 family-wait-rings 的静态呈现：内环 inset 6 / 外环 inset 12，
    /// 底衬 6pt 柔紫光晕（box-shadow 0 0 0 6px rgba(118,92,196,.08)）。
    private var emblem: some View {
        let side: CGFloat = role == .parent ? 56 : 65
        return IconAsset(role == .parent ? "IconWaitParent48" : "IconWaitChild56",
                         size: role == .parent ? 35 : 49)
            .accessibilityHidden(true)   // 审查 M-1：空态装饰插画对读屏隐藏
            .foregroundColor(Color(hex: "765CC4"))
            .frame(width: side, height: side)
            .background(Circle().fill(GuardianTheme.lightPurple))
            .overlay(Circle().stroke(Color(hex: "765CC4").opacity(0.46), lineWidth: 2)
                .padding(-6))
            .overlay(Circle().stroke(Color(hex: "765CC4").opacity(0.24), lineWidth: 2)
                .padding(-14))
            .shadow(color: GuardianTheme.primary.opacity(0.08), radius: 6)
    }

    // MARK: - 父母端紧急求助（分区标题在卡外；整块暖米色卡 + SOS 圆置灰）

    private var sosSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionTitle("紧急求助")
            VStack(spacing: 9) {
                ZStack {
                    Circle()
                        .fill(Color(hex: "B9A5AD"))   // 原型置灰态：灰褐底白字（家人未加入不可用）
                        .frame(width: 73, height: 73)
                    VStack(spacing: 1) {
                        Text("SOS")
                            .font(.system(size: 23, weight: .medium))
                            .kerning(0.6)   // 原型 letter-spacing .025em × 23px
                        Text("求助")
                            .font(.system(size: 14))
                    }
                    .foregroundColor(.white)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .combine)
                Text("家人加入后，即可长按 3 秒求助")
                    .font(.system(size: 14))
                    .foregroundColor(GuardianTheme.textSecondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .padding(.horizontal, 12)
            .frame(minHeight: 132)
            .background(cardBackground(fill: Color(hex: "FFFBFB"), border: Color(hex: "EFDEE3")))   // 原型暖米色卡
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("wait.sosCard")
    }

    // MARK: - 今日动态（分区标题在卡外；空态直接置于白色圆角卡）

    private func feedSection(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionTitle("今日家庭动态")   // V4.12.5 D 组改名
                .padding(.bottom, 7)
            Text("暂无家庭动态，家人加入后将同步显示")
                .font(.system(size: 14))
                .foregroundColor(Color(hex: "777183"))   // 原型 .ce-empty-log 色
                .frame(maxWidth: .infinity)
                .frame(minHeight: compact ? 62 : 78)
                .padding(.vertical, 14)
                .background(cardBackground(fill: GuardianTheme.card, border: GuardianTheme.separator))
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("wait.feedCard")
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 18, weight: .medium))
            .foregroundColor(GuardianTheme.textPrimary)
            .padding(.horizontal, 2)
    }

    private func cardBackground(fill: Color, border: Color) -> some View {
        RoundedRectangle(cornerRadius: GuardianTheme.cardCorner, style: .continuous)
            .fill(fill)
            .overlay(RoundedRectangle(cornerRadius: GuardianTheme.cardCorner, style: .continuous)
                .stroke(border, lineWidth: 1))
    }
}
