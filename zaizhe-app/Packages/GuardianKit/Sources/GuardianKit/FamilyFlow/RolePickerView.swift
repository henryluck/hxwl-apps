import CoreKit
import GuardianCore
import SwiftUI

/// 选身份页（原型 role / join-role 两版式一体；文案经 GuardianCore.RolePickerCopy 逐字）。
/// R-48-4 对齐原型审核稿：顶部标题居中（创建「创建家庭 · 1/2」/加入「加入「家庭名」」，
/// 「‹ 返回」留左）；身份卡头像改插画双人组（两张相交圆，父母组老年头像 / 子女组年轻头像）；
/// 选中态 = 2pt 紫描边 + 右上角紫色圆形勾选角标；创建版式默认选中「我是子女」（RolePickerLogic）、
/// 主按钮可用；加入版式默认不选中、选卡即继续（原型 `data-flow-role` 直接触发）。
public struct RolePickerView: View {
    let kind: FamilyFlowKind
    /// 加入版式顶栏语境的家庭名（查码结果）
    let familyName: String
    let isSignedIn: Bool
    let onBack: () -> Void
    /// 创建版式「下一步」；加入版式选卡即调（group = 所选头像分类，V4.12.2）
    let onSelect: (FamilyRole, RolePickerCopy.AvatarGroup) -> Void
    /// 仅创建版式的「下一步」；加入版式传 nil（不渲染按钮）
    let onNext: ((FamilyRole, RolePickerCopy.AvatarGroup) -> Void)?

    @State private var selected: FamilyRole?
    /// 头像分类（随身份切换；默认取该身份的第一个分类）
    @State private var group: RolePickerCopy.AvatarGroup = .son

    public init(kind: FamilyFlowKind, familyName: String, isSignedIn: Bool,
                onBack: @escaping () -> Void,
                onSelect: @escaping (FamilyRole, RolePickerCopy.AvatarGroup) -> Void,
                onNext: ((FamilyRole, RolePickerCopy.AvatarGroup) -> Void)? = nil) {
        self.kind = kind
        self.familyName = familyName
        self.isSignedIn = isSignedIn
        self.onBack = onBack
        self.onSelect = onSelect
        self.onNext = onNext
        // R-48-4：创建版式默认选中「我是子女」、加入版式默认不选中（纯逻辑 RolePickerLogic）
        let initial = RolePickerLogic.defaultSelection(flow: kind)
        _selected = State(initialValue: initial)
        _group = State(initialValue: RolePickerCopy.AvatarGroup.groups(for: initial ?? .child)[0])
    }

    /// 身份切换时同步头像分类到该身份的第一个
    private func select(_ role: FamilyRole) {
        selected = role
        group = RolePickerCopy.AvatarGroup.groups(for: role)[0]
    }

    public var body: some View {
        // 审查 M-2：审核稿 max-height:700 断言改 GeometryReader 全屏高口径
        //（iOS 26+ 已废弃 UIScreen.main；与同包 OnboardingFlow 的取值方式一致）
        GeometryReader { geo in
            let fullH = geo.size.height + geo.safeAreaInsets.top + geo.safeAreaInsets.bottom
            let compactScreen = fullH <= 700   // 审核 @media(max-height:700px)
            // 勾选角标尺寸 = 原型 `.create-check` 的 clamp(18px, 5.2cqw, 23px)
            //（family.html:681）：5.2cqw 按卡片宽换算在手机宽度下恒低于下限 → 恒取 18pt
            //（收尾清理：死算式 `min(max(18, cardWidth * 0.052), 23)` 改常量，渲染不变）
            let checkSize: CGFloat = 18
            VStack(spacing: 0) {
                topBar
                ScrollView {
                    VStack(spacing: 0) {
                        heading
                            .padding(.top, kind == .create ? 0 : (compactScreen ? 33 : 46))
                        if kind == .create {
                            Spacer(minLength: 12)
                                .frame(maxHeight: 40)   // 审核 19fr 标题带：卡片紧跟标题
                        } else {
                            Spacer(minLength: 20)
                        }
                        cards(checkSize: checkSize)
                        avatarPicker
                            .padding(.top, 18)
                        Spacer(minLength: kind == .create ? 12 : 20)
                    }
                }
                finish   // 两版式都有：创建「下一步」/ 加入「继续」（选身份 + 选头像后触发）
            }
            .padding(.horizontal, kind == .create ? 24 : 18)   // create 6.4%≈24 / role-page 18
            .padding(.bottom, kind == .create ? 24 : 40)
            .background(GuardianTheme.background.ignoresSafeArea())
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("role.root")
        }
    }

    // MARK: - 顶栏（‹ 返回 在左、语境标题居中）

    private var topBar: some View {
        ZStack {
            contextLabel
            HStack {
                Button(action: onBack) {
                    HStack(spacing: 5) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 15, weight: .medium))
                        Text(RolePickerCopy.back)
                    }
                    .font(.system(size: 16))
                    .foregroundColor(Color(hex: "42394D"))   // 原型色，无对应令牌
                }
                .accessibilityIdentifier("role.backButton")
                Spacer()
            }
        }
        .padding(.top, 8)
    }

    /// 顶栏语境（原型 `创建家庭 · 1/2` #765CC4 / 加入 `加入「X」` --iris-dark #58417F）
    private var contextLabel: some View {
        HStack(spacing: 5) {
            if kind == .create {
                Text(RolePickerCopy.createContext)
                    .foregroundColor(GuardianTheme.primary)
                if let badge = RolePickerCopy.stepBadge(flow: kind, isSignedIn: isSignedIn) {
                    Text(badge).foregroundColor(Color(hex: "6B5B7F"))   // 原型色，无对应令牌
                }
            } else {
                Text(RolePickerCopy.joinContext(familyName: familyName))
                    .foregroundColor(Color(hex: "58417F"))   // 原型 --iris-dark，无对应令牌
            }
        }
        .font(.system(size: 17, weight: .medium))
    }

    /// 大标题（居中；创建版式带副标题）
    private var heading: some View {
        VStack(spacing: 7) {
            Text(RolePickerCopy.heading)
                .font(.system(size: 25, weight: .medium))
                .foregroundColor(GuardianTheme.textPrimary)
                .multilineTextAlignment(.center)
                .accessibilityIdentifier("role.heading")
            if kind == .create {
                Text(RolePickerCopy.createSubheading)
                    .font(.system(size: 15))
                    .foregroundColor(GuardianTheme.textSecondary)
            }
        }
    }

    // MARK: - 头像二选一（V4.12.2：选身份后选「妈妈/爸爸」或「儿子/女儿」，不猜性别）

    private var avatarPicker: some View {
        let role = selected ?? (kind == .create ? .child : .parent)
        let groups = RolePickerCopy.AvatarGroup.groups(for: role)
        return VStack(alignment: .leading, spacing: 10) {
            Text(RolePickerCopy.avatarHeading)
                .font(.system(size: 16, weight: .medium))
                .foregroundColor(GuardianTheme.textPrimary)
            HStack(spacing: 12) {
                ForEach(groups, id: \.self) { g in
                    let isSelected = selected != nil && group == g
                    Button {
                        guard selected != nil else { return }
                        group = g
                    } label: {
                        VStack(spacing: 8) {
                            // 预览图：该类第一张素材
                            Image(uiImage: UIImage(named: "family_\(g.rawValue)_01") ?? UIImage())
                                .resizable()
                                .scaledToFill()
                                .frame(width: 56, height: 56)
                                .clipShape(Circle())
                                .overlay(Circle().stroke(Color.white, lineWidth: 2))
                                .opacity(selected == nil ? 0.5 : 1)
                            Text(g.title)
                                .font(.system(size: 15, weight: isSelected ? .medium : .regular))
                                .foregroundColor(isSelected ? GuardianTheme.primary : GuardianTheme.textPrimary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(isSelected ? GuardianTheme.lightPurple : Color(hex: "F6F3FC"))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(isSelected ? GuardianTheme.primary : Color.clear, lineWidth: 1.5)
                        )
                    }
                    .disabled(selected == nil)
                    .accessibilityIdentifier("role.avatar.\(g.rawValue)")
                }
            }
            Text(RolePickerCopy.avatarHint)
                .font(.system(size: 12.5))
                .foregroundColor(GuardianTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - 身份卡（插画双人组 + 选中态）

    private func cards(checkSize: CGFloat) -> some View {
        HStack(spacing: kind == .create ? 17 : 12) {
            card(.parent, checkSize: checkSize)
            card(.child, checkSize: checkSize)
        }
    }

    /// 身份卡（原型 create-option / role-option：双人插画圆组 + 标题 + 两行说明；
    /// 选中 = 2pt 紫描边 + 右上角紫色圆形勾选角标——角标按原型 `.create-check` 贴
    /// **卡片**右上角 7/7（此前叠在头像插画右上角，r3 B 级差异）
    private func card(_ role: FamilyRole, checkSize: CGFloat) -> some View {
        let isSelected = selected == role
        return Button {
            select(role)
            // 加入版式：选卡后先选头像再继续（V4.12.2 二选一；头像区就绪后由「继续」触发）
        } label: {
            VStack(spacing: 0) {
                RolePairArt(role: role)
                    .padding(.bottom, kind == .create ? 18 : 19)
                VStack(spacing: kind == .create ? 5 : 9) {
                    Text(RolePickerCopy.cardTitle(role))
                        .font(.system(size: kind == .create ? 19 : 20, weight: .medium))
                        .foregroundColor(GuardianTheme.textPrimary)
                    VStack(spacing: kind == .create ? 2 : 1) {
                        ForEach(RolePickerCopy.cardLines(role, flow: kind), id: \.self) { line in
                            Text(line)
                                .font(.system(size: kind == .create ? 14 : 16))
                                .foregroundColor(Color(hex: "6E6A78"))   // 原型 --ink-sub，无对应令牌
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .frame(minHeight: kind == .create ? 250 : 293)
            .padding(.vertical, 13)
            .background(cardBackground(isSelected: isSelected))
            .overlay(alignment: .topTrailing) {
                if isSelected {
                    checkBadge(size: checkSize)
                        .padding(.trailing, 7)   // 原型 .create-check{top:7px;right:7px}
                        .padding(.top, 7)
                }
            }
        }
        .accessibilityIdentifier(role == .parent ? "role.parentCard" : "role.childCard")
    }

    /// 卡底（create-option：白底 #E1D8F2 描边圆角 20；role-option：白→浅紫渐变
    /// #D5CEDF 描边圆角 21；选中统一 2pt #765CC4）
    private func cardBackground(isSelected: Bool) -> some View {
        let shape = kind == .create
            ? RoundedRectangle(cornerRadius: 20, style: .continuous)
            : RoundedRectangle(cornerRadius: 21, style: .continuous)
        let border = isSelected
            ? GuardianTheme.primary
            : (kind == .create ? GuardianTheme.separator : Color(hex: "D5CEDF"))
        return Group {
            if kind == .create {
                shape.fill(Color.white)
            } else {
                shape.fill(LinearGradient(
                    stops: [.init(color: Color.white, location: 0),
                            .init(color: Color(hex: "FBF9FD"), location: 0.66),
                            .init(color: Color(hex: "F5F2FA"), location: 1.0)],
                    startPoint: UnitPoint(x: 0.1, y: 0),
                    endPoint: UnitPoint(x: 0.9, y: 1)))
            }
        }
        .overlay(shape.strokeBorder(border, lineWidth: isSelected ? 2 : 1))
        .shadow(color: Color(hex: "302640").opacity(0.04), radius: 3, x: 0, y: 2)
    }

    /// 选中角标（.create-check：紫圆白勾，尺寸 clamp(18px, 5.2cqw, 23px) 以卡片宽换算；
    /// 未选中不显示）
    private func checkBadge(size: CGFloat) -> some View {
        Image(systemName: "checkmark")
            .font(.system(size: size * 0.55, weight: .bold))
            .foregroundColor(.white)
            .frame(width: size, height: size)
            .background(Circle().fill(GuardianTheme.primary))
    }

    /// 创建版式底部（「下一步」随选中可用 + 固定提示）
    private var finish: some View {
        VStack(spacing: 12) {
            Button {
                guard let selected else { return }
                if kind == .create {
                    onNext?(selected, group)
                } else {
                    onSelect(selected, group)   // 加入版式：选身份 + 选头像后点「继续」
                }
            } label: {
                Text(kind == .create ? RolePickerCopy.nextButton : RolePickerCopy.continueButton)
                    .font(.system(size: 19, weight: .medium))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 49)
                    .background(Capsule().fill(RolePickerLogic.isNextEnabled(selected: selected)
                                               ? GuardianTheme.primary : GuardianTheme.separator))
            }
            .disabled(!RolePickerLogic.isNextEnabled(selected: selected))
            .accessibilityIdentifier("role.nextButton")
            Text(RolePickerCopy.fixedHint)
                .font(.system(size: 15))
                .foregroundColor(GuardianTheme.textSecondary)
        }
        .padding(.top, 12)
    }
}

/// 身份卡插画双人组（R-48-4：原型素材库 4 张 336×336 人物插画——父母组两张老年头像
/// （AvatarElderFemale 左后 / AvatarElderMale 右前）、子女组两张年轻头像
/// （AvatarYoungFemale 左后 / AvatarYoungMale 右前），叠放成两个相交的白描边圆。
/// 几何取审核稿 .role-pair：portrait 宽 60% 组宽、后圆上移 9%、前圆下移 12% 并左叠 19%）。
struct RolePairArt: View {
    let role: FamilyRole

    /// 组容器边长（审核稿 create 卡 ≈78% 卡宽、role-option min(85%,123)——取 122 统一）
    private static let pairSide: CGFloat = 122

    var body: some View {
        let s = Self.pairSide
        return ZStack {
            portrait(role == .parent ? "AvatarElderFemale" : "AvatarYoungFemale",
                     side: s * 0.6)
                .offset(x: -s * 0.2, y: -s * 0.054)   // :first-child translateY(-9%)
            portrait(role == .parent ? "AvatarElderMale" : "AvatarYoungMale",
                     side: s * 0.6)
                .offset(x: s * 0.21, y: s * 0.072)    // :last-child margin-left -19% + translateY(12%)
        }
        .frame(width: s, height: s)
    }

    /// 单张头像（白描边圆，审核 .role-pair .portrait border:2px solid white）
    private func portrait(_ name: String, side: CGFloat) -> some View {
        Image(name)
            .resizable()
            .scaledToFill()
            .frame(width: side, height: side)
            .clipShape(Circle())
            .overlay(Circle().stroke(Color.white, lineWidth: 2))
    }
}
