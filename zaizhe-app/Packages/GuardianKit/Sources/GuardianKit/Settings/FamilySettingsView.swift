import Capabilities
import CoreKit
import GuardianCore
import PhotosUI
import SwiftUI

/// `.sheet(item:)` 需要 Identifiable（Task 22 的 Member 只有 Decodable；retroactive 扩展放本文件。
/// 落盘前已 `git grep "extension Member"` 核对全库无既有声明，不构成重复定义）。
/// @retroactive：跨模块给既有类型补协议一致（收尾 Task 44 6f-1，消追溯一致性警告）。
extension Member: @retroactive Identifiable {
    public var id: Int { userId }
}

/// 家庭设置（原型 settings / parent-settings 三段式，双端共用）：
/// 个人信息置顶（如何显示我 / 我的电话 / 身份 / 家庭消息）→ 家庭成员（≤6、电话与一键拨号、移出、邀请空位）
/// → 家庭设置（名称 / 围栏 / 久未出门 → 创建者「删除家庭」，V4.12.5 G 组）。区块锁态：settings_members / settings_rules + 底部解锁条。
public struct FamilySettingsView: View {
    @ObservedObject var router: AppRouter
    /// 保留：接口签名按前序计划冻结；当前实现未使用（快照经 familyService 读）
    private let session: SessionStore
    private let familyService: FamilyService
    private let entitlement: any EntitlementReading
    private let onInviteTap: () -> Void
    /// Task 37：父母定位两步授权编排（declined 时给引导入口；guideNeeded 是 @Published）
    private let locationCoordinator: LocationPermissionCoordinator
    @StateObject private var model: FamilySettingsModel

    @State private var editSheet: EditSheet?
    @State private var removing: Member?
    @State private var editingName = ""
    @State private var editingError: String?
    /// V4.12.5 G 组：删除家庭——仅创建者可见；入口在规则卡下方（原型 03），**不受订阅态阻断**（G02）
    @State private var deleteConfirmShown = false
    @State private var deleteAlert: DeleteAlert?

    private enum EditSheet: Identifiable {
        case displayName, phone, familyName, avatar
        var id: Self { self }
    }
    /// 删除家庭被阻断时的提示（原型 02「暂时无法删除家庭」）；`.reload` 走通用文案 + 重拉快照
    private enum DeleteAlert: Identifiable {
        case membersRemain, deniedOrReload, failed
        var id: Self { self }
    }
    /// PhotosPicker 选中的图（PhotosUI）
    @State private var pickedAvatarItem: PhotosPickerItem?
    @State private var avatarUploading = false

    public init(session: SessionStore, familyService: FamilyService,
                entitlement: any EntitlementReading, router: AppRouter,
                onInviteTap: @escaping () -> Void,
                locationCoordinator: LocationPermissionCoordinator) {
        self.session = session
        self.familyService = familyService
        self.entitlement = entitlement
        self.router = router
        self.onInviteTap = onInviteTap
        self.locationCoordinator = locationCoordinator
        _model = StateObject(wrappedValue: FamilySettingsModel(session: session,
                                                               familyService: familyService,
                                                               router: router))
    }

    private var snapshot: FamilySnapshot? { familyService.snapshot }
    private var status: SubscriptionStatus { entitlement.status }
    private var isCreator: Bool { snapshot?.family.isOwner ?? false }
    private var myRole: FamilyRole {
        snapshot.flatMap { SnapshotQueries.myRole(in: $0) } ?? .child
    }
    /// 家庭成员列表只看家人（不含我；测试反馈 12.23 row=20——个人信息区已有自己）
    private var members: [Member] { snapshot?.members.filter { !$0.isSelf } ?? [] }
    private var myPhone: String { snapshot?.me.phone ?? "" }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                selfSection
                memberSection
                rulesSection
            }
            .padding(.horizontal, GuardianTheme.hMargin)
            .padding(.bottom, 24)
        }
        .background(GuardianTheme.background.ignoresSafeArea())
        .safeAreaInset(edge: .bottom) {
            if LockPolicy.isLocked(.settingsMembers, status: status) {
                BottomUnlockBar(status: status) {
                    router.presentPaywall(source: .bottomCta)
                }
            }
        }
        .navigationTitle("家庭设置")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("settings.root")
        .sheet(item: $editSheet) { sheet in
            editSheetView(sheet)
                .trackedLocalSheet(router)   // 本地弹层在屏登记（Task 41：警示层延后依据）
        }
        .sheet(item: Binding(get: { removing }, set: { removing = $0 })) { member in
            removeConfirm(member)
                .sheetOpaquePanel()   // 本地弹层不经 RootView 宿主，实底白面板各自调用（R-48-11 口径统一；本就自带白底，补上只为统一）
                // R-48-20：移除成员确认属小信息弹层，高度贴合内容（medium 下大片空白）
                .sheetFitContentHeight(estimatedHeight: 230)
                .trackedLocalSheet(router)
        }
        // V4.12.5 G 组：删除家庭确认（仅剩本人时才会打开；取消 / 点遮罩不提交）
        .sheet(isPresented: $deleteConfirmShown) {
            deleteConfirm
                .sheetOpaquePanel()
                .sheetFitContentHeight(estimatedHeight: 330)
                .trackedLocalSheet(router)
        }
        .sheet(item: $deleteAlert) { alert in
            deleteBlockedSheet(alert)
                .sheetOpaquePanel()
                .sheetFitContentHeight(estimatedHeight: 230)
                .trackedLocalSheet(router)
        }
        .onChange(of: pickedAvatarItem) { item in
            guard let item else { return }
            pickedAvatarItem = nil
            Task { await uploadPickedAvatar(item) }
        }
    }

    /// PhotosPicker 选中 → 读图 → 压 512×512 JPEG → 上传；成功关弹层并 toast
    private func uploadPickedAvatar(_ item: PhotosPickerItem) async {
        avatarUploading = true
        defer { avatarUploading = false }
        guard let data = try? await item.loadTransferable(type: Data.self),
              let image = UIImage(data: data) else {
            router.showToast("图片读取失败，请换一张试试")   // 自拟
            return
        }
        if let error = await model.saveAvatar(image) {
            router.showToast(error)
        } else {
            editSheet = nil
            router.showToast("已更新头像")   // 自拟（原型无此入口）
        }
    }

    // MARK: 第一段 · 个人信息（置顶，不锁）

    private var selfSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("个人信息")
                .font(.system(size: 15, weight: .medium))
                .foregroundColor(GuardianTheme.textPrimary)
                .padding(.top, 12)
                .padding(.bottom, 8)
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    // bug#8：头像可维护——点头像弹「从相册选 / 恢复默认」
                    Button {
                        editSheet = .avatar
                    } label: {
                        ZStack(alignment: .bottomTrailing) {
                            MemberAvatar(name: snapshot?.me.displayTitle ?? "家人", role: myRole,
                                         diameter: 46, seed: snapshot?.me.id,
                                         avatarURL: familyService.avatarURL(snapshot?.me.avatarUrl ?? ""), avatarId: snapshot?.me.avatarId, placeholderSlot: snapshot?.me.placeholderSlot ?? 0)
                                .overlay {
                                    if avatarUploading { ProgressView().scaleEffect(0.8) }
                                }
                            Image(systemName: "camera.fill")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundColor(GuardianTheme.textPurple)
                                .frame(width: 18, height: 18)
                                .background(Circle().fill(.white))
                                .overlay(Circle().stroke(GuardianTheme.lightPurple, lineWidth: 1))
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(avatarUploading || model.busy)
                    .accessibilityIdentifier("settings.editAvatar")
                    .accessibilityLabel("更换头像")
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(snapshot?.me.displayTitle ?? "家人")
                                .font(.system(size: 16, weight: .medium))
                                .foregroundColor(GuardianTheme.textPrimary)
                            roleBadge(myRole)
                        }
                        Text(myPhone.isEmpty ? "未设置电话" : myPhone)
                            .font(.system(size: 12.5))
                            .foregroundColor(GuardianTheme.textSecondary)
                    }
                    Spacer()
                }
                .padding(.vertical, 14)
                row(title: "如何显示我",
                    value: snapshot?.me.displayTitle ?? "家人") {
                    editingName = snapshot?.me.displayTitle ?? ""
                    editingError = nil
                    editSheet = .displayName
                }
                .accessibilityIdentifier("settings.editName")
                row(title: "我的电话",
                    value: myPhone.isEmpty ? "未设置，去填写" : myPhone) {
                    editingName = myPhone
                    editingError = nil
                    editSheet = .phone
                }
                .accessibilityIdentifier("settings.editPhone")
                row(title: "身份", value: JoinedCopy.roleText(myRole), action: nil)
                row(title: "家庭消息", value: "成员与设置变动") {
                    router.homePath.append(HomeRoute.familyMessages)
                }
                .accessibilityIdentifier("settings.messagesRow")
            }
            .padding(.horizontal, 15)
            .background(cardBackground)
        }
    }

    // MARK: 第二段 · 家庭成员（settings_members 锁态）

    private var memberSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("家庭成员")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundColor(GuardianTheme.textPrimary)
                Spacer()
                Text(FamilyCapacity.quotaBadge(members.count))
                    .font(.system(size: 12))
                    .foregroundColor(GuardianTheme.textPurple)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(GuardianTheme.lightPurple))
            }
            .padding(.top, 16)
            LockBlockView(lock: .settingsMembers, status: status, role: myRole,
                          onTap: { router.presentPaywall(source: .block(.settingsMembers)) }) {
                VStack(spacing: 0) {
                    ForEach(members, id: \.userId) { member in
                        memberRow(member)
                    }
                }
                .padding(.horizontal, 15)
                .background(cardBackground)
            }
            if isCreator, FamilyCapacity.canShowInvite(isOwner: true, memberCount: members.count) {
                Button(action: onInviteTap) {
                    HStack(spacing: 8) {
                        Image(systemName: "plus")
                        Text("邀请家人加入")
                        Text(InviteCopy.slotHint(remaining: FamilyCapacity.remainingSlots(members.count)))
                            .font(.system(size: 12, weight: .regular))
                            .foregroundColor(Color(hex: "7C7294"))   // 原型色，无对应令牌
                    }
                    .font(.system(size: 14.5, weight: .medium))
                    .foregroundColor(GuardianTheme.textPurple)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 52)
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(Color(hex: "FAF8FE"))   // 原型色，无对应令牌
                            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .stroke(Color(hex: "CBBCE6"),   // 原型色，无对应令牌
                                        style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])))
                    )
                }
                .padding(.top, 10)
                .accessibilityIdentifier("settings.inviteSlot")
            }
        }
    }

    /// 成员行（电话 + 一键拨号 + 创建者移出；原型 v4-mem-row）
    private func memberRow(_ member: Member) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 11) {
                MemberAvatar(name: member.displayTitle,
                             role: FamilyRole(rawValue: member.role) ?? .child, diameter: 38,
                             seed: member.userId,
                             avatarURL: familyService.avatarURL(member.avatarUrl), avatarId: member.avatarId, placeholderSlot: member.placeholderSlot ?? 0)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(member.isSelf ? "\(member.displayTitle)（我）" : member.displayTitle)
                            .font(.system(size: 15, weight: .medium))
                            .foregroundColor(GuardianTheme.textPrimary)
                        roleBadge(FamilyRole(rawValue: member.role) ?? .child)
                    }
                    Text(member.phone.isEmpty ? "未设置电话" : member.phone)
                        .font(.system(size: 12.5))
                        .foregroundColor(member.phone.isEmpty
                                         ? Color(hex: "9E96AE") : GuardianTheme.textSecondary)   // 原型色，无对应令牌
                }
                Spacer()
                if !member.isSelf {
                    Button {
                        DialCenter.requestCall(memberName: member.displayTitle,
                                               phone: member.phone,
                                               style: .settings, router: router)
                    } label: {
                        Image(systemName: "phone")
                            .font(.system(size: 15))
                            .foregroundColor(member.phone.isEmpty
                                             ? Color(hex: "ADA6BC") : GuardianTheme.primary)   // 原型色，无对应令牌
                            .frame(width: 34, height: 34)
                            .background(Circle().fill(member.phone.isEmpty
                                                       ? Color(hex: "F8F7FA") : Color(hex: "F6F3FC")))   // 原型色，无对应令牌
                            .overlay(Circle().stroke(Color(hex: "E5DDF4"), lineWidth: 1))   // 原型色，无对应令牌
                    }
                    .accessibilityLabel("给\(member.displayTitle)打电话")
                    .accessibilityIdentifier("settings.call.\(member.userId)")
                    if isCreator {
                        Button {
                            removing = member
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 15))
                                .foregroundColor(Color(hex: "C23838"))   // 原型色，无对应令牌
                                .frame(width: 34, height: 34)
                                .background(Circle().fill(Color(hex: "FFF5F5")))   // 原型色，无对应令牌
                                .overlay(Circle().stroke(Color(hex: "F4D4D4"), lineWidth: 1))   // 原型色，无对应令牌
                        }
                        .accessibilityLabel("移出\(member.displayTitle)")
                        .accessibilityIdentifier("settings.remove.\(member.userId)")
                    }
                }
            }
            .padding(.vertical, 12)
            if member.userId != members.last?.userId {
                Rectangle().fill(Color(hex: "EEE9F4")).frame(height: 1)   // 原型色，无对应令牌
            }
        }
    }

    // MARK: 第三段 · 家庭设置（settings_rules 锁态）

    private var rulesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("家庭设置")
                .font(.system(size: 15, weight: .medium))
                .foregroundColor(GuardianTheme.textPrimary)
                .padding(.top, 16)
            LockBlockView(lock: .settingsRules, status: status, role: myRole,
                          onTap: { router.presentPaywall(source: .block(.settingsRules)) }) {
                VStack(spacing: 0) {
                    row(title: "家庭名称",
                        value: snapshot?.family.name ?? "家庭",
                        showsChevron: isCreator,   // 非创建者无 ›（原型 child.html:1583），点击仍是提示 toast（M-7）
                        action: isCreator ? {
                            editingName = snapshot?.family.name ?? ""
                            editingError = nil
                            editSheet = .familyName
                        } : {
                            router.showToast("当前家庭名称为「\(snapshot?.family.name ?? "家庭")」，"
                                             + "如需修改请联系建家家人操作。")
                        })
                        .accessibilityIdentifier("settings.familyNameRow")
                    row(title: "常用地点与围栏",
                        value: PlaceForm.summary(placesCount: snapshot?.places.count ?? 0,
                                                 firstPlaceName: snapshot?.places.first?.name)) {
                        router.homePath.append(HomeRoute.fences)
                    }
                    .accessibilityIdentifier("settings.fenceRow")
                    row(title: "久未出门提醒",
                        value: InactivityForm.summary(enabled: snapshot?.family.inactivity.enabled ?? false,
                                                      hours: snapshot?.family.inactivity.hours ?? 12,
                                                      sendMessage: snapshot?.family.inactivity.sendMessage ?? true)) {
                        router.homePath.append(HomeRoute.inactivity)
                    }
                    .accessibilityIdentifier("settings.inactRow")
                }
                .padding(.horizontal, 15)
                .background(cardBackground)
            }
            // Task 37：定位引导入口——两步授权 declined（预说明「暂不」或系统拒绝）后
            // 不再弹系统框，这里是唯一的开启路径（任何订阅态可见；文案自拟）。
            if myRole == .parent, locationCoordinator.guideNeeded {
                row(title: "位置权限", value: "去开启，家人才能看到你的位置") {
                    locationCoordinator.openSystemSettings()
                }
                .accessibilityIdentifier("settings.locationGuideRow")
            }
            // V4.12.5 G 组：仅创建者显示「删除家庭」（父母/子女创建者一样，不因未订阅被阻拦）。
            // 普通成员无入口（原型 04），服务端另按成员关系拒绝（G03）。
            if isCreator {
                Button(action: deleteFamilyTapped) {
                    Text("删除家庭")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundColor(Color(hex: "C23838"))   // 原型色，无对应令牌
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 48)
                        .background(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(GuardianTheme.card)
                                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .stroke(Color(hex: "E5DDF4"), lineWidth: 1))   // 原型色，无对应令牌
                        )
                }
                .padding(.top, 12)
                .accessibilityIdentifier("settings.deleteFamily")
            }
        }
    }

    // MARK: 行与徽标

    private func row(title: String, value: String, showsChevron: Bool = true,
                     action: (() -> Void)? = nil) -> some View {
        Button {
            action?()
        } label: {
            HStack {
                Text(title)
                    .font(.system(size: 15))
                    .foregroundColor(GuardianTheme.textPrimary)
                Spacer()
                Text(value)
                    .font(.system(size: 13.5))
                    .foregroundColor(GuardianTheme.textSecondary)
                if action != nil, showsChevron {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12))
                        .foregroundColor(Color(hex: "B9B2C4"))   // 原型色，无对应令牌
                }
            }
            .frame(minHeight: 50)
        }
        .disabled(action == nil)
        .overlay(alignment: .top) {
            Rectangle().fill(Color(hex: "EEE9F4")).frame(height: 1)   // 原型色，无对应令牌
        }
    }

    private func roleBadge(_ role: FamilyRole) -> some View {
        Text(JoinedCopy.roleText(role))
            .font(.system(size: 12))
            .foregroundColor(GuardianTheme.textPurple)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(Capsule().fill(Color(hex: "F4F0FA")))   // 原型色，无对应令牌
    }

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: GuardianTheme.cardCorner, style: .continuous)
            .fill(GuardianTheme.card)
            .overlay(RoundedRectangle(cornerRadius: GuardianTheme.cardCorner, style: .continuous)
                .stroke(GuardianTheme.separator, lineWidth: 1))
    }

    // MARK: 编辑弹层（如何显示我 / 我的电话 / 家庭名称；标题与说明逐字原型 sheet）

    // 行摘要（围栏 / 久未出门）已换回 GuardianCore 纯函数：PlaceForm.summary / InactivityForm.summary
    // （Task 35 时纯函数未落地而内联复刻，Task 36 换回，输出口径一致）。

    @ViewBuilder private func editSheetView(_ sheet: EditSheet) -> some View {
        if sheet == .avatar {
            avatarSheet
        } else {
            textEditSheet(sheet)
        }
    }

    /// bug#8 头像维护弹层：从相册选（PhotosPicker）/ 恢复默认（仅已有自定义头像时显示）
    private var avatarSheet: some View {
        VStack(spacing: 12) {
            ZStack {
                Text("更换头像")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundColor(GuardianTheme.textPrimary)
                HStack {
                    Spacer()
                    Button {
                        editSheet = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 16))
                            .foregroundColor(GuardianTheme.sheetCloseRing)
                            .frame(width: 36, height: 36)
                            .background(Circle().fill(GuardianTheme.background))
                            .overlay(Circle().stroke(GuardianTheme.sheetCloseRing, lineWidth: 1.5))
                    }
                    .accessibilityIdentifier("settings.editClose")
                }
            }
            MemberAvatar(name: snapshot?.me.displayTitle ?? "家人", role: myRole,
                         diameter: 72, seed: snapshot?.me.id,
                         avatarURL: familyService.avatarURL(snapshot?.me.avatarUrl ?? ""), avatarId: snapshot?.me.avatarId, placeholderSlot: snapshot?.me.placeholderSlot ?? 0)
                .padding(.vertical, 4)
            Text("更换后将在家人的首页与动态中同步展示。")   // 自拟
                .font(.system(size: 14))
                .foregroundColor(GuardianTheme.textSecondary)
            PhotosPicker(selection: $pickedAvatarItem, matching: .images) {
                HStack(spacing: 6) {
                    Image(systemName: "photo.on.rectangle")
                    Text("从相册选择")
                }
                .font(.system(size: 16, weight: .medium))
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .frame(minHeight: 46)
                .background(Capsule().fill(GuardianTheme.textPurple))
            }
            .accessibilityIdentifier("settings.pickAvatar")
            if !(snapshot?.me.avatarUrl.isEmpty ?? true) {
                Button {
                    editSheet = nil
                    Task {
                        if let error = await model.resetAvatar() {
                            router.showToast(error)
                        } else {
                            router.showToast("已恢复默认头像")   // 自拟
                        }
                    }
                } label: {
                    Text("恢复默认头像")
                        .font(.system(size: 15))
                        .foregroundColor(GuardianTheme.textSecondary)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 40)
                }
                .disabled(model.busy)
                .accessibilityIdentifier("settings.resetAvatar")
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 20)
        .padding(.bottom, 24)
        .sheetFitContentHeight(estimatedHeight: 300)
        .background(GuardianTheme.card)
    }

    private func textEditSheet(_ sheet: EditSheet) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ZStack {
                Text(sheetTitle(sheet))
                    .font(.system(size: 19, weight: .medium))
                    .foregroundColor(GuardianTheme.textPrimary)
                HStack {
                    Spacer()
                    Button {
                        editSheet = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 16))
                            .foregroundColor(GuardianTheme.sheetCloseRing)
                            .frame(width: 36, height: 36)
                            .background(Circle().fill(GuardianTheme.background))
                            .overlay(Circle().stroke(GuardianTheme.sheetCloseRing, lineWidth: 1.5))
                    }
                    .accessibilityIdentifier("settings.editClose")
                }
            }
            Text(sheetSubtitle(sheet))
                .font(.system(size: 14))
                .foregroundColor(GuardianTheme.textSecondary)
            editField(sheet)
            if let editingError {
                Text(editingError)
                    .font(.system(size: 13))
                    .foregroundColor(GuardianTheme.sosRed)
                    .accessibilityIdentifier("settings.editError")
            }
            Button {
                Task { await save(sheet) }
            } label: {
                Text("保存")
            }
            .buttonStyle(InvitePrimaryStyle())
            .disabled(saveDisabled(sheet))
            .accessibilityIdentifier("settings.saveEdit")
        }
        .padding(.horizontal, 20)
        .padding(.top, 20)
        .padding(.bottom, 24)
        .sheetFitContentHeight(estimatedHeight: 260)
        .background(GuardianTheme.card)
    }

    private func sheetTitle(_ sheet: EditSheet) -> String {
        switch sheet {
        case .displayName: return "如何显示我"
        case .phone: return "我的电话"
        case .familyName: return "修改家庭名称"
        case .avatar: return "更换头像"
        }
    }

    private func sheetSubtitle(_ sheet: EditSheet) -> String {
        switch sheet {
        case .displayName: return "修改后将在家人的首页与动态中同步展示。"   // 自拟
        case .phone: return "填写后，家人可在家庭成员列表中一键拨打。"   // 自拟
        case .familyName: return "修改后全家成员顶栏将同步更新。"   // 自拟
        case .avatar: return ""
        }
    }

    /// 保存按钮禁用条件（I-1）：电话弹层只在请求在途时禁用——空串 = 清空电话，是合法提交
    /// （原型 child.html:1526-1527 电话保存按钮从不禁用；禁用只用于称呼 :1520 / 家庭名 :1587）。
    private func saveDisabled(_ sheet: EditSheet) -> Bool {
        if model.busy { return true }
        return sheet != .phone && editingName.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private func editField(_ sheet: EditSheet) -> some View {
        let max = sheet == .phone ? FamilyFieldRules.phoneMax
            : (sheet == .familyName ? FamilyFieldRules.familyNameMax : FamilyFieldRules.displayNameMax)
        // 电话占位逐字原型「请输入手机号，方便家人一键拨打」；称呼/家庭名占位自拟
        let placeholder = sheet == .phone ? "请输入手机号，方便家人一键拨打"
            : (sheet == .familyName ? "家庭名称" : "家庭内称呼")
        return TextField(placeholder, text: Binding(
            get: { editingName },
            set: { editingName = String($0.prefix(max)) }
        ))
            .keyboardType(sheet == .phone ? .numberPad : .default)
            .font(.system(size: 15))
            .foregroundColor(GuardianTheme.textPrimary)
            .padding(.horizontal, 13)
            .frame(minHeight: 44)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color(hex: "F8F5FD"))   // 原型色，无对应令牌
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(GuardianTheme.separator, lineWidth: 1))
            )
            .accessibilityIdentifier("settings.editField")
    }

    private func save(_ sheet: EditSheet) async {
        let error: String?
        switch sheet {
        case .displayName:
            error = await model.saveDisplayName(editingName)
        case .phone:
            error = await model.savePhone(editingName)
        case .familyName:
            error = await model.saveFamilyName(editingName)
        case .avatar:
            error = nil   // 头像不走文本保存（PhotosPicker 回调直传）
        }
        if let error {
            editingError = error
        } else {
            editSheet = nil
            // 成功 toast 逐字原型 renderSettings（称呼「已更新称呼」；电话按是否清空分
            // 「已更新我的电话」/「已清空电话」；家庭名「已更新家庭名称」）
            switch sheet {
            case .displayName:
                router.showToast("已更新称呼")
            case .phone:
                router.showToast(editingName.trimmingCharacters(in: .whitespaces).isEmpty
                                 ? "已清空电话" : "已更新我的电话")
            case .familyName:
                router.showToast("已更新家庭名称")
            case .avatar:
                break
            }
        }
    }

    // MARK: 移出确认（原型 sheet：确定将「X」移出「Y」吗…）

    private func removeConfirm(_ member: Member) -> some View {
        VStack(spacing: 14) {
            ZStack {
                Text("移出家庭成员")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundColor(GuardianTheme.textPrimary)
                HStack {
                    Spacer()
                    Button {
                        removing = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 16))
                            .foregroundColor(GuardianTheme.sheetCloseRing)
                            .frame(width: 36, height: 36)
                            .background(Circle().fill(GuardianTheme.background))
                            .overlay(Circle().stroke(GuardianTheme.sheetCloseRing, lineWidth: 1.5))
                    }
                    .accessibilityIdentifier("settings.removeClose")
                }
            }
            Text("确定将「\(member.displayTitle)」移出「\(snapshot?.family.name ?? "家庭")」吗？"
                 + "移出后可随时通过邀请码重新加入。")
                .font(.system(size: 14))
                .foregroundColor(GuardianTheme.textSecondary)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 10) {
                Button {
                    removing = nil
                } label: {
                    Text("取消")
                }
                .buttonStyle(InviteSecondaryStyle())
                Button {
                    let target = member
                    removing = nil
                    Task {
                        if let error = await model.removeMember(target) {
                            router.showToast(error)
                        } else {
                            router.showToast("已将\(target.displayTitle)移出家庭")   // 逐字原型
                        }
                    }
                } label: {
                    Text("确认移出")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 44)
                        .background(Capsule().fill(GuardianTheme.sosRed))
                }
                .accessibilityIdentifier("settings.confirmRemove")
                .disabled(model.busy)   // M-3：请求在途时禁用，模型层的「跳过」提示只作兜底
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 24)
        .padding(.bottom, 24)
        .background(GuardianTheme.card)
    }

    // MARK: 删除家庭（V4.12.5 G 组；原型 02 / 03）

    /// 入口点击：仍有其他成员 → 直接阻断（不发请求，G04）；仅剩本人 → 打开确认窗。
    /// 成员数未知（快照未到位）不按零人处理，同样只给阻断提示（G13）。
    private func deleteFamilyTapped() {
        if let snapshot, snapshot.members.allSatisfy(\.isSelf) {
            deleteConfirmShown = true
        } else {
            deleteAlert = .membersRemain
        }
    }

    /// 确认窗（原型 03 逐字）：家庭名 / 资料清除 / 邀请码失效 / 订阅不受影响 / 不可恢复。
    private var deleteConfirm: some View {
        VStack(spacing: 14) {
            Text("确定删除「\(snapshot?.family.name ?? "家庭")」？")
                .font(.system(size: 19, weight: .semibold))
                .foregroundColor(GuardianTheme.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("settings.deleteConfirmTitle")
            Text("家庭资料和设置将被清除，原邀请码失效，删除后将回到未加入家庭首页。Apple 订阅不受影响。")
                .font(.system(size: 14))
                .foregroundColor(GuardianTheme.textSecondary)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text("删除后无法恢复。")
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(Color(hex: "C23838"))   // 原型色，无对应令牌
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 10) {
                Button {
                    deleteConfirmShown = false
                } label: {
                    Text("取消")
                }
                .buttonStyle(InviteSecondaryStyle())
                .accessibilityIdentifier("settings.deleteCancel")
                Button {
                    deleteConfirmShown = false
                    Task { await performDelete() }
                } label: {
                    HStack(spacing: 6) {
                        if model.busy { ProgressView().tint(.white) }
                        Text("确认删除")
                    }
                    .font(.system(size: 16, weight: .medium))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 44)
                    .background(Capsule().fill(GuardianTheme.sosRed))
                }
                .accessibilityIdentifier("settings.deleteConfirm")
                .disabled(model.busy)   // 重复点击合并（G12）
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 24)
        .padding(.bottom, 24)
        .background(GuardianTheme.card)
    }

    /// 阻断 / 失败提示（原型 02：标题 + 说明 + 仅「知道了」）
    private func deleteBlockedSheet(_ alert: DeleteAlert) -> some View {
        let (title, body): (String, String) = {
            switch alert {
            case .membersRemain:
                return ("暂时无法删除家庭", "请先移除其他家庭成员，再删除家庭。")
            case .deniedOrReload:
                return ("暂时无法删除家庭", "家庭信息已变化，请刷新后重试。")
            case .failed:
                return ("删除失败", "请稍后重试。")
            }
        }()
        return VStack(spacing: 14) {
            Text(title)
                .font(.system(size: 19, weight: .medium))
                .foregroundColor(GuardianTheme.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("settings.deleteAlertTitle")
            Text(body)
                .font(.system(size: 14))
                .foregroundColor(GuardianTheme.textSecondary)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                deleteAlert = nil
            } label: {
                Text("知道了")
            }
            .buttonStyle(InviteSecondaryStyle())
            .accessibilityIdentifier("settings.deleteAlertAck")
        }
        .padding(.horizontal, 20)
        .padding(.top, 24)
        .padding(.bottom, 24)
        .background(GuardianTheme.card)
    }

    /// 提交删除：DELETED 由 FamilyService 重放 bootstrap 回未加入首页，这里清导航栈；
    /// DENIED / MEMBERS_REMAIN / RELOAD 重拉快照后提示（新成员先加入 → 拦截并刷新名单，G11；
    /// 版本已变 → 旧确认不生效，G13）；请求失败固定文案，不把超时当成功（G12）。
    private func performDelete() async {
        let outcome = await model.deleteFamily()
        switch outcome {
        case .state(.deleted):
            router.homePath = NavigationPath()
            router.showToast("已删除家庭")
        case .state(.membersRemain):
            await refreshSnapshot()
            deleteAlert = .membersRemain
        case .state(.denied), .state(.reload):
            // 不是创建者 / 版本已变：重拉最新成员关系，旧确认窗不再生效，需重新进入
            await refreshSnapshot()
            deleteAlert = .deniedOrReload
        case .failed:
            deleteAlert = .failed
        }
    }

    private func refreshSnapshot() async {
        do {
            _ = try await familyService.bootstrap()
        } catch {
            // 快照刷新失败降级为日志，下次进入页面再收敛
            Log.warn("家庭设置：删除家庭被阻断后的快照刷新未完成")
        }
    }
}
