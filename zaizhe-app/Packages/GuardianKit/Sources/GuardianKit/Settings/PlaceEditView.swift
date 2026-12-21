import Capabilities
import CoreKit
import GuardianCore
import SwiftUI

/// 地点编辑页（原型 fences 编辑态 + A9 POI 搜索；「家」名称锁定不可改、地址必填、半径 100/200/300/500）。
public struct PlaceEditView: View {
    @ObservedObject var router: AppRouter
    private let familyService: FamilyService
    private let mapService: any MapService
    private let mapViews: any MapViews
    /// 编辑既有地点（nil = 新增；isHome = 「家」，名称锁定「家」、可改位置地址半径）
    private let place: Place?
    private let isHome: Bool

    @State private var name: String
    @State private var address: String
    @State private var radius: Int
    @State private var center: MapCoordinate
    @State private var hasPickedCenter: Bool
    @State private var poiResults: [MapPlace] = []
    @State private var poiKeyword = ""
    @State private var addressManuallyEdited = false
    @State private var saving = false

    public init(familyService: FamilyService, mapService: any MapService, mapViews: any MapViews,
                router: AppRouter, place: Place?, isHome: Bool, initialCenter: MapCoordinate?) {
        self.familyService = familyService
        self.mapService = mapService
        self.mapViews = mapViews
        self.router = router
        self.place = place
        self.isHome = isHome
        _name = State(initialValue: place?.name ?? "")
        _address = State(initialValue: place?.address ?? "")
        _radius = State(initialValue: place?.radius ?? PlaceForm.defaultRadius)
        // 初始中心（R-47-2）：有坐标的地点以自身坐标为中心并视为已选点；新增 / 待设置
        // 坐标（「家」坐标空）→ 调用方按「家坐标 → 成员最新位置」回退的 initialCenter，
        // 都没有才落到自拟默认中心（此时未选点保存会被客户端拦截，R-47-1）。
        let resolved = place?.lat != nil && place?.lng != nil
            ? MapCoordinate(latitude: place!.lat!, longitude: place!.lng!)
            : (initialCenter ?? MapCoordinate(latitude: 39.90923, longitude: 116.397426))
        _center = State(initialValue: resolved)
        _hasPickedCenter = State(initialValue: place?.lat != nil)
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                mapCard
                formCard
                HStack(spacing: 10) {
                    Button {
                        if !router.homePath.isEmpty { router.homePath.removeLast() }
                    } label: {
                        Text("取消")
                    }
                    .buttonStyle(InviteSecondaryStyle())
                    Button {
                        Task { await save() }
                    } label: {
                        Text("保存地点")
                    }
                    .buttonStyle(InvitePrimaryStyle())
                    // 原型 child.html:1269：保存钮恒可点，空名称/地址由客户端校验出
                    // 「请填写地点名称和详细地址」toast——此前按有无选点禁用，该校验 toast
                    // 在新增页成为死路径（Task 47 模拟器实测与原型核对后修正）。
                    // 仅保留防双击的 saving 门。
                    .disabled(saving)
                    .accessibilityIdentifier("placeedit.save")
                }
                if let place, PlaceForm.canDelete(isHome: place.isHome) {
                    Button {
                        Task { await deletePlace() }
                    } label: {
                        Text("删除此地点")
                            .font(.system(size: 14))
                            .foregroundColor(Color(hex: "C23838"))
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: 42)
                            .background(
                                RoundedRectangle(cornerRadius: 999, style: .continuous)
                                    .fill(Color(hex: "FFF5F5"))
                                    .overlay(RoundedRectangle(cornerRadius: 999, style: .continuous)
                                        .stroke(Color(hex: "F2D4D4"), lineWidth: 1))
                            )
                    }
                    .accessibilityIdentifier("placeedit.delete")
                }
            }
            .padding(.horizontal, GuardianTheme.hMargin)
            .padding(.top, 8)
            // R-48-11（X-地点编辑 · 新增/编辑家 对照 B 级）：按钮组下方补安全区留白——
            // 底部间距提高到 home-indicator 安全区基线 34pt（inset 由滚动视图自动叠加，
            // 不与系统 inset 重复计）。本页唯一改动，不碰任何交互逻辑（R-47-1/R-47-2）。
            .padding(.bottom, 34)
        }
        .background(GuardianTheme.background.ignoresSafeArea())
        .navigationTitle(isHome ? "编辑常用地点" : (place == nil ? "添加常用地点" : "编辑常用地点"))
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("placeedit.root")
    }

    /// 地图卡（editable fenceMap：点按/拖动改中心；地址自动逆地理填入可改）。
    /// 地图不可用（--ui-test / 高德 Key 未配置 → NullMapViews「地图服务未就绪」占位）时：
    /// 选不了中心——新增 / 待设置坐标的地点未选点就保存会被客户端拦截
    /// （toast「请在地图上选择地点位置」，R-47-1，不落到默认中心）；
    /// 编辑已有坐标的地点时沿用原坐标可保存（服务端 places.py:97 同口径）。
    private var mapCard: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .topLeading) {
                mapViews.fenceMap(center: center,
                                  radiusMeters: Double(radius),
                                  editable: true,
                                  onCenterChanged: { newCenter in
                                      center = newCenter
                                      hasPickedCenter = true
                                      if !addressManuallyEdited {
                                          Task { await fillAddress(from: newCenter) }
                                      }
                                  })
                .frame(height: 166)
                Text("点击地图调整围栏中心点")
                    .font(.system(size: 11.5))
                    .foregroundColor(GuardianTheme.textPurple)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(GuardianTheme.card))
                    .padding(10)
                    .allowsHitTesting(false)
            }
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(name.isEmpty ? "未命名地点" : name)
                        .font(.system(size: 14.5, weight: .medium))
                        .foregroundColor(GuardianTheme.textPrimary)
                    Text(address.isEmpty ? "请在下方填写详细地址或搜索地点" : address)
                        .font(.system(size: 12.5))
                        .foregroundColor(GuardianTheme.textSecondary)
                        .lineLimit(1)
                }
                Spacer()
                Text(PlaceForm.radiusBadge(radius))
                    .font(.system(size: 12))
                    .foregroundColor(GuardianTheme.textPurple)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(GuardianTheme.lightPurple))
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
        .accessibilityIdentifier("placeedit.mapCard")
    }

    /// 表单卡（名称 / 地址 / 搜索地点 / 半径；文案逐字原型 + A9 搜索行自拟）
    private var formCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                Text("地点名称（如：家、公园、菜市场）")   // 逐字原型 child.html:1235
                    .font(.system(size: 13))
                    .foregroundColor(GuardianTheme.textSecondary)
                TextField("请输入地点名称", text: Binding(
                    get: { name },
                    set: { name = String($0.prefix(12)) }
                ))
                .disabled(isHome)
                .font(.system(size: 14.5))
                .foregroundColor(GuardianTheme.textPrimary)
                .padding(.horizontal, 12)
                .frame(minHeight: 40)
                .background(fieldBackground)
                .accessibilityIdentifier("placeedit.nameField")
            }
            VStack(alignment: .leading, spacing: 5) {
                Text("地点详细地址")
                    .font(.system(size: 13))
                    .foregroundColor(GuardianTheme.textSecondary)
                TextField("请输入街道、小区或门牌号", text: Binding(
                    get: { address },
                    set: {
                        address = String($0.prefix(40))
                        addressManuallyEdited = true
                    }
                ))
                .font(.system(size: 14.5))
                .foregroundColor(GuardianTheme.textPrimary)
                .padding(.horizontal, 12)
                .frame(minHeight: 40)
                .background(fieldBackground)
                .accessibilityIdentifier("placeedit.addressField")
            }
            VStack(alignment: .leading, spacing: 5) {
                Text("搜索地点")
                    .font(.system(size: 13))
                    .foregroundColor(GuardianTheme.textSecondary)   // A9：自拟 label
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundColor(GuardianTheme.textSecondary)
                    TextField("输入关键字，如菜市场、公园", text: $poiKeyword)
                        .font(.system(size: 14.5))
                        .submitLabel(.search)
                        .task(id: poiKeyword) {
                            await searchPOI()
                        }
                }
                .padding(.horizontal, 12)
                .frame(minHeight: 40)
                .background(fieldBackground)
                .accessibilityIdentifier("placeedit.searchField")
                ForEach(poiResults) { result in
                    Button {
                        name = isHome ? PlaceForm.homeName : result.name
                        address = result.address
                        addressManuallyEdited = false
                        center = MapCoordinate(latitude: result.latitude, longitude: result.longitude)
                        hasPickedCenter = true
                        poiResults = []
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(result.name)
                                .font(.system(size: 14, weight: .medium))
                                .foregroundColor(GuardianTheme.textPrimary)
                            Text(result.address)
                                .font(.system(size: 12.5))
                                .foregroundColor(GuardianTheme.textSecondary)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 8)
                    }
                    .accessibilityIdentifier("placeedit.poi.\(result.id)")
                }
            }
            VStack(alignment: .leading, spacing: 5) {
                Text("围栏提醒半径")
                    .font(.system(size: 13))
                    .foregroundColor(GuardianTheme.textSecondary)
                HStack(spacing: 7) {
                    ForEach(PlaceForm.allowedRadii, id: \.self) { value in
                        Button {
                            radius = value
                        } label: {
                            Text("\(value) 米")
                                .font(.system(size: 12.5, weight: radius == value ? .medium : .regular))
                                .foregroundColor(radius == value ? .white : GuardianTheme.textSecondary)
                                .padding(.horizontal, 12)
                                .frame(minHeight: 32)
                                .background(
                                    Capsule().fill(radius == value ? GuardianTheme.primary : GuardianTheme.card)
                                        .overlay(Capsule().stroke(Color(hex: "E1D8F2"), lineWidth: 1))
                                )
                        }
                        .accessibilityIdentifier("placeedit.radius.\(value)")
                    }
                    Spacer()
                }
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: GuardianTheme.cardCorner, style: .continuous)
                .fill(GuardianTheme.card)
                .overlay(RoundedRectangle(cornerRadius: GuardianTheme.cardCorner, style: .continuous)
                    .stroke(Color(hex: "E1D8F2"), lineWidth: 1))
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("placeedit.formCard")
    }

    private var fieldBackground: some View {
        RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(Color(hex: "F8F5FD"))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color(hex: "E1D8F2"), lineWidth: 1))
    }

    // MARK: 动作

    /// POI 关键字搜索（MapService；空关键字清结果；失败静默——搜索是辅助路径）。
    /// 并发防护（裁定）：`.task(id:)` 在输入变化时自动取消上一次任务，这里再在写回前
    /// 校验任务未被取消、关键词仍与发起时一致——被取消任务的迟到结果一律丢弃，
    /// 防「旧结果覆盖新输入」（Task 30 修复轮 M1 的服务端身份校验只保证不串请求）。
    private func searchPOI() async {
        let keyword = poiKeyword.trimmingCharacters(in: .whitespaces)
        guard keyword.count >= 2 else {
            poiResults = []
            return
        }
        let results = (try? await mapService.searchPOI(keyword: keyword, near: center, city: nil)) ?? []
        guard !Task.isCancelled,
              poiKeyword.trimmingCharacters(in: .whitespaces) == keyword else { return }
        poiResults = results
    }

    /// 逆地理自动填地址（MapService.reGeocode；formattedAddress 可改）
    private func fillAddress(from coordinate: MapCoordinate) async {
        guard !addressManuallyEdited, mapService.isAvailable else { return }
        if let geocode = try? await mapService.reGeocode(latitude: coordinate.latitude,
                                                         longitude: coordinate.longitude) {
            address = geocode.formattedAddress
        }
    }

    /// 保存（/family/places/save；客户端校验顺序：名称 / 地址（原型两条）→ 未选点
    /// （R-47-1：无确定坐标且未在地图 / 搜索结果里选过点 → toast 服务端
    /// places.py:89 文案逐字，不发请求）；成功 toast child.html 逐字）
    private func save() async {
        let hasCoordinates = place?.lat != nil && place?.lng != nil
        for problem in PlaceForm.prevalidate(name: name, address: address, isHome: isHome,
                                             hasCoordinates: hasCoordinates,
                                             hasPickedCenter: hasPickedCenter) {
            router.showToast(PlaceForm.toast(for: problem))
            return
        }
        guard !saving else { return }
        saving = true
        defer { saving = false }
        let request = PlaceSaveRequest(
            id: place?.id,
            name: isHome ? PlaceForm.homeName : name.trimmingCharacters(in: .whitespacesAndNewlines),
            address: address.trimmingCharacters(in: .whitespacesAndNewlines),
            lat: center.latitude,
            lng: center.longitude,
            radius: radius)
        do {
            _ = try await familyService.savePlace(request)
            router.showToast("已保存常用地点")   // child.html toast 逐字
            if !router.homePath.isEmpty { router.homePath.removeLast() }
        } catch let error as APIError {
            router.showToast(error.message)   // 「已有同名地点，请换个名称」「提醒范围仅支持…」等
        } catch {
            router.showToast("网络不给力，请稍后重试")   // 自拟
        }
    }

    /// 删除（/family/places/delete；「家」客户端拦截 + 服务端兜底）
    private func deletePlace() async {
        guard let place else { return }
        guard PlaceForm.canDelete(isHome: place.isHome) else { return }
        do {
            _ = try await familyService.deletePlace(id: place.id)
            router.showToast("已删除该常用地点")   // child.html toast 逐字
            if !router.homePath.isEmpty { router.homePath.removeLast() }
        } catch let error as APIError {
            router.showToast(error.message)
        } catch {
            router.showToast("网络不给力，请稍后重试")   // 自拟
        }
    }
}
