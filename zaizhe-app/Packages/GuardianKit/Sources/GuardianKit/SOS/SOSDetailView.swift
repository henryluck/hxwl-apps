import Capabilities
import CoreKit
import GuardianCore
import SwiftUI

/// SOS 求助详情弹窗（原型 child.html showSOS：抬头行 + 求助位置卡 + 打电话/我来响应/稍后处理；
/// 待响应 ∧ 未订阅显示「可查看求助位置，响应需订阅」；上报位置始终可看——spec §5.4）。
public struct SOSDetailView: View {
    @ObservedObject var router: AppRouter
    private let entitlement: any EntitlementReading
    private let mapViews: any MapViews
    private let incoming: Bool
    @StateObject private var model: SOSDetailModel

    public init(familyService: FamilyService, entitlement: any EntitlementReading,
                mapViews: any MapViews, mapService: any MapService, router: AppRouter,
                sosId: Int, incoming: Bool) {
        self.entitlement = entitlement
        self.mapViews = mapViews
        self.router = router
        self.incoming = incoming
        _model = StateObject(wrappedValue: SOSDetailModel(familyService: familyService,
                                                          entitlement: entitlement,
                                                          mapService: mapService,
                                                          sosId: sosId, router: router))
    }

    private var status: SubscriptionStatus { entitlement.status }
    private var isPending: Bool { model.item?.state == "pending" }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(sheetTitle)
                    .font(.system(size: 19, weight: .medium))
                    .foregroundColor(GuardianTheme.textPrimary)
                Spacer()
                Button {
                    router.dismissSheet()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(GuardianTheme.textSecondary)
                }
                .accessibilityIdentifier("sos.close")
            }
            if model.loadFailed {
                Text("求助加载失败，请关闭后重试")   // 自拟（网络兜底）
                    .font(.system(size: 14))
                    .foregroundColor(GuardianTheme.textSecondary)
            } else if let item = model.item {
                headerRow(item)
                locationCard(item)
                if !model.errorText.isEmpty {
                    Text(model.errorText)
                        .font(.system(size: 13))
                        .foregroundColor(GuardianTheme.sosRed)
                }
                actions(item)
            }
        }
        .padding(20)
        // 高度贴合内容：内容（抬头 + 180 地图 + 按钮）只有 ~370pt，此前 `.large` 近全屏，
        // sheet 把内容垂直居中 → 上下各空出 ~140pt（12.23 真机截图）。
        .sheetFitContentHeight(estimatedHeight: 450, maxHeight: 640)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sos.detail")
        .task { await model.refresh() }
    }

    private var sheetTitle: String {
        SOSCopy.sheetTitle(whoName: model.item?.userName ?? "家人", incoming: incoming)
    }

    /// 抬头行（原型 sos-from：头像 + 姓名 + 「HH:mm 发起 · 待响应/已响应」）
    private func headerRow(_ item: SOSItem) -> some View {
        HStack(spacing: 10) {
            MemberAvatar(name: item.userName, role: .parent, diameter: 44,
                         avatarURL: model.familyService.avatarURL(item.userAvatarUrl),
                         avatarId: item.userAvatarId, placeholderSlot: item.userPlaceholderSlot ?? 0)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.userName)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundColor(GuardianTheme.textPrimary)
                // row=53：非当天发起带日期（昨天 / M月d日），避免「16:11 发起」被误读成今天
                Text(SOSCopy.headerLine(createdAt: item.createdAt,
                                        isPending: item.state == "pending",
                                        responderName: item.responderName,
                                        now: Int64(Date().timeIntervalSince1970 * 1000)))
                    .font(.system(size: 13))
                    .foregroundColor(GuardianTheme.textSecondary)
            }
            Spacer()
        }
    }

    /// 位置卡（原型 alarm-place：「求助时的位置」+ 小地图；hasLocation=false → 「未能获取求助时的位置」占位；
    /// 上报位置始终可看——不进锁态）
    private func locationCard(_ item: SOSItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            mapViews.sosLocationCard(latitude: item.hasLocation ? item.lat : nil,
                                     longitude: item.hasLocation ? item.lng : nil)
                .frame(height: 180)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            Text(SOSCopy.locationCaption)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(GuardianTheme.textPrimary)
            if item.hasLocation {
                // 地址文字（逆地理；未解析出来时显示经纬度兜底）
                Text(model.addressText ?? String(format: "%.5f, %.5f", item.lat ?? 0, item.lng ?? 0))
                    .font(.system(size: 14))
                    .foregroundColor(GuardianTheme.textPrimary)
                    .lineLimit(2)
                    .accessibilityIdentifier("sos.address")
                Text(TimeText.clock(item.locationAt) + " 记录")
                    .font(.system(size: 12))
                    .foregroundColor(GuardianTheme.textSecondary)
            }
        }
    }

    /// 动作区（原型 sos-actions：打电话（次）/我来响应（主，pending ∧ canRespond）/稍后处理；
    /// 提示行 LockPolicy.sosResponseHint——待响应 ∧ 未订阅时显示）
    private func actions(_ item: SOSItem) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Button {
                    model.callSender()
                } label: {
                    Text(SOSCopy.callButton)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundColor(GuardianTheme.textPurple)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 46)
                        .background(Capsule().fill(GuardianTheme.lightPurple))
                }
                .accessibilityIdentifier("sos.call")
                if isPending, item.canRespond {
                    Button {
                        Task { await model.respond() }
                    } label: {
                        Text(SOSCopy.respondButton)
                            .font(.system(size: 15, weight: .medium))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: 46)
                            .background(Capsule().fill(model.responding
                                                       ? GuardianTheme.separator : GuardianTheme.primary))
                    }
                    .disabled(model.responding)
                    .accessibilityIdentifier("sos.respond")
                }
            }
            if isPending {
                if LockPolicy.isInteractionLocked(status: status) {
                    // 响应 SOS 是互动环节：过期仍需订阅（服务端 sos/respond 9020），提示照旧
                    Text(LockPolicy.sosResponseHint)   // 「可查看求助位置，响应需订阅」（原型逐字）
                        .font(.system(size: 12.5))
                        .foregroundColor(GuardianTheme.textSecondary)
                        .frame(maxWidth: .infinity)
                }
                Button {
                    router.dismissSheet()
                } label: {
                    Text(SOSCopy.laterButton)
                        .font(.system(size: 14))
                        .foregroundColor(GuardianTheme.textSecondary)
                }
                .accessibilityIdentifier("sos.later")
            }
        }
    }
}
