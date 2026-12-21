import CoreKit
import GuardianCore
import SwiftUI

/// 未加入家庭首页（原型 family.html `guest` 入口逐字；门面照 + 创建/加入入口 + 三项功能微缩预览）。
/// R-48-3 版式对齐原型审核稿（.guest-page）：照片带 clamp(174px,28dvh,244px) + 暖白渐变面板
/// （上圆角 26、上叠 -17px）+ 按钮组（创建 #917AD1 圆角 22 / 加入白底描边）+ 三张功能卡，
/// 第三卡「家人求助」暖红强调（#F9ECEC 底 / #995D63 字），图标全部为原型 outline SVG 移植件。
/// 已登录态（signed-guest）无视觉差异（差异是行为：选身份后直接创建，见 UnjoinedFlowModel.roleNext）。
public struct GuestHomeView: View {
    let onCreate: () -> Void
    let onJoin: () -> Void

    public init(onCreate: @escaping () -> Void, onJoin: @escaping () -> Void) {
        self.onCreate = onCreate
        self.onJoin = onJoin
    }

    /// 三项功能微缩预览（原型 `items` 数组逐字：图形 / 标题 / 说明 / 状态签图标名 / 状态签文案）。
    /// glyph / statusIcon 用 IconAsset 素材名（原型引擎 icon() 与 16×16 状态 SVG 的移植件）。
    private static let preview: [(glyph: String, title: String, subtitle: String,
                                  statusIcon: String, status: String)] = [
        ("IconPinOutline", "位置共享", "实时位置，到家提醒", "IconHomeBadge16", "已到家"),
        ("IconChatOutline", "快捷问候", "一键问候，暖心互动", "IconReplyBadge16", "吃过啦"),
        ("IconShieldHeart", "家人求助", "长按 3 秒，通知家人", "IconCheckBadge16", "已响应"),
    ]

    /// 暖红强调只给第三卡（审核稿 .guest-item.preview-shield：--status-fill #F9ECEC / --status-ink #995D63）
    private static func isWarmRed(_ title: String) -> Bool { title == "家人求助" }

    public var body: some View {
        GeometryReader { geo in
            // 审核 .guest-photo：clamp(174px,28dvh,244px)——用全屏高算 dvh
            let fullH = geo.size.height + geo.safeAreaInsets.top + geo.safeAreaInsets.bottom
            let photoH = min(max(fullH * 0.28, 174), 244)
            ScrollView {
                VStack(spacing: 0) {
                    Image("GuestFacade")
                        .resizable()
                        .scaledToFill()
                        .frame(height: photoH)
                        .frame(maxWidth: .infinity)
                        .clipped()
                        .accessibilityHidden(true)
                    panel(minHeight: geo.size.height - photoH + 17 + geo.safeAreaInsets.bottom)
                        .padding(.top, -17)   // 审核 .guest-body margin-top:-17 叠压照片收边
                }
            }
            .background(GuardianTheme.background.ignoresSafeArea())
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("guest.root")
        }
    }

    /// 白色圆角面板（上圆角 26 + 暖白渐变；padding 20/18/24；minHeight 保底到屏底）
    private func panel(minHeight: CGFloat) -> some View {
        VStack(spacing: 0) {
            actions
            previewSection
                .padding(.top, 27)   // 审核 .guest-preview padding-top:27
        }
        .padding(.horizontal, 18)
        .padding(.top, 20)
        .padding(.bottom, 24)
        .frame(maxWidth: .infinity, alignment: .top)
        .frame(minHeight: max(minHeight, 0), alignment: .top)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            UnevenCornerShape(topRadius: 26, bottomRadius: 0)
                .fill(LinearGradient(
                    stops: [
                        .init(color: Color(hex: "FFFCFA"), location: 0),
                        .init(color: Color(hex: "F8F6FB"), location: 0.48),
                        .init(color: Color(hex: "F1EDF8"), location: 1.0),
                    ],
                    startPoint: UnitPoint(x: 0.2, y: 0),
                    endPoint: UnitPoint(x: 0.8, y: 1)))   // 原型色，无对应令牌（150deg 三段）
                .ignoresSafeArea(edges: .bottom)
        )
    }

    /// 入口按钮组（审核 .guest-actions gap 12：创建 #917AD1 圆角 22 高 48 / 加入白底描边高 46）
    private var actions: some View {
        VStack(spacing: 12) {
            Button(action: onCreate) {
                HStack(spacing: 9) {
                    Text("创建我的家庭")
                    Image(systemName: "arrow.right")
                        .font(.system(size: 15, weight: .medium))
                }
                .font(.system(size: 17, weight: .medium))
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .frame(minHeight: 48)
                .background(RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(Color(hex: "917AD1")))   // 原型色，无对应令牌
            }
            .accessibilityIdentifier("guest.createButton")
            Button(action: onJoin) {
                Text("扫码或输入邀请码加入家庭")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundColor(Color(hex: "685883"))   // 原型色，无对应令牌
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 46)
                    .background(RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(Color(hex: "FCFAFF")))   // 原型色，无对应令牌
                    .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .stroke(Color(hex: "E4DDEC"), lineWidth: 1))   // 原型色，无对应令牌
            }
            .accessibilityIdentifier("guest.joinButton")
        }
    }

    /// 功能预览区（审核 .guest-caption + .guest-list gap 11 + .guest-item min-height 82）
    private var previewSection: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .firstTextBaseline) {
                Text("加入家庭，开启守护")
                    .font(.system(size: 21, weight: .medium))
                    .foregroundColor(Color(hex: "302A3D"))   // 原型 --ink-deep，无对应令牌
                Spacer()
                Text("功能预览")
                    .font(.system(size: 15))
                    .foregroundColor(Color(hex: "79757E"))   // 原型色，无对应令牌
            }
            .padding(.bottom, 12)
            ForEach(Self.preview, id: \.title) { item in
                previewCard(item)
            }
        }
    }

    /// 功能卡（审核 .guest-item：37px 图形圈 + 标题/说明 + 右侧状态签；
    /// 第三卡暖红：--status-fill #F9ECEC / --status-ink #995D63）
    private func previewCard(_ item: (glyph: String, title: String, subtitle: String,
                                      statusIcon: String, status: String)) -> some View {
        let warmRed = Self.isWarmRed(item.title)
        let fill = warmRed ? Color(hex: "F9ECEC") : GuardianTheme.lightPurple   // 原型 F0EBF8 有令牌
        let ink = warmRed ? Color(hex: "995D63") : Color(hex: "715C92")   // 原型色，无对应令牌
        return HStack(spacing: 9) {
            IconAsset(item.glyph, size: 23)   // 审查 M-1：装饰图形对读屏隐藏
                .accessibilityHidden(true)
                .foregroundColor(ink)
                .frame(width: 37, height: 37)
                .background(Circle().fill(fill))
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                    .font(.system(size: 18, weight: .medium))
                    .foregroundColor(Color(hex: "302A3D"))
                Text(item.subtitle)
                    .font(.system(size: 16))
                    .foregroundColor(Color(hex: "6E6A78"))   // 原型 --ink-sub，无对应令牌
            }
            Spacer()
            HStack(spacing: 4) {
                IconAsset(item.statusIcon, size: 14)   // 审查 M-1
                    .accessibilityHidden(true)
                Text(item.status)
                    .font(.system(size: 14))
            }
            .foregroundColor(ink)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Capsule().fill(fill))
        }
        .padding(12)
        .frame(minHeight: 82)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(GuardianTheme.card)
                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(GuardianTheme.separator, lineWidth: 1))   // 原型色 E1D8F2 有令牌（separator），优先令牌
        )
    }
}
