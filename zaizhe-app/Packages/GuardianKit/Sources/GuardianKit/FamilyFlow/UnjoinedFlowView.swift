import GuardianCore
import SwiftUI

/// 未加入家庭阶段的流程宿主（RootView 在 `showsUnjoinedHome || familyFlow != nil` 时渲染——
/// Task 32 修复轮 C-1：建家/加入成功后会话已是 `.inFamily`，流程页仍由本宿主渲染到
/// `exitFamilyFlow()` 为止）。
/// Task 33 起 `.joinCode` 换 `JoinCodeView`；Task 32 起 `.createdInvite`（建家成功与邀请页）加入本 switch。
public struct UnjoinedFlowView: View {
    @ObservedObject var model: UnjoinedFlowModel
    @ObservedObject var router: AppRouter

    public init(model: UnjoinedFlowModel, router: AppRouter) {
        self.model = model
        self.router = router
    }

    public var body: some View {
        content
            .onChange(of: router.pendingAutoJoinRole) { role in
                // 订阅续接 finishJoin(role:code:) 的落地（-c.md 接口注释：加入版式页观察到
                // 非 nil 即自动续接加入）——清标记后走与手动选卡同一门控/加入链路
                guard let role else { return }
                router.pendingAutoJoinRole = nil
                model.joinRoleSelected(role)
            }
    }

    @ViewBuilder private var content: some View {
        switch router.familyFlow {
        case .rolePicker(let kind):
            RolePickerView(kind: kind,
                           familyName: kind == .join
                               ? (router.pendingJoinFamilyName ?? "家庭")   // Minor-1：查码结果，不读会话快照
                               : (model.familyService.snapshot?.family.name ?? "家庭"),
                           isSignedIn: model.session.hasToken,
                           onBack: { router.exitFamilyFlow() },
                           onSelect: { role, group in
                               if kind == .join {
                                   model.joinRoleSelected(role, group: group)
                               }
                           },
                           onNext: kind == .create ? { role, group in
                               model.roleNext(role, group: group)
                           } : nil)
        case .joinCode:
            JoinCodeView(model: model, router: router)   // Task 33：替换 Task 31 的 JoinCodePlaceholder
        case .joined:
            JoinedView(model: model, router: router)
        case .createdInvite:
            InviteCreatedView(model: model, router: router)
        case nil:
            GuestHomeView(onCreate: { model.guestCreate() },
                          onJoin: { model.guestJoin() })
        }
    }
}
