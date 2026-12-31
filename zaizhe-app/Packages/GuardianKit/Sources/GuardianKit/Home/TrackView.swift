import Capabilities
import CoreKit
import GuardianCore
import SwiftUI

/// 位置与今日轨迹（V4.12.6 地点汇总：只展示北京时间当天的记录；地图与「今日行程」
/// 共用服务端同一份 visits / itineraryEdges）。
/// 骨架 = 导航栏 + 居中灰色副标题 + 地图（右侧 ＋/−/定位控件；吃掉剩余高度）+ 白色底部面板
/// （「今日行程」两列行：地名 + 时间段 | 停留/活动 + 时长；按开始时间倒序；最大半屏高、内部滚动）。
/// V4.12.6：列表不再出现「移动 N 分钟」「位置记录」「0 分钟单点」——只有 ≥ 10 分钟的停留与
/// 可信连续活动；点停留聚焦代表点、点活动高亮该时段路段并包络，再点一次取消；准星回最新位置。
/// 旧服务端（无 visits）退回 V4.12.5 的 sections / strokes 渲染。
public struct TrackView: View {
    @ObservedObject var router: AppRouter
    /// 保留：接口签名按前序计划冻结（本页未消费——锁态由入口 LockBlockView 承担；审查 M-4）
    private let entitlement: any EntitlementReading
    private let mapViews: any MapViews
    /// 测试反馈（12.22 表 row=25）：围栏外最新位置逆地理成具体地址（服务端 placeName
    /// 只覆盖围栏内；围栏外由客户端查高德，失败静默保持空行）
    private let mapService: any MapService
    private let memberName: String
    /// 快照里的全部已保存地点（含「家」）：停留/位置记录按中心坐标匹配地名，移动行显示「起点 → 终点」
    private let places: [Place]
    /// 保留：接口签名按前序计划冻结；本页只读 `snapshot?.family.id` 做家庭校验（V4.12.5 L07）
    private let familyService: FamilyService
    @StateObject private var model: TrackModel
    @State private var now: Millis = 0
    /// 围栏外逆地理地址（按 latest 坐标缓存；坐标变化才重查）
    @State private var outsideAddress: String?
    @State private var outsideAddressKey: String?
    /// 地图相机指令（Task 48 收尾修复 C-1：＋／−／准星钮 → camera 指令 →
    /// 实现侧缩放 ±1 与回中；Null / 门控占位不消费、按钮保持可点）
    @State private var camera = TrackCameraState()
    @Environment(\.scenePhase) private var scenePhase

    public init(familyService: FamilyService, entitlement: any EntitlementReading,
                mapViews: any MapViews, mapService: any MapService, router: AppRouter,
                userId: Int, memberName: String, places: [Place]) {
        self.entitlement = entitlement
        self.mapViews = mapViews
        self.mapService = mapService
        self.router = router
        self.familyService = familyService
        self.memberName = memberName
        self.places = places
        _model = StateObject(wrappedValue: TrackModel(familyService: familyService, userId: userId,
                                                       familyId: familyService.snapshot?.family.id ?? 0,
                                                       mapService: mapService))
    }

    public var body: some View {
        VStack(spacing: 0) {
            navBar
            GeometryReader { proxy in
                VStack(spacing: 0) {
                    subtitle
                    mapArea
                        // 测试反馈（12.28 表 row=54）：轨迹信息过多时地图被挤成一条——此前整页一个
                        // ScrollView，地图 `.frame(maxHeight: .infinity)` 在滚动内容里拿不到高度、
                        // 按固有尺寸塌缩。改为地图 / 列表上下分栏：地图吃掉列表上限之外的全部剩余
                        // 高度（保底 220），「今日行程」列表设最大高度（视口一半），超出列表内部滚动。
                        .frame(minHeight: 220, maxHeight: .infinity)
                    infoPanel
                        // 列表最大高度 = 视口的一半；内容不足时按内容高
                        .frame(maxHeight: max(160, proxy.size.height * 0.5))
                }
            }
        }
        .background(GuardianTheme.background.ignoresSafeArea())
        // 页面用原型 child.html track 的自绘返回（track.back），隐藏系统导航栏返回，
        // 避免双返回并存（审查 I-1，比照 ParentFeedView 审查 M-7 的同款处理）
        .navigationBarBackButtonHidden(true)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("track.root")
        .task {
            now = Int64(Date().timeIntervalSince1970 * 1000)
            await model.refresh()
            await resolveOutsideAddressIfNeeded()
            model.startPolling()
        }
        // V4.12.5 L 组 L03 / L06 / L07：家庭变化（被移出 / 家庭删除 / 切换）→ 原家庭位置、行程
        // 立即不可读，清缓存并退出本页，不把原家庭数据留给新家庭
        .onChange(of: router.familyStateVersion) { _ in
            guard familyService.snapshot?.family.id != model.familyId else { return }
            model.invalidate()
            if !router.homePath.isEmpty { router.homePath.removeLast() }
        }
        .onChange(of: model.result?.latest?.ts) { _ in
            // 轮询拉到更新的最新位置：坐标可能变了，补查围栏外地址
            Task { await resolveOutsideAddressIfNeeded() }
        }
        .onDisappear { model.stopPolling() }
        .onChange(of: scenePhase) { phase in
            handleScenePhase(phase)
        }
    }

    /// 前后台切换：回前台先验证日界（TR09）再刷新并恢复轮询；退后台停轮询（R-rt-1）
    private func handleScenePhase(_ phase: ScenePhase) {
        guard phase == .active else {
            model.stopPolling()
            return
        }
        Task { @MainActor in
            let key = TimeText.dayKey(Int64(Date().timeIntervalSince1970 * 1000))
            if let server = model.result?.serverTime, TimeText.dayKey(server) != key {
                model.clearForNewDay()
            }
            await model.refresh()
            model.startPolling()
        }
    }

    /// 导航栏（自绘返回 + 居中标题；与改版前一致）
    private var navBar: some View {        HStack {
            Button {
                if !router.homePath.isEmpty { router.homePath.removeLast() }
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundColor(GuardianTheme.textPurple)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(GuardianTheme.card))
                    .overlay(Circle().stroke(Color(hex: "E1D8F2"), lineWidth: 1))
            }
            .accessibilityIdentifier("track.back")
            Spacer()
            Text(TrackInfoText.navTitle(memberName: memberName))
                .font(.system(size: 17, weight: .medium))
                .foregroundColor(GuardianTheme.textPrimary)
                .lineLimit(1)
            Spacer()
            Color.clear.frame(width: 40, height: 40)
        }
        .padding(.horizontal, GuardianTheme.hMargin)
        .padding(.vertical, 8)
    }

    /// 副标题（原型 `#ranges`：导航栏下方**居中灰色说明条**，审核稿 21 A-1）
    private var subtitle: some View {
        Text(TrackInfoText.rangeBar(pointCount: model.result?.points.count ?? 0))
            .font(.system(size: 13))
            .foregroundColor(GuardianTheme.textSecondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
    }

    // MARK: 地图（全出血；V4.12.3 TR05：按 strokes 着色——首次浅紫、第二次加深、
    // 第三次起固定；几何重叠不合并业务记录。蓝点口径不变：本页展示所选父母成员的
    // 轨迹与最新位置，查看者本机不出蓝点）

    private var mapArea: some View {
        ZStack(alignment: .bottomTrailing) {
            // V4.12.5 L 组 L03：无有效位置（latest == nil，含撤权 / 关定位 / 失联）→ 不出旧地图与轨迹，
            // 统一提示（多原因同一文案）；「重新获取」重拉 track（同一轮只发一次：refreshing 守卫）。
            if model.result != nil, model.result?.latest == nil {
                LocationUnavailableCard(memberName: memberName, height: 260,
                                        retrying: model.loading) {
                    Task { await model.refresh() }
                }
            } else {
                // TR08：回到当前位置 = 取消选中，回被查看家长最新可用位置
                let latest = model.result?.latest.map { MapCoordinate(latitude: $0.lat, longitude: $0.lng) }
                let highlighted = model.hasItinerary ? model.highlightedEdgeIndexes : model.highlightedStrokeIndexes
                mapViews.trackMap(segments: mapSegments, latest: latest,
                                  camera: MapCameraRequest(camera),
                                  highlightedSegmentIndexes: highlighted.isEmpty ? nil : highlighted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay(alignment: .bottomLeading) {
                        if latest != nil {
                            trackLegend
                        }
                    }
                mapTools
            }
        }
    }

    /// 地图折线：V4.12.6 优先用 itineraryEdges（带重复级别着色，未证实的越界候选已由服务端剔除）；
    /// 旧服务端无 edges 时退回 V4.12.3 strokes → segments 深紫单色
    private var mapSegments: [MapTrackSegment] {
        if model.hasItinerary, let edges = model.result?.itineraryEdges, !edges.isEmpty {
            return edges.map { e in
                MapTrackSegment(points: [
                    MapCoordinate(latitude: e.fromLat, longitude: e.fromLng),
                    MapCoordinate(latitude: e.toLat, longitude: e.toLng),
                ], level: e.level.rawValue)
            }
        }
        if let strokes = model.result?.strokes, !strokes.isEmpty {
            return strokes.map { stroke in
                MapTrackSegment(points: [
                    MapCoordinate(latitude: stroke.fromLat, longitude: stroke.fromLng),
                    MapCoordinate(latitude: stroke.toLat, longitude: stroke.toLng),
                ], level: stroke.level.rawValue)
            }
        }
        return (model.result?.segments ?? []).map { chunk in
            MapTrackSegment(points: chunk.map { MapCoordinate(latitude: $0.lat, longitude: $0.lng) })
        }
    }

    /// 地图图例（12.28 表 row 42 第 2 条「红色、绿色的坐标点是什么意思」）：
    /// 绿点 = 今日轨迹起点，红点 = 家人最新位置（与地图标注配色一致）。
    private var trackLegend: some View {
        HStack(spacing: 10) {
            HStack(spacing: 4) {
                Circle().fill(Color(hex: "34A853")).frame(width: 8, height: 8)
                Text("起点")
            }
            HStack(spacing: 4) {
                Circle().fill(Color(hex: "E53935")).frame(width: 8, height: 8)
                Text("最新位置")
            }
        }
        .font(.system(size: 12))
        .foregroundColor(GuardianTheme.textSecondary)
        .padding(.horizontal, 10)
        .frame(minHeight: 28)
        .background(Capsule().fill(GuardianTheme.card.opacity(0.95)))
        .overlay(Capsule().stroke(GuardianTheme.separator, lineWidth: 1))
        .shadow(color: .black.opacity(0.08), radius: 3, y: 1)
        .padding(.leading, 12)
        .padding(.bottom, 14)
        .accessibilityIdentifier("track.legend")
    }

    /// 地图右侧控件（原型 `.maptools`：＋／−／定位准星三个白色圆钮；审核稿 21 A-3）
    private var mapTools: some View {
        VStack(spacing: 7) {
            toolButton(symbol: "plus", label: "放大地图", identifier: "track.zoomIn") {
                camera.perform(.zoomIn)
            }
            toolButton(symbol: "minus", label: "缩小地图", identifier: "track.zoomOut") {
                camera.perform(.zoomOut)
            }
            toolButton(symbol: "scope", label: "回到家人最新位置", identifier: "track.recenter") {
                model.clearSelection()               // TR08 / T17：取消选中，回最新位置
                camera.perform(.recenter)
            }
        }
        .padding(.trailing, 12)
        .padding(.bottom, 14)
    }

    private func toolButton(symbol: String, label: String, identifier: String,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .medium))
                .foregroundColor(GuardianTheme.textPurple)
                .frame(width: 36, height: 36)
                .background(Circle().fill(GuardianTheme.card))
                .overlay(Circle().stroke(GuardianTheme.separator, lineWidth: 1))
                .shadow(color: .black.opacity(0.10), radius: 3, y: 1)
        }
        .accessibilityIdentifier(identifier)
        .accessibilityLabel(label)
    }

    // MARK: 白色底部信息面板（地点名 + 地址行 + 分隔线 + 图例汇总行 +
    // 「今日行程」列表——V4.12.3 TR07）

    private var infoPanel: some View {
        VStack(alignment: .leading, spacing: 3) {
            VStack(alignment: .leading, spacing: 3) {
                Text(placeLine)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundColor(GuardianTheme.textPrimary)
                if !addressLine.isEmpty, let latest = model.result?.latest {
                    Text("\(addressLine) · \(TimeText.locationFreshness(latest.ts, now: freshnessBase))")
                        .font(.system(size: 13))
                        .foregroundColor(GuardianTheme.textSecondary)
                }
                if model.loadFailed, model.result == nil {
                    Text("轨迹加载失败，下拉重试")
                        .font(.system(size: 13))
                        .foregroundColor(GuardianTheme.textSecondary)
                }
                HStack(spacing: 6) {
                    Rectangle()
                        .fill(GuardianTheme.primary)
                        .frame(width: 17, height: 2)   // 原型线段图例（.keyline::before，审核稿 21 B-5）
                    // V4.12.5 T01/T16：不再出记录点计数；左列只放「今日行程」
                    Spacer()
                    Text(TrackInfoText.itineraryTitle)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(GuardianTheme.textPurple)
                        .padding(.horizontal, 2)
                        .frame(minHeight: 28)
                        .accessibilityIdentifier("track.itineraryTitle")
                }
                .padding(.top, 6)
            }
            .padding(.horizontal, 17)
            .padding(.top, 13)
            // row=54：行程列表内部滚动（整体 maxHeight 由 body 的分栏给），超出不挤地图；
            // 下拉刷新从列表区触发（页面不再整体滚动）
            ScrollView {
                itineraryList
                    .padding(.horizontal, 17)
                    .padding(.bottom, 11)
            }
            .refreshable { await model.refresh() }
            .accessibilityIdentifier("track.itineraryScroll")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(GuardianTheme.card)
        .overlay(alignment: .top) {
            Rectangle().fill(GuardianTheme.separator).frame(height: 1)   // 原型 .mapcard border-top
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("track.infoCard")
    }

    /// 今日行程列表（V4.12.6：服务端 visits，按开始时间倒序；两列行：点停留聚焦代表点、
    /// 点活动高亮并包络，再点一次取消；无右箭头 / 无弹层 / 无坐标）。
    /// 旧服务端（无 visits）退回 V4.12.5 sections 渲染。
    private var itineraryList: some View {
        VStack(alignment: .leading, spacing: 0) {
            if model.hasItinerary {
                let rows = model.itinerary
                if rows.isEmpty {
                    Text(model.result == nil ? "" : "今日暂无行程")
                        .font(.system(size: 13))
                        .foregroundColor(GuardianTheme.textSecondary)
                        .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                        .accessibilityIdentifier("track.itinerary.empty")
                } else {
                    ForEach(rows, id: \.id) { visit in
                        visitRow(visit)
                        Rectangle().fill(Color(hex: "EEE9F4")).frame(height: 1)
                    }
                }
            } else {
                let rows = model.legacySections
                if rows.isEmpty {
                    Text(model.result == nil ? "" : "今日暂无行程")
                        .font(.system(size: 13))
                        .foregroundColor(GuardianTheme.textSecondary)
                        .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                        .accessibilityIdentifier("track.itinerary.empty")
                } else {
                    ForEach(rows, id: \.self) { section in
                        itineraryRow(section)
                        Rectangle().fill(Color(hex: "EEE9F4")).frame(height: 1)
                    }
                }
            }
        }
    }

    /// V4.12.6 两列行：左 = 图标 + 地名 + 时间段；右 = 「停留 / 活动 X」；选中行浅紫底
    private func visitRow(_ visit: TrackVisit) -> some View {
        let selected = TrackSelection.key(visit) == model.selectedKey
        let title = TrackInfoText.visitTitle(model.displayName(for: visit))
        let trailing = TrackInfoText.visitTrailing(kind: visit.kind, durationMs: visit.durationMs)
        return Button {
            select(visit)
        } label: {
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: visit.kind == .stay ? "house.fill" : "figure.walk")
                    .font(.system(size: 14))
                    .foregroundColor(GuardianTheme.primary)
                    .frame(width: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(GuardianTheme.textPrimary)
                        .lineLimit(1)
                    Text(TrackInfoText.sectionTime(start: visit.start, end: visit.end))
                        .font(.system(size: 12))
                        .foregroundColor(GuardianTheme.textSecondary)
                }
                Spacer(minLength: 8)
                Text(trailing)
                    .font(.system(size: 12.5))
                    .foregroundColor(GuardianTheme.textSecondary)
                    .lineLimit(1)
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 6)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(selected ? GuardianTheme.lightPurple : Color.clear)
            )
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(TrackInfoText.visitRow(visit, displayName: model.displayName(for: visit)))
        .accessibilityIdentifier("track.itinerary.row.\(visit.start)")
    }

    /// V4.12.6 联动：停留 → 聚焦代表点（固定锚点）；活动 → 高亮该时段路段并包络；再点一次取消
    private func select(_ visit: TrackVisit) {
        if TrackSelection.key(visit) == model.selectedKey {
            model.clearSelection()
            return
        }
        model.toggle(visit)
        switch visit.kind {
        case .stay:
            camera.perform(.focus(lat: visit.lat, lng: visit.lng))
        case .activity:
            let pts = TrackSelection.fitPoints(for: visit, edges: model.result?.itineraryEdges ?? [])
            if !pts.isEmpty {
                camera.perform(.fit(points: pts))
            } else {
                camera.perform(.focus(lat: visit.lat, lng: visit.lng))
            }
        }
    }

    /// 旧服务端兼容：V4.12.5 两列行（停留 / 移动 / 位置记录）
    private func itineraryRow(_ section: TrackSection) -> some View {
        let selected = TrackSelection.key(section) == model.selectedKey
        let context = model.moveTitleContext(for: section, places: places)
        let title = TrackInfoText.sectionTitle(kind: section.kind,
                                               placeName: model.placeName(for: section, places: places),
                                               fromPlaceName: context.from, toPlaceName: context.to)
        let trailing = TrackInfoText.sectionTrailing(kind: section.kind, durationMs: section.durationMs)
        return Button {
            select(section)
        } label: {
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: section.kind == .stay ? "house.fill"
                        : section.kind == .move ? "arrow.triangle.turn.up.right.diamond.fill" : "circle")
                    .font(.system(size: 14))
                    .foregroundColor(section.kind == .observation ? GuardianTheme.textSecondary : GuardianTheme.primary)
                    .frame(width: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(GuardianTheme.textPrimary)
                        .lineLimit(1)
                    Text(TrackInfoText.sectionTime(start: section.start, end: section.end))
                        .font(.system(size: 12))
                        .foregroundColor(GuardianTheme.textSecondary)
                }
                Spacer(minLength: 8)
                Text(trailing)
                    .font(.system(size: 12.5))
                    .foregroundColor(GuardianTheme.textSecondary)
                    .lineLimit(1)
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 6)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(selected ? GuardianTheme.lightPurple : Color.clear)
            )
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(TrackInfoText.sectionRow(kind: section.kind, start: section.start, end: section.end,
                                                    durationMs: section.durationMs, placeName: title,
                                                    fromPlaceName: nil, toPlaceName: nil))
        .accessibilityIdentifier("track.itinerary.row.\(section.start)")
    }

    /// 旧服务端兼容：V4.12.5 T17 联动
    private func select(_ section: TrackSection) {
        if TrackSelection.key(section) == model.selectedKey {
            model.clearSelection()
            return
        }
        model.toggle(section)
        switch section.kind {
        case .stay, .observation:
            if let p = TrackSelection.focusPoint(for: section, points: model.result?.points ?? []) {
                camera.perform(.focus(lat: p.lat, lng: p.lng))
            }
        case .move:
            let pts = TrackSelection.fitPoints(for: section, points: model.result?.points ?? [])
                .map { TrackCameraPoint(lat: $0.lat, lng: $0.lng) }
            if !pts.isEmpty {
                camera.perform(.fit(points: pts))
            }
        }
    }

    /// 最新位置所在地点名（latest = nil → 「位置待设置」；placeName 为空 = 在所有围栏之外 →
    /// 显示「在外」）。
    /// 测试反馈（12.29 表 row=49 第 2 条）：此前在外时回退「家」名——测试员把家围栏设在西安、
    /// 父母在徐州，面板却写「家」+ 徐州地址，自相矛盾。围栏外就是「在外」，不再借用家名。
    private var placeLine: String {
        guard let latest = model.result?.latest else {
            return model.result == nil ? "位置待设置" : LocationAvailabilityPolicy.unavailableTitle(memberName: memberName)
        }
        if !latest.placeName.isEmpty { return latest.placeName }
        return "在外"
    }

    /// 地址行（围栏内 = 服务端 placeName；围栏外 = 客户端逆地理地址；都没有 → 空串不渲染）
    private var addressLine: String {
        if let p = model.result?.latest?.placeName, !p.isEmpty { return p }
        return outsideAddress ?? ""
    }

    /// 围栏外最新位置逆地理（row=25）：只在 placeName 为空、地图服务可用、坐标变化时查一次
    private func resolveOutsideAddressIfNeeded() async {
        guard let latest = model.result?.latest, latest.placeName.isEmpty,
              mapService.isAvailable else { return }
        let key = "\(latest.lat),\(latest.lng)"
        guard key != outsideAddressKey else { return }
        outsideAddressKey = key
        if let g = try? await mapService.reGeocode(latitude: latest.lat, longitude: latest.lng),
           !g.formattedAddress.isEmpty {
            outsideAddress = g.formattedAddress
        }
    }

    /// 鲜度时间基准（审查 M-2 取舍：用 `TrackResult.serverTime` 而非补刷本地 `now`）
    private var freshnessBase: Millis {
        model.result?.serverTime ?? now
    }
}
