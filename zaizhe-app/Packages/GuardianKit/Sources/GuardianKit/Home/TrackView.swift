import Capabilities
import CoreKit
import GuardianCore
import SwiftUI

/// 位置与今日轨迹（V4.12.3 今日轨迹专项：只展示北京时间当天的记录；地图与「今日行程」
/// 共用服务端同一份 sections / strokes）。
/// 骨架 = 导航栏 + 居中灰色副标题 + 全出血地图（右侧 ＋/−/定位控件）+ 白色底部面板
/// （图例汇总行 + 「今日行程」列表：按本段结束时间倒序，点行聚焦该段并展开时间明细）。
public struct TrackView: View {
    @ObservedObject var router: AppRouter
    /// 保留：接口签名按前序计划冻结（本页未消费——锁态由入口 LockBlockView 承担；审查 M-4）
    private let entitlement: any EntitlementReading
    private let mapViews: any MapViews
    /// 测试反馈（12.22 表 row=25）：围栏外最新位置逆地理成具体地址（服务端 placeName
    /// 只覆盖围栏内；围栏外由客户端查高德，失败静默保持空行）
    private let mapService: any MapService
    private let memberName: String
    private let homePlace: Place?
    @StateObject private var model: TrackModel
    @State private var now: Millis = 0
    /// 行程明细弹层
    @State private var showSectionDetail = false
    /// 围栏外逆地理地址（按 latest 坐标缓存；坐标变化才重查）
    @State private var outsideAddress: String?
    @State private var outsideAddressKey: String?
    /// 地图相机指令（Task 48 收尾修复 C-1：＋／−／准星钮 → camera 指令 →
    /// 实现侧缩放 ±1 与回中；Null / 门控占位不消费、按钮保持可点）
    @State private var camera = TrackCameraState()
    @Environment(\.scenePhase) private var scenePhase

    public init(familyService: FamilyService, entitlement: any EntitlementReading,
                mapViews: any MapViews, mapService: any MapService, router: AppRouter,
                userId: Int, memberName: String, homePlace: Place?) {
        self.entitlement = entitlement
        self.mapViews = mapViews
        self.mapService = mapService
        self.router = router
        self.memberName = memberName
        self.homePlace = homePlace
        _model = StateObject(wrappedValue: TrackModel(familyService: familyService, userId: userId))
    }

    public var body: some View {
        VStack(spacing: 0) {
            navBar
            GeometryReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        subtitle
                        mapArea
                        infoPanel
                    }
                    // 内容不足一屏时撑满视口（原型 .mapstage flex:1：地图吃掉副标题与
                    // 白色面板之间的全部空间），超出则照常滚动；下拉刷新照常可用
                    .frame(minHeight: proxy.size.height)
                }
                .refreshable { await model.refresh() }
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
        .onChange(of: model.result?.latest?.ts) { _ in
            // 轮询拉到更新的最新位置：坐标可能变了，补查围栏外地址
            Task { await resolveOutsideAddressIfNeeded() }
        }
        .onDisappear { model.stopPolling() }
        .onChange(of: scenePhase) { phase in
            handleScenePhase(phase)
        }
        .sheet(isPresented: $showSectionDetail) {
            sectionDetailSheet
                .sheetOpaquePanel()   // 本地弹层不经 RootView 宿主，实底白面板各自调用（R-48-11 口径统一）
                .presentationDetents([.medium, .large])
                .trackedLocalSheet(router)   // 本地弹层在屏登记（Task 41 补口：警示层延后依据）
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
            // TR08：回到当前位置 = 取消历史选中，回被查看家长最新可用位置
            let latest = model.result?.latest.map { MapCoordinate(latitude: $0.lat, longitude: $0.lng) }
            mapViews.trackMap(segments: mapSegments, latest: latest,
                              camera: MapCameraRequest(camera))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            mapTools
        }
    }

    /// 地图折线：优先用 V4.12.3 的 strokes（带重复级别着色）；旧服务端无 strokes 时
    /// 退回 segments 深紫单色
    private var mapSegments: [MapTrackSegment] {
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
                model.selectedPointId = nil          // TR08：取消历史选中
                model.expandedSection = nil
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
                Text(model.summary(now: now))
                    .font(.system(size: 13))
                    .foregroundColor(GuardianTheme.textSecondary)
                Spacer()
                Text(TrackInfoText.itineraryTitle)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(GuardianTheme.textPurple)
                    .padding(.horizontal, 2)
                    .frame(minHeight: 28)
                    .accessibilityIdentifier("track.itineraryTitle")
            }
            .padding(.top, 6)
            .overlay(alignment: .top) {
                Rectangle().fill(Color(hex: "EEE9F4")).frame(height: 1)   // 原型色，无对应令牌
            }
            itineraryList
        }
        .padding(.horizontal, 17)
        .padding(.top, 13)
        .padding(.bottom, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(GuardianTheme.card)
        .overlay(alignment: .top) {
            Rectangle().fill(GuardianTheme.separator).frame(height: 1)   // 原型 .mapcard border-top
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("track.infoCard")
    }

    /// 今日行程列表（TR07：按 end 倒序；点停留聚焦该位置，点移动聚焦该段范围；
    /// 进入明细可按时间选择每次有效定位）
    private var itineraryList: some View {
        VStack(alignment: .leading, spacing: 0) {
            let rows = model.itinerary
            if rows.isEmpty {
                Text(model.result == nil ? "" : "今日暂无行程")
                    .font(.system(size: 13))
                    .foregroundColor(GuardianTheme.textSecondary)
                    .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                    .accessibilityIdentifier("track.itinerary.empty")
            } else {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, section in
                    Button {
                        model.expandedSection = section
                        showSectionDetail = true
                    } label: {
                        HStack(spacing: 8) {
                            Circle()
                                .fill(section.kind == .stay ? GuardianTheme.primary
                                      : section.kind == .move ? Color(hex: "B09ADE") : GuardianTheme.separator)
                                .frame(width: 8, height: 8)
                            Text(TrackInfoText.sectionRow(kind: section.kind, start: section.start,
                                                          end: section.end, durationMs: section.durationMs,
                                                          placeName: model.placeName(for: section, homePlace: homePlace)))
                                .font(.system(size: 14))
                                .foregroundColor(GuardianTheme.textPrimary)
                                .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundColor(GuardianTheme.textSecondary)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("track.itinerary.row.\(section.start)")
                    Rectangle().fill(Color(hex: "EEE9F4")).frame(height: 1)
                }
            }
        }
    }

    /// 最新位置所在地点名（latest = nil → 「位置待设置」；placeName 为空 = 在所有围栏之外 →
    /// 显示「在外」）。
    /// 测试反馈（12.29 表 row=49 第 2 条）：此前在外时回退「家」名——测试员把家围栏设在西安、
    /// 父母在徐州，面板却写「家」+ 徐州地址，自相矛盾。围栏外就是「在外」，不再借用家名。
    private var placeLine: String {
        guard let latest = model.result?.latest else { return "位置待设置" }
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

    // MARK: 行程明细弹层（TR07：按时间选择每次有效定位；选中时地图、时间、位置同步更新；
    // 收起明细回到原列表位置，地图不强制跳回最新）

    private var sectionDetailSheet: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let section = model.expandedSection {
                Text(TrackInfoText.sectionRow(kind: section.kind, start: section.start, end: section.end,
                                              durationMs: section.durationMs,
                                              placeName: model.placeName(for: section, homePlace: homePlace)))
                    .font(.system(size: 16, weight: .medium))
                    .foregroundColor(GuardianTheme.textPrimary)
                Text("\(section.pointCount) 次定位")
                    .font(.system(size: 13))
                    .foregroundColor(GuardianTheme.textSecondary)
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(model.points(in: section), id: \.ts) { point in
                            Button {
                                model.selectedPointId = point.ts   // 选点：地图、时间、位置同步更新
                            } label: {
                                pointRow(point)
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("track.point.\(point.ts)")
                        }
                    }
                }
                .accessibilityIdentifier("track.sectionDetail.list")
            } else {
                Text("行程已更新，请重新选择")
                    .font(.system(size: 14))
                    .foregroundColor(GuardianTheme.textSecondary)
            }
        }
        .padding(20)
    }

    private func pointRow(_ point: TrackPoint) -> some View {
        let selected = model.selectedPointId == point.ts
        return HStack(spacing: 10) {
            Circle()
                .fill(selected ? GuardianTheme.primary : GuardianTheme.separator)
                .frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 2) {
                Text(TrackInfoText.pointTime(point.ts))
                    .font(.system(size: 14, weight: selected ? .medium : .regular))
                    .foregroundColor(GuardianTheme.textPrimary)
                Text(String(format: "%.5f, %.5f", point.lat, point.lng))
                    .font(.system(size: 12))
                    .foregroundColor(GuardianTheme.textSecondary)
                    .accessibilityIdentifier("track.point.coord.\(point.ts)")
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .background(selected ? GuardianTheme.lightPurple : Color.clear)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color(hex: "EEE9F4")).frame(height: 1)
        }
    }
}
