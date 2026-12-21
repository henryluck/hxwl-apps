import Capabilities
import CoreKit
import GuardianCore
import SwiftUI

/// 常用地点与围栏列表页（原型 fences；地图卡 + 已设置地点 N/5 + 编辑/删除 + 添加；创建者可改）。
public struct FencesView: View {
    @ObservedObject var router: AppRouter
    private let familyService: FamilyService
    /// 保留：接口签名按前序计划冻结；当前实现未使用（锁态由入口行 LockPolicy 把门）
    private let entitlement: any EntitlementReading
    /// 保留：接口签名按前序计划冻结；当前实现未使用（提示胶囊改为常显——Task 48 WP-B
    /// 简报口径：地图不可用时也显示，替代 R-fam-22 的可用性门控）
    private let mapService: any MapService
    private let mapViews: any MapViews

    @State private var selectedPlaceId: Int?

    public init(familyService: FamilyService, entitlement: any EntitlementReading,
                mapService: any MapService, mapViews: any MapViews, router: AppRouter) {
        self.familyService = familyService
        self.entitlement = entitlement
        self.mapService = mapService
        self.mapViews = mapViews
        self.router = router
    }

    private var snapshot: FamilySnapshot? { familyService.snapshot }
    private var places: [Place] { snapshot?.places ?? [] }
    private var isCreator: Bool { snapshot?.family.isOwner ?? false }
    private var activePlace: Place? {
        places.first(where: { $0.id == selectedPlaceId }) ?? places.first
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                mapCard
                HStack {
                    Text("已设置地点")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundColor(GuardianTheme.textPrimary)
                    Spacer()
                    Text(PlaceForm.quotaBadge(placesCount: places.count))
                        .font(.system(size: 12))
                        .foregroundColor(GuardianTheme.textPurple)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(GuardianTheme.lightPurple))
                }
                .padding(.top, 4)
                placeList
                addOrHint
            }
            .padding(.horizontal, GuardianTheme.hMargin)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .background(GuardianTheme.background.ignoresSafeArea())
        .navigationTitle("常用地点与围栏")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("fences.root")
        .onAppear {
            if selectedPlaceId == nil {
                selectedPlaceId = places.first?.id
            }
        }
    }

    /// 地图卡（原型 v3-map-card / child.html:1291–1304）：有地点时是**总览图**——全部地点
    /// 的图钉 + 围栏圆、所选高亮，点图钉切换所选（地址栏随 activePlace 更新）；地图上叠
    /// 角标「点击图钉查看详细地址」（逐字 ：1293；地图不可用或没有图钉可点时不显示——
    /// 点不了图钉就不给指引，如只有待设置的「家」）。
    /// 没有坐标的地点不画图钉（列表行仍可选中）；没有地点时保持原空态卡。
    /// 蓝点口径（Task 30 修复轮后）：总览图不显示本机定位蓝点。
    private var mapCard: some View {
        VStack(spacing: 0) {
            Group {
                if places.isEmpty {
                    mapViews.placeCard(name: "暂未设置常用地点",
                                       latitude: nil,
                                       longitude: nil,
                                       radiusMeters: nil)
                } else {
                    ZStack(alignment: .topLeading) {
                        mapViews.fenceOverview(pins: fencePins,
                                               selectedId: activePlace?.id,
                                               onTap: { selectedPlaceId = $0 })
                        // 提示胶囊（逐字 child.html:1293）：有可点的图钉才显示——
                        // 「地图不可用时也显示」的口径保留（WP-B），恢复 !fencePins.isEmpty
                        // 半个条件（收尾 M-3）：地点全部「位置待设置」时无钉可点，不给指引
                        if !fencePins.isEmpty {
                            Text("点击图钉查看详细地址")
                                .font(.system(size: 11.5))
                                .foregroundColor(GuardianTheme.textPurple)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(GuardianTheme.card))
                                .padding(10)
                                .allowsHitTesting(false)
                        }
                    }
                }
            }
            .frame(height: 166)
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(activePlace?.name ?? "暂未设置常用地点")
                        .font(.system(size: 14.5, weight: .medium))
                        .foregroundColor(GuardianTheme.textPrimary)
                    Text(activePlace?.address
                         ?? "添加常用地点后，到达或离开将自动推送通知")
                        .font(.system(size: 12.5))
                        .foregroundColor(GuardianTheme.textSecondary)
                        .lineLimit(1)
                }
                Spacer()
                if let activePlace {
                    Text(PlaceForm.radiusBadge(activePlace.radius))
                        .font(.system(size: 12))
                        .foregroundColor(GuardianTheme.textPurple)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(GuardianTheme.lightPurple))
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .background(
            RoundedRectangle(cornerRadius: GuardianTheme.cardCorner, style: .continuous)
                .fill(GuardianTheme.card)
                .overlay(RoundedRectangle(cornerRadius: GuardianTheme.cardCorner, style: .continuous)
                    .stroke(Color(hex: "E1D8F2"), lineWidth: 1))
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("fences.mapCard")
    }

    /// 总览图钉（无坐标的地点不画——「家」待设置时只有列表行可选，不出现 (0,0) 兜底）
    private var fencePins: [MapFencePin] {
        places.compactMap { place in
            guard let lat = place.lat, let lng = place.lng else { return nil }
            return MapFencePin(id: place.id,
                               name: place.name,
                               coordinate: MapCoordinate(latitude: lat, longitude: lng),
                               radiusMeters: Double(place.radius))
        }
    }

    /// 地点列表（原型 v3-place-item：序号 + 名称地址 + 编辑/删除/默认）
    private var placeList: some View {
        VStack(spacing: 0) {
            if places.isEmpty {
                Text("还没有常用地点，点击下方按钮添加")   // 逐字原型 child.html:1317
                    .font(.system(size: 13.5))
                    .foregroundColor(GuardianTheme.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 12)
            }
            ForEach(Array(places.enumerated()), id: \.element.id) { index, place in
                HStack(spacing: 10) {
                    Text("\(index + 1)")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(place.id == activePlace?.id ? .white : GuardianTheme.textPurple)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(place.id == activePlace?.id
                                                  ? GuardianTheme.primary : GuardianTheme.lightPurple))
                    Button {
                        selectedPlaceId = place.id
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(place.name)
                                .font(.system(size: 14.5, weight: .medium))
                                .foregroundColor(GuardianTheme.textPrimary)
                            Text("\(place.address) · \(PlaceForm.radiusBadge(place.radius))")
                                .font(.system(size: 12.5))
                                .foregroundColor(GuardianTheme.textSecondary)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if isCreator {
                        Button {
                            router.homePath.append(HomeRoute.placeEdit(placeID: place.id,
                                                                       isHome: place.isHome))
                        } label: {
                            Text("编辑")
                                .font(.system(size: 12))
                                .foregroundColor(GuardianTheme.textPurple)
                                .padding(.horizontal, 10)
                                .frame(minHeight: 28)
                                .background(Capsule().fill(Color(hex: "F8F5FD"))
                                    .overlay(Capsule().stroke(Color(hex: "E1D8F2"), lineWidth: 1)))
                        }
                        .accessibilityIdentifier("fences.edit.\(place.id)")
                        if place.isHome {
                            Text("默认")
                                .font(.system(size: 12))
                                .foregroundColor(Color(hex: "786990"))
                                .padding(.horizontal, 6)
                        } else {
                            Button {
                                Task { await deletePlace(place) }
                            } label: {
                                Text("删除")
                                    .font(.system(size: 12))
                                    .foregroundColor(Color(hex: "C23838"))
                                    .padding(.horizontal, 10)
                                    .frame(minHeight: 28)
                                    .background(Capsule().fill(Color(hex: "FFF5F5"))
                                        .overlay(Capsule().stroke(Color(hex: "F2D4D4"), lineWidth: 1)))
                            }
                            .accessibilityIdentifier("fences.delete.\(place.id)")
                        }
                    }
                }
                .padding(.vertical, 12)
                if place.id != places.last?.id {
                    Rectangle().fill(Color(hex: "EEE9F4")).frame(height: 1)
                }
            }
        }
        .padding(.horizontal, 15)
        .background(
            RoundedRectangle(cornerRadius: GuardianTheme.cardCorner, style: .continuous)
                .fill(GuardianTheme.card)
                .overlay(RoundedRectangle(cornerRadius: GuardianTheme.cardCorner, style: .continuous)
                    .stroke(Color(hex: "E1D8F2"), lineWidth: 1))
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("fences.placeList")
    }

    /// 底部添加 / 非创建者提示（原型逐字）
    @ViewBuilder private var addOrHint: some View {
        if isCreator {
            let count = places.count
            Button {
                router.homePath.append(HomeRoute.placeEdit(placeID: nil, isHome: false))
            } label: {
                Text(PlaceForm.addButtonTitle(placesCount: count))
                    .font(.system(size: 15, weight: .medium))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 44)
                    .background(Capsule().fill(PlaceForm.canAdd(placesCount: count)
                                               ? GuardianTheme.primary : GuardianTheme.separator))
            }
            .disabled(!PlaceForm.canAdd(placesCount: count))
            .padding(.top, 6)
            .accessibilityIdentifier("fences.addPlace")
            Text("「家」是默认地点，可调整位置和半径，不能删除。最多可设置 5 个地点。")
                .font(.system(size: 12.5))
                .foregroundColor(GuardianTheme.textSecondary)
                .padding(.top, 6)
        } else {
            Text("可查看已设置的常用地点与地图范围，如需调整请联系建家家人修改。")
                .font(.system(size: 12.5))
                .foregroundColor(GuardianTheme.textSecondary)
                .padding(.top, 6)
        }
    }

    private func deletePlace(_ place: Place) async {
        guard PlaceForm.canDelete(isHome: place.isHome) else { return }
        do {
            let snap = try await familyService.deletePlace(id: place.id)
            selectedPlaceId = snap.places.first?.id
            router.showToast("已删除该常用地点")   // child.html toast 逐字
        } catch let error as APIError {
            router.showToast(error.message)   // 「「家」不能删除，可以修改位置和范围」等
        } catch {
            router.showToast("网络不给力，请稍后重试")   // 自拟
        }
    }
}
