import Capabilities
import CoreKit
import GuardianCore
import SwiftUI

/// 位置与今日轨迹（原型 child.html track / 审核稿 21：只展示北京时间当天的记录；
/// 骨架 = 导航栏 + 居中灰色副标题 + 全出血地图（右侧 ＋/−/定位控件）+ 白色底部信息面板
/// （图例汇总行 + 「记录点」文字链接，默认收起、点击弹记录点列表）。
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
    @State private var showRecords = false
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
            if phase == .active {
                Task { await model.refresh() }   // 回前台立即刷新（spec §5.7）
                model.startPolling()             // 恢复 20 秒轮询（R-rt-1 scenePhase 门控）
            } else {
                model.stopPolling()              // 退后台暂停轮询（R-rt-1）
            }
        }
        .sheet(isPresented: $showRecords) {
            recordsSheet
                .sheetOpaquePanel()   // 本地弹层不经 RootView 宿主，实底白面板各自调用（R-48-11 口径统一）
                .presentationDetents([.medium, .large])
                .trackedLocalSheet(router)   // 本地弹层在屏登记（Task 41 补口：警示层延后依据）
        }
    }

    /// 导航栏（自绘返回 + 居中标题；与改版前一致）
    private var navBar: some View {
        HStack {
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

    /// 副标题（原型 `#ranges`：导航栏下方**居中灰色说明条**，审核稿 21 A-1——
    /// 改版前误放在地图卡内左下角白色胶囊里）
    private var subtitle: some View {
        Text(TrackInfoText.rangeBar(pointCount: model.result?.points.count ?? 0))
            .font(.system(size: 13))
            .foregroundColor(GuardianTheme.textSecondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
    }

    // MARK: 地图（全出血：左右贴边、上接副标题、下接白色面板——审核稿 21 A-2；
    // trackMap；无数据占位走 NullMapViews/门控占位。蓝点口径（Task 30 修复轮后）：
    // AMapMapConfig.showsUserLocation 是唯一事实源、工厂默认不出本机蓝点——本页展示的是
    // 所选父母成员的轨迹与最新位置标注，查看者（子女）本机不上报位置，不依赖也不显示蓝点，
    // trackMap(segments:latest:) 调用保持默认形态）

    private var mapArea: some View {
        ZStack(alignment: .bottomTrailing) {
            let segments = (model.result?.segments ?? []).map { chunk in
                MapTrackSegment(points: chunk.map { MapCoordinate(latitude: $0.lat, longitude: $0.lng) })
            }
            let latest = model.result?.latest.map { MapCoordinate(latitude: $0.lat, longitude: $0.lng) }
            mapViews.trackMap(segments: segments, latest: latest,
                              camera: MapCameraRequest(camera))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            mapTools
        }
    }

    /// 地图右侧控件（原型 `.maptools`：＋／−／定位准星三个白色圆钮，右 12 下 14、
    /// 间距 7；审核稿 21 A-3。动作 = 原型 child.html:637–640 data-camera 三钮：
    /// 放大 / 缩小 / 回到家人最新位置——经 camera 指令交给地图实现（收尾修复 C-1；
    /// 地图不可用时照常显示，指令在 Null / 门控占位下空转、按钮保持可点）
    private var mapTools: some View {
        VStack(spacing: 7) {
            toolButton(symbol: "plus", label: "放大地图", identifier: "track.zoomIn") {
                camera.perform(.zoomIn)
            }
            toolButton(symbol: "minus", label: "缩小地图", identifier: "track.zoomOut") {
                camera.perform(.zoomOut)
            }
            toolButton(symbol: "scope", label: "回到家人最新位置", identifier: "track.recenter") {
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

    // MARK: 白色底部信息面板（原型 `.mapcard`：地点名 + 地址行 + 分隔线 +
    // 图例汇总行 + 「记录点」文字链接；审核稿 21 B-5/B-6/B-7）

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
                // 失败态（简报要求：自拟文案 + 允许重试；重试走下拉刷新，与子女首页动态区同口径）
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
                Button {
                    showRecords = true
                } label: {
                    // 原型 `.more`：紫色文字链接、默认收起，点击才展开记录点弹层
                    //（审核稿 21 A-4/B-6；展开态 = 既有 recordsSheet，展开样式照旧）
                    Text("记录点")
                        .font(.system(size: 13))
                        .foregroundColor(GuardianTheme.textPurple)
                        .padding(.horizontal, 2)
                        .frame(minHeight: 28)
                }
                .disabled((model.result?.points.count ?? 0) == 0)
                .accessibilityIdentifier("track.recordsButton")
            }
            .padding(.top, 6)
            .overlay(alignment: .top) {
                // 地点标题 / 地址行与图例行之间的分隔线（原型 .track-meta border-top，审核稿 21 B-7）
                Rectangle().fill(Color(hex: "EEE9F4")).frame(height: 1)   // 原型色，无对应令牌
            }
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

    /// 最新位置所在地点名（latest = nil（还没拉到/该成员无位置上报）→「位置待设置」口径，
    /// 不借「家」名顶位；placeName 为空 = 在所有围栏之外（README 口径）→ 回退「家」名，
    /// 「家」待设置时空串不渲染）
    private var placeLine: String {
        guard let latest = model.result?.latest else { return "位置待设置" }
        if !latest.placeName.isEmpty { return latest.placeName }
        return homePlace?.name ?? ""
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

    /// 鲜度时间基准（审查 M-2 取舍：用 `TrackResult.serverTime` 而非补刷本地 `now`）——
    /// serverTime 与 latest.ts 同属服务端时钟域（避免本机时钟偏差），且随每拍 20 秒轮询
    /// 更新 `result` 触发重渲染，鲜度行在页停留期间自然老化、不恒显「刚刚更新」。
    /// `?? now` 是不可达兜底（O-1 登记，收尾 Task 44 注明）：鲜度行只在 `result != nil`
    /// 时渲染，取值时 result 必非 nil；签名按前序计划冻结，兜底保留作防御。
    private var freshnessBase: Millis {
        model.result?.serverTime ?? now
    }

    // MARK: 记录点弹层（原型 `今日的记录点`；倒序，最近在上。
    // 默认收起——页面上只有「记录点」文字链接（审核稿 21 A-4：默认展开的列表卡无原型参考，
    // 改版前置于面板下方的 recordsCard 已按裁定移除，展开态即本弹层，样式照旧））

    private var recordsSheet: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(TrackInfoText.recordsSheetTitle)
                .font(.system(size: 19, weight: .medium))
                .foregroundColor(GuardianTheme.textPrimary)
            ScrollView {
                VStack(spacing: 0) {
                    // 测试反馈（12.22 row=25）：停留记录优先——围栏外连续 ≥10 分钟的
                    // 点合并为一条「HH:mm–HH:mm · 停留 N 分钟」，不再是 285 个散点
                    let stops = model.result?.stops ?? []
                    ForEach(Array(stops.enumerated()), id: \.offset) { _, stop in
                        Text(TrackInfoText.stopRowLabel(arriveAt: stop.arriveAt, leaveAt: stop.leaveAt))
                            .font(.system(size: 14))
                            .foregroundColor(GuardianTheme.textPrimary)
                            .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                        Rectangle().fill(Color(hex: "EEE9F4")).frame(height: 1)
                    }
                    if stops.isEmpty {
                        ForEach(model.pointRowLabels(now: now, homePlace: homePlace), id: \.self) { label in
                            Text(label)
                                .font(.system(size: 14))
                                .foregroundColor(GuardianTheme.textPrimary)
                                .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                            Rectangle().fill(Color(hex: "EEE9F4")).frame(height: 1)
                        }
                    }
                }
            }
        }
        .padding(20)
    }
}
