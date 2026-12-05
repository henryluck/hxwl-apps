import AVFoundation
import SwiftUI
import CoreLocation
import Capabilities
#if canImport(BaiduMapKit)
import BaiduMapKit
#endif

/// AR 步行导航 Tab（1118）：Pro 边界在「选点」动作上（2026-12-02 交互调整）。
///
/// - 所有用户：百度地图打底（带定位点）+ 搜索选点——非会员同样可浏览地图、搜地点；
/// - **未订阅**：点选目的地（含重试/退出后再开始）→ 拉起订阅页（presentPaywall），不进算路；
/// - 订阅后：算路概览卡 → AR 导航页（真机由百度 SDK 从呈现父控制器全屏弹出，见
///   WalkNaviEngine；退出后原路线保留、不重算，再点开始时才重备引擎）。
/// - sim 降级：没有 SDK 分片也没有相机 → 点「开始」弹降级提示卡；算路恒不可用 → 错误卡。
///
/// 【移植适配 2026-12-02】宿主从 FieldCenter 换成 NavKit 自有设施：
/// - 权益：PayService.isPro（经 NavAppModel 注入，requireMembership 同通道）
/// - 定位：LocationService（lastLocation 保留原始 CLLocation，WGS-84，喂引擎前转 GCJ-02）
/// - 主题：NavTheme 静态色板（源 App 的 \.fieldTheme 环境键不存在）
public struct ARWalkScreen: View {
    /// 权益与定位经 NavAppModel 注入（makeEntryView 构造；isUnlocked= pay.isPro ∪ DEBUG 开关）
    @ObservedObject private var model: NavAppModel
    @ObservedObject private var location: LocationService
    @StateObject private var flow = ARWalkFlow(router: WalkRouterFactory.make())

    init(model: NavAppModel) {
        self.model = model
        self.location = model.location
        // 首帧就按真实就绪态渲染：已就绪直接出地图，不先闪一帧占位；
        // 未就绪才落占位，等 onAppear 补启后回读（见 syncBaiduSDK）。
        _baiduSDKReady = State(initialValue: BaiduMapSDK.isStarted)
    }

    /// 会员判定：真实权益 ∪ UITest 注入（-uitest-arwalk-member，DEBUG——对齐 -uitest-* 族）
    private var memberVisible: Bool {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-uitest-arwalk-member") { return true }
        #endif
        return model.isUnlocked
    }

    public var body: some View {
        // 【2026-12-02 交互调整】非会员不再整页锁定：地图 + 搜索对所有人开放，
        // 订阅墙只拦「点选目的地开始导航」这一个动作（见 pick）。
        memberContent
        #if targetEnvironment(simulator)
        // 模拟器：诱导走降级提示卡（见 ARGuidanceView）。算路失败时把卡收掉回错误卡。
        .onChange(of: flow.state) { newState in
            if case .failed = newState { guidanceActive = false }
        }
        .fullScreenCover(isPresented: $guidanceActive) {
            ARGuidanceView(destinationName: currentDestinationName)
        }
        #else
        // 真机：导航页由 SDK 弹出，这里只兜「引擎启动不了」的提示
        .alert("无法开始 AR 导航", isPresented: $engineStartFailed) {
            Button("好", role: .cancel) {}
        } message: {
            Text("导航引擎未能启动，请重试；多次失败请检查相机与定位权限。")
        }
        #endif
    }

    #if targetEnvironment(simulator)
    /// 概览态的目的地名（降级卡回显用）
    private var currentDestinationName: String {
        if case .overview(let d) = flow.state { return d.name }
        if case .failed(let d) = flow.state { return d.name }
        return ""
    }
    #endif

    // MARK: 会员态（1128 改版：百度地图打底 + 搜索栏；概览/错误卡悬浮其上）

    @State private var showSearchSheet = false
    /// 每点一次「回到当前位置」+1：地图视图看到变化就把视野拉回定位点
    @State private var recenterToken = 0
    /// 底图图层（R-074-01：卫星默认，菜单可切标准）
    @State private var mapLayer: ARWalkMapLayer = .satellite
    /// 图层菜单展开态
    @State private var layerMenuOpen = false
    /// 相机授权态（R-074-06：点「开始」才首次请求；拒绝→路线卡出「使用地图导航」交接）
    @State private var cameraDenied = false
    /// 顶部一列（搜索栏 + 概览卡）底边到屏幕顶的距离：地图框路线的上边距基准（1130 路线预览）
    @State private var cardBottomInset: CGFloat = 260
    /// 出发点未就绪时挂起的目的地：首个定位到达即自动发起算路（见 pick / onReceive）
    @State private var pendingDestination: WalkDestination?
    /// 百度 SDK 就绪态（真机 AR 底图的门槛）。AR 页出现时同步一次；未就绪则请求宿主补启，
    /// 下一拍回读——就绪前地图只渲染占位，**绝不创建 BMKMapView**
    /// （SDK 未初始化就建图会让 SwiftUI 在挂载 platform view 时崩，见 BaiduMapSDK.isStarted）。
    @State private var baiduSDKReady: Bool

    private var memberContent: some View {
        ZStack(alignment: .top) {
            // 地图全幅铺底（从状态栏与悬浮 Tab 条下方穿过），悬浮控件另成一层留在安全区内。
            // ⚠️ 地图不能包进 ScrollView：它没有固有高度，无限高提案下会塌缩。
            ARWalkMapView(destination: currentDestination, userLocation: location.lastLocation,
                         recenterToken: recenterToken,
                         routeShapes: flow.routeShapes, selectedRouteIndex: flow.selectedRouteIndex,
                         topInset: cardBottomInset + 16,
                         layer: mapLayer,
                         sdkReady: baiduSDKReady)
                .ignoresSafeArea()
                // 图层菜单浮层（R-074-01）：挂在工具行图层钮上方
                .overlay(alignment: .bottomTrailing) {
                    if layerMenuOpen {
                        layerMenu
                            .padding(.trailing, 16)
                            .padding(.bottom, 150)
                            .transition(.opacity.combined(with: .move(edge: .bottom)))
                    }
                }

            #if !targetEnvironment(simulator)
            // 步行导航引擎的宿主控制器落点（不画东西）——引擎 init 与弹出导航页都以它为锚
            WalkNaviHostView()
                .frame(width: 1, height: 1)
                .allowsHitTesting(false)
            #endif

            VStack(spacing: 12) {
                VStack(spacing: 12) {
                    searchBar
                    switch flow.state {
                    case .idle:
                        EmptyView()
                    case .overview(let dest):
                        destinationPill(dest)
                    case .failed(let dest):
                        destinationPill(dest)
                    }
                }
                // 量给地图视野用：这一列底边（卡片底）到屏幕顶的距离（同导航 Tab 手法）
                .background(GeometryReader { geo in
                    Color.clear
                        .onAppear { cardBottomInset = geo.frame(in: .global).maxY }
                        .onChange(of: geo.frame(in: .global).maxY) { cardBottomInset = $0 }
                })
                Spacer()
            }
            .padding(EdgeInsets(top: 12, leading: 16, bottom: 0, trailing: 16))

            // 底部浮层：idle=引导卡+地图工具行；概览/失败=路线卡（R-074-01/03）
            VStack(spacing: 8) {
                switch flow.state {
                case .idle:
                    layerToolbar
                    introCard
                case .overview(let dest):
                    routeCard(dest)
                case .failed(let dest):
                    routeCardFailed(dest)
                }
            }
            // 【2026-12-04 修正】这个 padding 是从 ARWalkScreen 底边算的，而 memberContent 在
            // NavRootView 的 VStack 里本就排在 Tab 条**上方**——所以该值就是卡片与 Tab 条的
            // 实际空隙（76 时 76pt，不是之前误算的 22pt）。用户要求贴紧：56 → 4，
            // 工具行+卡片（概览/失败态路线卡）随底边整体下移。
            .padding(EdgeInsets(top: 0, leading: 14, bottom: 4, trailing: 14))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
        .sheet(isPresented: $showSearchSheet) {
            ARWalkSearchSheet(onPick: { dest in pick(dest) },
                              searchService: model.search, location: location)
        }
        .onChange(of: showSearchSheet) { open in
            if open { layerMenuOpen = false }   // 开搜索收菜单（原型 openSearch 同款）
        }
        #if !targetEnvironment(simulator)
        // 退出导航只销毁引擎（见 WalkNaviEngine 头注 H），概览卡原样保留、不重算。这里只接一种
        // 情况：退出过、引擎已销毁时又点了「开始」——那次重算算完就自动进导航。换了目的地、
        // 重算失败、超时都由 ARWalkFlow 作废（startWhenPlanned），不会走到这里。
        .onChange(of: flow.lastOverview) { overview in
            guard overview != nil, flow.takeStartWhenPlanned() else { return }
            startNavigation()
        }
        #endif
        .onReceive(location.$lastLocation) { location in
            // 挂起中等定位：首个定位到达 → 自动发起算路（用户刚在系统框点了允许，不必再点一次）
            guard pendingDestination != nil, let coord = location?.coordinate else { return }
            pendingDestination = nil
            flow.resumeAwaitingLocation(from: Self.gcj02(coord))
        }
        .onAppear { syncBaiduSDK() }
    }

    /// 同步百度 SDK 就绪态；未就绪 → 请求宿主补启（幂等）→ 下一拍回读。
    ///
    /// 【崩溃修复 2026-12-04】首次启动时冷启门控读到的还是「未同意隐私」，SDK 没启动；
    /// 用户走完引导进 AR 页，若此时仍直接建 `BMKMapView`，SwiftUI 挂载该 platform view
    /// 时会在 `PlatformViewHost.updateNestedHosts` 里 dynamicCast 失败崩溃（线上复现：
    /// 首次启动点 AR 导航必崩、二次启动正常）。宿主已在引导完成时补启，这里是二道保险：
    /// 仍起不来就停在占位卡，功能降级但不崩。
    private func syncBaiduSDK() {
        #if !targetEnvironment(simulator)
        baiduSDKReady = BaiduMapSDK.isStarted
        guard !baiduSDKReady else { return }
        NotificationCenter.default.post(name: .requestBaiduSDKStart, object: nil)
        DispatchQueue.main.async { baiduSDKReady = BaiduMapSDK.isStarted }
        #endif
    }

    /// 选点入口（搜索结果 / 重试共用）。`toStart` = 退出过导航后点「开始」：这次算完要直接进导航。
    /// 主动动作点顺手拉起定位授权（0921 口径：「开始规划线路时」）；出发点就绪才算路，否则挂起等首个定位。
    /// 【2026-12-02 交互调整】未订阅在此拦下：拉订阅页、不进算路（地图浏览/搜索不受限）。
    private func pick(_ destination: WalkDestination, toStart: Bool = false) {
        guard memberVisible else {
            NotificationCenter.default.post(name: .presentPaywall, object: nil)
            return
        }
        location.requestAuthorization()
        guard let origin = originCoordinate else {
            pendingDestination = destination
            flow.selectAwaitingLocation(destination, toStart: toStart)
            return
        }
        pendingDestination = nil
        if toStart {
            flow.selectForStart(destination, from: origin)
        } else {
            flow.select(destination, from: origin)
        }
    }

    /// 出发点（GCJ-02）；无定位 = nil——不再拿「成都中心」硬算一条假路线。
    /// ⚠️ CoreLocation 原始坐标是 WGS-84，喂百度（全局 GCJ-02 口径）前**必须转**：直传会让
    /// 整条路线偏 300~800 米、一启动诱导就判偏航（1128 修正——1118「直传即契约」只对
    /// 已是 GCJ-02 的目的地成立，漏了起点）。
    private var originCoordinate: CLLocationCoordinate2D? {
        if let wgs = location.lastLocation?.coordinate { return Self.gcj02(wgs) }
        return uitestOrigin
    }

    private static func gcj02(_ wgs: CLLocationCoordinate2D) -> CLLocationCoordinate2D {
        let gcj = wgs84ToGcj02(latitude: wgs.latitude, longitude: wgs.longitude)
        return CLLocationCoordinate2D(latitude: gcj.latitude, longitude: gcj.longitude)
    }

    /// UITest 会员态（-uitest-arwalk-member）：模拟器没有定位，而该链路走 stub 算路、
    /// 本就不碰引擎——给一个固定出发点，保证「选点→概览→开始」可测。
    private var uitestOrigin: CLLocationCoordinate2D? {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-uitest-arwalk-member") {
            return CLLocationCoordinate2D(latitude: 30.6660, longitude: 104.0660)
        }
        #endif
        return nil
    }

    /// 搜索栏：未选时是引导语；已选目的地时回显地名（点击可换）
    private var searchBar: some View {
        Button {
            showSearchSheet = true
        } label: {
            HStack(spacing: 8) {
                Image(systemName: currentDestination == nil ? "magnifyingglass" : "mappin.and.ellipse")
                    .font(.system(size: 15))
                    .foregroundStyle(arwalkTheme.accent)
                if let dest = currentDestination {
                    Text(dest.name)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(arwalkTheme.ink1)
                        .lineLimit(1)
                } else {
                    Text("今天想去哪里？")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(arwalkTheme.ink1)
                }
                Spacer()
            }
            .padding(.horizontal, 14)
            .frame(height: 42)
            .background(Capsule().fill(arwalkTheme.surface))
            .shadow(color: .black.opacity(0.08), radius: 8, y: 3)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        // 重备引擎期间不开搜索：算完会自动弹导航页，撞上开着的搜索页
        .disabled(flow.startWhenPlanned)
        .accessibilityIdentifier("arwalk-search-entry")
    }

    /// 定位按钮：回到当前位置。图标与样式沿用导航页的地图控件
    /// （RouteCard.mapControlButton）。顺带再确认一次定位权限——用户点定位往往正是因为
    /// 定位被关掉了（0921 口径）。
    private var locateButton: some View {
        Button {
            location.requestAuthorization()
            recenterToken += 1
        } label: {
            Image(systemName: "location")
                .font(.system(size: 19))
                .foregroundStyle(arwalkTheme.ink1)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(arwalkTheme.line, lineWidth: 1))
        .background(RoundedRectangle(cornerRadius: 10).fill(arwalkTheme.surface))
        .shadow(color: .black.opacity(0.10), radius: 6, y: 2)
        .accessibilityIdentifier("arwalk-locate")
        .accessibilityLabel("回到当前位置")
    }

    /// 当前选中/规划中的目的地（地图落钉、搜索栏回显用）
    private var currentDestination: WalkDestination? {
        switch flow.state {
        case .idle: return nil
        case .overview(let d): return d
        case .failed(let d): return d
        }
    }

    // MARK: R-074-01 AR 首页（idle 态）：引导卡 + 地图工具行 + 图层菜单

    /// 地图工具行：样式与导航页 mapControls 完全一致（44×44 白底圆角13 + 绿图标 + 阴影）。
    /// 左侧图层状态 chip（深绿底白字，同导航页 173F32），右侧图层钮 + 定位钮。
    private var layerToolbar: some View {
        HStack(alignment: .bottom, spacing: 10) {
            Text(location.snapshot == nil ? "正在定位…"
                 : (mapLayer == .satellite ? "卫星地图" : "标准地图"))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(Color(hex: "173F32").opacity(0.88),
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                Button {
                    withAnimation(.easeOut(duration: 0.18)) { layerMenuOpen.toggle() }
                } label: {
                    Image(systemName: "square.stack.3d.up.fill")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(Color(hex: "257457"))
                        .frame(width: 44, height: 44)
                        .background(Color.white,
                                    in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                        .shadow(color: Color(hex: "204B34").opacity(0.16), radius: 8, y: 3)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("切换地图图层")
                .accessibilityIdentifier("arwalk-layer-button")
                Button {
                    location.requestAuthorization()
                    recenterToken += 1
                } label: {
                    Image(systemName: "scope")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(Color(hex: "257457"))
                        .frame(width: 44, height: 44)
                        .background(Color.white,
                                    in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                        .shadow(color: Color(hex: "204B34").opacity(0.16), radius: 8, y: 3)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("回到当前位置")
                .accessibilityIdentifier("arwalk-locate")
            }
            .overlay(alignment: .bottomTrailing) {
                if layerMenuOpen {
                    layerMenu
                        .offset(y: -54)
                        .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .bottomTrailing)))
                }
            }
        }
    }

    /// 图层菜单：与导航页 layerPicker 同款（「地图图层」标题 + 色块选项 + 描述 + 选中勾）。
    /// 百度 SDK 无「简洁」档，只提供卫星/标准两项。
    private var layerMenu: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("地图图层")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(NavTheme.inkMute)
                .padding(.horizontal, 12)
                .padding(.top, 10)
                .padding(.bottom, 4)
            layerOption(title: "卫星地图", desc: "地表纹理", selected: mapLayer == .satellite) {
                mapLayer = .satellite
                closeLayerMenu()
            }
            layerOption(title: "标准地图", desc: "道路与地点", selected: mapLayer == .standard) {
                mapLayer = .standard
                closeLayerMenu()
            }
        }
        .padding(.bottom, 8)
        .frame(width: 188)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .shadow(color: .black.opacity(0.16), radius: 16, y: 6)
    }

    /// 与导航页 layerOption 同款（30×30 色块 + 标题/描述 + 选中勾）
    private func layerOption(title: String, desc: String, selected: Bool,
                             action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 9) {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(selected ? Color(hex: "B9DBCA") : Color(hex: "E8F1EA"))
                    .frame(width: 30, height: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 14, weight: .semibold))
                    Text(desc).font(.system(size: 11))
                        .foregroundStyle(NavTheme.inkMute)
                }
                Spacer(minLength: 0)
                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(NavTheme.accentDeep)
                }
            }
            .foregroundStyle(NavTheme.ink)
            .padding(.horizontal, 12)
            .frame(height: 44)
        }
        .buttonStyle(.plain)
    }

    private func closeLayerMenu() {
        withAnimation(.easeOut(duration: 0.18)) { layerMenuOpen = false }
    }

    /// 「AR步行导航」引导卡（原型 .ar-intro-card）：左标题+说明，右实景预览小窗（手机框+箭头），
    /// 底部全宽青绿主按钮「开启AR实景导航」。
    /// 【2026-12-05 用户反馈】卡片加高（预览窗 118→168）、加 iPhone 外壳（深色机身+灵动岛+底部横条）。
    private var introCard: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("AR步行导航")
                        .font(.system(size: 19, weight: .bold))
                        .foregroundStyle(arwalkTheme.ink1)
                    Text("开启摄像头，在实景中查看路线和方向提示。")
                        .font(.system(size: 13))
                        .foregroundStyle(arwalkTheme.ink2)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                // 原型右图列宽 41%（≈137pt）、高 clamp(113,22dvh,194)；用户要求加高卡片给
                // iPhone 外壳留完整机身比例：118 → 168（外壳在上，120pt 屏窗装竖版实景图），
                // scaledToFill 必须配 .clipped()——否则竖版街景图按宽撑开溢出卡片（2026-12-04 用户反馈）
                streetPreviewFramed
                    .frame(width: 122, height: 168)
            }
            Button {
                openSearchFromIntro()
            } label: {
                Text("开启AR实景导航")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(ARWalkPalette.inkOnAccent)
                    .frame(maxWidth: .infinity)
                    .frame(height: 46)
                    .background(Capsule().fill(
                        LinearGradient(colors: [NavTheme.accent, NavTheme.accentDeep],
                                       startPoint: .leading, endPoint: .trailing)))
            }
            .buttonStyle(.plain)
            .padding(.top, 13)
            .accessibilityIdentifier("arwalk-intro-action")
        }
        .padding(EdgeInsets(top: 14, leading: 15, bottom: 15, trailing: 15))
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color(hex: "F9FDFA").opacity(0.95)))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(.white, lineWidth: 1))
        .shadow(color: ARWalkPalette.shadow.opacity(0.2), radius: 16, y: 6)
    }

    /// 实景预览小窗（原型 .ar-preview-phone）：iPhone 外壳 + 真实街景图 + 顶部听筒条（灵动岛）
    /// + 「直行 180 米」提示 + 上行箭头串 + 底部迷你地图（浅绿带 + 斜路线 + 白圆上箭头）。
    /// 【2026-12-05 用户反馈】换成真机感外壳：深色金属边框包整块屏窗（图满铺），
    /// 内部保留原型 AR 元素；外壳自带灵动岛 + 底部 Home 横条。
    private var streetPreviewFramed: some View {
        // iPhone 机身外壳：深色边框（原型 ::before 的 #222927 描边加宽成真机感），
        // 顶部灵动岛胶囊，底部 Home 指示条；屏窗内是原 AR 合成内容
        streetPreviewScreen
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color(hex: "222927"), lineWidth: 4))
            .overlay(alignment: .top) {
                // 灵动岛（原型听筒条的当代形态）：黑胶囊居中贴顶
                Capsule()
                    .fill(Color(hex: "0B0F0E"))
                    .frame(width: 56, height: 14)
                    .offset(y: 5)
            }
            .overlay(alignment: .bottom) {
                // Home 指示条：白色圆角横条
                Capsule()
                    .fill(Color.white.opacity(0.85))
                    .frame(width: 40, height: 3)
                    .offset(y: -3)
            }
            .shadow(color: .black.opacity(0.18), radius: 5, y: 3)
    }

    /// iPhone 屏窗内容（外壳内）：真实街景图满铺 + AR 合成元素
    private var streetPreviewScreen: some View {
        ZStack {
            // 真实街景图（打包素材 assets/ar-walk-street-v01.jpg，2026-12-05 已换用户指定新图；
            // object-fit cover，scaledToFill 配 clipShape 裁边）
            if let street = BundleImageLoader.uiImage(named: "assets/ar-walk-street-v01.jpg") {
                GeometryReader { geo in
                    Image(uiImage: street)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                }
            } else {
                LinearGradient(colors: [Color(hex: "DCE5D2"), Color(hex: "C8D8BE")],
                               startPoint: .top, endPoint: .bottom)
            }
            // 「直行 180 米」提示牌（原型 .ar-mini-turn：深绿底白字，顶部居中，避开灵动岛）
            Text("直行 180 米")
                .font(.system(size: 8, weight: .semibold))
                .foregroundColor(.white)
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: 3).fill(NavTheme.accentDeep))
                .frame(maxHeight: .infinity, alignment: .top)
                .padding(.top, 26)
            // 上行箭头串（原型 .ar-street-arrows：4 根渐宽箭头，位于迷你地图上方）
            VStack(spacing: 1) {
                ForEach(0..<4, id: \.self) { i in
                    Image(systemName: "arrow.up")
                        .font(.system(size: CGFloat(8 + i * 3), weight: .bold))
                        .foregroundStyle(
                            LinearGradient(colors: [Color(hex: "8FF4C3"), Color(hex: "36C591")],
                                           startPoint: .top, endPoint: .bottom))
                }
            }
            .frame(maxHeight: .infinity, alignment: .bottom)
            .padding(.bottom, 30)
            // 迷你地图条（原型 .ar-mini-map：浅绿底 + 斜路线 + 白圆上箭头）
            VStack(spacing: 0) {
                Spacer()
                ZStack {
                    Rectangle().fill(Color(hex: "EFF5ED"))
                    Rectangle()
                        .fill(NavTheme.accent)
                        .frame(width: 3)
                        .rotationEffect(.degrees(12))
                    Image(systemName: "arrow.up")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(arwalkTheme.accent)
                        .padding(2)
                        .background(Circle().fill(.white))
                }
                .frame(height: 16)
            }
        }
    }

    /// 引导卡/搜索框入口（R-074-05：会员校验在选点动作——这里只开搜索面板）
    private func openSearchFromIntro() {
        layerMenuOpen = false
        showSearchSheet = true
    }

    /// 目的地胶囊条（R-074-03）：返回 AR 首页（左）+ 点按改目的地（右，回显地名）
    private func destinationPill(_ dest: WalkDestination) -> some View {
        HStack(spacing: 0) {
            Button {
                pendingDestination = nil
                flow.reset()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(arwalkTheme.accent)
                    .frame(width: 40, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("返回 AR 导航首页")
            Divider().frame(height: 20).overlay(arwalkTheme.line)
            Button {
                showSearchSheet = true
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "mappin.and.ellipse")
                        .font(.system(size: 15))
                        .foregroundStyle(arwalkTheme.accent)
                    Text(dest.name)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(arwalkTheme.ink1)
                        .lineLimit(1)
                    Spacer()
                }
                .padding(.horizontal, 10)
                .frame(height: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            // 重备引擎期间不开搜索：算完会自动弹导航页
            .disabled(flow.startWhenPlanned)
            .accessibilityLabel("编辑目的地")
        }
        .padding(.horizontal, 4)
        .background(Capsule().fill(arwalkTheme.surface))
        .shadow(color: ARWalkPalette.shadow.opacity(0.14), radius: 11, y: 3)
    }

    /// 步行路线白卡（R-074-03）：地点名 + 距离·时长·红绿灯（有值才显示）
    /// + 「开始 AR 步行诱导」青绿主按钮 + 「换一个目的地」次按钮 + 相机拒绝态交接。
    private func routeCard(_ dest: WalkDestination) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 9) {
                Image(systemName: "figure.walk")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(arwalkTheme.accent)
                Text(dest.name)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(arwalkTheme.ink1)
                    .lineLimit(2)
                Spacer()
            }
            overviewStatusText
                .accessibilityIdentifier("arwalk-overview-meta")
            if flow.routes.count > 1 {
                routeChips
            }
            // 主按钮区：路线就绪→开始；等定位→重新定位；其余规划中无按钮（R-074-04：无有效路线隐藏开始）
            if flow.lastOverview != nil && !isStartingNavigation {
                Button {
                    startGuidance()
                } label: {
                    Text("开始 AR 步行诱导")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(ARWalkPalette.inkOnAccent)
                        .frame(maxWidth: .infinity)
                        .frame(height: 46)
                        .background(Capsule().fill(
                            LinearGradient(colors: [NavTheme.accent, NavTheme.accentDeep],
                                           startPoint: .leading, endPoint: .trailing)))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("arwalk-start-button")
            } else if pendingDestination != nil {
                locatingButton
            }
            if cameraDenied {
                cameraDeniedSection(dest)
            }
            changeDestinationButton
        }
        .padding(15)
        .background(RoundedRectangle(cornerRadius: 19, style: .continuous).fill(arwalkTheme.surface))
        .overlay(RoundedRectangle(cornerRadius: 19, style: .continuous).strokeBorder(arwalkTheme.line, lineWidth: 1))
        .shadow(color: ARWalkPalette.shadow.opacity(0.16), radius: 13, y: 5)
    }

    /// 失败卡（R-074-04）：等定位→重新定位；算路失败/无路线→重新规划；断网→状态提示。
    /// 失败期间隐藏旧路线与开始按钮（flow.failed 时 routeShapes 已空）。
    private func routeCardFailed(_ dest: WalkDestination) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 9) {
                Image(systemName: "figure.walk")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(arwalkTheme.accent)
                Text(dest.name)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(arwalkTheme.ink1)
                    .lineLimit(2)
                Spacer()
            }
            overviewStatusText
            if pendingDestination != nil {
                locatingButton
            } else {
                Button {
                    pick(dest)   // 重试（未订阅仍会被 pick 拦去订阅页——口径一致）
                } label: {
                    Text("重新规划")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(ARWalkPalette.inkOnAccent)
                        .frame(maxWidth: .infinity)
                        .frame(height: 46)
                        .background(Capsule().fill(
                            LinearGradient(colors: [NavTheme.accent, NavTheme.accentDeep],
                                           startPoint: .leading, endPoint: .trailing)))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("arwalk-retry-button")
            }
            changeDestinationButton
        }
        .padding(15)
        .background(RoundedRectangle(cornerRadius: 19, style: .continuous).fill(arwalkTheme.surface))
        .overlay(RoundedRectangle(cornerRadius: 19, style: .continuous).strokeBorder(arwalkTheme.line, lineWidth: 1))
        .shadow(color: ARWalkPalette.shadow.opacity(0.16), radius: 13, y: 5)
    }

    /// 重新定位按钮（等定位/定位失败态）
    private var locatingButton: some View {
        Button {
            location.requestAuthorization()
            recenterToken += 1
        } label: {
            Label("重新定位", systemImage: "location")
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(ARWalkPalette.inkOnAccent)
                .frame(maxWidth: .infinity)
                .frame(height: 46)
                .background(Capsule().fill(NavTheme.accent))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("arwalk-locate-retry")
    }

    /// 相机拒绝态（R-074-06）：提示可改用地图导航，交接同一目的地到普通步行规划
    private func cameraDeniedSection(_ dest: WalkDestination) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("相机未开启，仍可使用地图导航。")
                .font(.system(size: 13))
                .foregroundStyle(arwalkTheme.ink2)
            Button {
                handOffToMapNavigation(dest)
            } label: {
                Text("使用地图导航")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(arwalkTheme.accent)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("arwalk-use-map-nav")
        }
    }

    /// 【R-074-06 地图交接】把 AR 选的目的地交给既有步行规划页（目的地回填、步行方式），
    /// 由用户在规划页主动点「开始导航」才正式起导航（交接≠自动开导）。
    private func handOffToMapNavigation(_ dest: WalkDestination) {
        model.destination = Place(id: "arwalk-handoff-\(dest.coordinate.latitude),\(dest.coordinate.longitude)",
                                  name: dest.name, address: "",
                                  latitude: dest.coordinate.latitude,
                                  longitude: dest.coordinate.longitude,
                                  coordinateSystem: .gcj02)
        model.mode = .walking
        model.origin = nil        // 规划页以当前位置为起点
        pendingDestination = nil
        flow.reset()
        model.openPlan()
    }

    /// 「开始」不可点：路线还没算出来
    private var startDisabled: Bool {
        flow.lastOverview == nil
    }

    /// 路线胶囊（1130 路线选择）：算出多条路线时才出。横向排，放不下横向滚动。
    /// 选中的实心，其余描边；点一下切到那一条，地图上高亮的线和「开始」走的路线随之切换。
    private var routeChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(flow.routes.indices, id: \.self) { index in
                    routeChip(index)
                }
            }
        }
    }

    private func routeChip(_ index: Int) -> some View {
        let route = flow.routes[index]
        let selected = index == flow.selectedRouteIndex
        return Button {
            flow.selectRoute(at: index)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(WalkRouteLabels.label(for: index, in: flow.routes))
                    .font(.system(size: 12, weight: .semibold))
                Text("\(Self.distanceText(route.distanceMeters)) · \(Self.durationText(route.durationSeconds))")
                    .font(.system(size: 11))
            }
            .foregroundColor(selected ? .white : arwalkTheme.accent)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Capsule().fill(selected ? arwalkTheme.accent : arwalkTheme.accent.opacity(0.08)))
            .overlay(Capsule().strokeBorder(arwalkTheme.accent.opacity(selected ? 0 : 0.6), lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!flow.canSelectRoute)
        .accessibilityIdentifier("arwalk-route-chip-\(index)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// 概览卡状态行：等定位 → 规划中 → 启动中 → 切换路线中 → 选中路线的距离/时长/红绿灯
    /// （引擎未回填时只说就绪，不渲染假数字）
    private var overviewStatusText: some View {
        Group {
            if pendingDestination != nil {
                Label("正在获取定位…", systemImage: "location")
            } else if isStartingNavigation {
                Text("正在启动导航…")
            } else if let o = flow.lastOverview, o.distanceMeters > 0 {
                Text("步行约 \(Self.distanceText(o.distanceMeters)) · \(Self.durationText(o.durationSeconds))\(trafficLightsText)")
            } else if flow.lastOverview != nil {
                Text("路线已就绪")
            } else {
                Text("正在规划步行路线…")
            }
        }
        .font(.system(size: 13))
        .foregroundStyle(arwalkTheme.ink2)
    }

    /// 状态行后缀：「 · 途经 3 个红绿灯」；选中那条没有红绿灯（或引擎没报）就不带
    private var trafficLightsText: String {
        guard flow.routes.indices.contains(flow.selectedRouteIndex),
              flow.routes[flow.selectedRouteIndex].trafficLights > 0 else { return "" }
        return " · 途经 \(flow.routes[flow.selectedRouteIndex].trafficLights) 个红绿灯"
    }

    /// 点「开始」后的引擎重备期（退出过导航才会有）：状态行说「正在启动导航」而不是「正在规划」
    private var isStartingNavigation: Bool { flow.startWhenPlanned }

    static func distanceText(_ meters: Int) -> String {
        meters < 1000 ? "\(meters) 米" : String(format: "%.1f 公里", Double(meters) / 1000)
    }

    static func durationText(_ seconds: Int) -> String {
        "\(max(1, Int((Double(seconds) / 60).rounded()))) 分钟"
    }

    private func errorCard(_ dest: WalkDestination) -> some View {
        let waitingLocation = pendingDestination != nil
        return VStack(spacing: 12) {
            Image(systemName: waitingLocation ? "location.slash" : "exclamationmark.triangle")
                .font(.system(size: 26))
                .foregroundStyle(.orange)
            Text(waitingLocation ? "未获取到定位" : "算路失败，请重试")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(arwalkTheme.ink1)
            Text(failureHint)
                .font(.system(size: 12))
                .foregroundStyle(arwalkTheme.ink2)
                .multilineTextAlignment(.center)
            HStack(spacing: 20) {
                Button {
                    pick(dest)
                } label: {
                    Text("重试")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(arwalkTheme.accent)
                        .padding(.horizontal, 30)
                        .frame(height: 40)
                        .background(Capsule().strokeBorder(arwalkTheme.accent, lineWidth: 1.5))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("arwalk-retry-button")
                changeDestinationButton
            }
        }
        .frame(maxWidth: .infinity)
        .padding(20)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(arwalkTheme.surface))
    }

    /// 失败原因文案：等定位超时 / 模拟器没有步行引擎 / 真机算路失败——别把开发者口径
    /// （「模拟器不支持…」）给真机用户看
    private var failureHint: String {
        if pendingDestination != nil { return "开启定位权限、到开阔处后再试" }
        #if targetEnvironment(simulator)
        return "模拟器不支持步行算路，请在真机上使用"
        #else
        return "请检查网络，或换一个更近的目的地"
        #endif
    }

    /// 「换一个目的地」：回 idle（搜索引导语重新出现），在途算路作废
    private var changeDestinationButton: some View {
        Button {
            pendingDestination = nil
            flow.reset()
        } label: {
            Text("换一个目的地")
                .font(.system(size: 14))
                .foregroundStyle(arwalkTheme.accent)
                .frame(minHeight: 40)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("arwalk-change-destination")
    }

    #if targetEnvironment(simulator)
    /// 降级提示卡在屏
    @State private var guidanceActive = false
    #else
    /// 真机：SDK 未能弹出导航页
    @State private var engineStartFailed = false
    #endif

    /// 「开始」（R-074-06）：先相机授权后进诱导——
    /// - 已授权：直接由 SDK 弹导航页（真机）/降级卡（sim）
    /// - 未决定：请求系统权限，回调后按结果分流
    /// - 拒绝/受限：留路线页，cameraDenied 出「使用地图导航」交接
    /// - 引擎未就绪（退出过导航）：先重备路线，算完自动接导航（头注 H 口径不变）
    private func startGuidance() {
        #if targetEnvironment(simulator)
        guidanceActive = true
        #else
        guard memberVisible else {
            NotificationCenter.default.post(name: .presentPaywall, object: nil)
            return
        }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            beginGuidance()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                DispatchQueue.main.async {
                    granted ? beginGuidance() : (cameraDenied = true)
                }
            }
        default:   // .denied / .restricted
            cameraDenied = true
        }
        #endif
    }

    /// 相机已允许后真正起导航（真机）。引擎未就绪先重备路线（见头注 H/E）。
    private func beginGuidance() {
        #if !targetEnvironment(simulator)
        if WalkNaviEngine.shared.isEngineReady {
            startNavigation()
        } else if let dest = currentDestination {
            // 退出过导航：引擎已销毁，而百度要求「初始化 + 算路成功」才能开始——从当前位置
            // 重备一次，算完由 .onChange(of: flow.lastOverview) 接上导航
            pick(dest, toStart: true)
        }
        #endif
    }

    private func startNavigation() {
        #if !targetEnvironment(simulator)
        if !WalkNaviEngine.shared.startNavigation() { engineStartFailed = true }
        #endif
    }
}

// MARK: - 主 bundle 图片加载（assets/ 相对路径；private 于 AltitudeScreen，ARWalk 本地副本）
private enum BundleImageLoader {
    static func uiImage(named path: String) -> UIImage? {
        guard let url = Bundle.main.resourceURL?.appendingPathComponent(path) else { return nil }
        return UIImage(contentsOfFile: url.path)
    }
}

#if targetEnvironment(simulator)
/// 模拟器降级卡（1118 Task 6）：没有百度 SDK 分片、也没有相机——只保证点「开始」后不 crash、
/// 不黑屏，并给回概览的出口。真机的 AR 导航页由 SDK 自己弹出（见 WalkNaviEngine）。
struct ARGuidanceView: View {
    let destinationName: String
    @Environment(\.dismiss) private var dismiss
    /// 主题：NavKit 静态色板（源 App 的 \\.fieldTheme 环境键不存在，移植适配）

    var body: some View {
        ZStack(alignment: .topLeading) {
            arwalkTheme.bg.ignoresSafeArea()
            VStack(spacing: 14) {
                Image(systemName: "camera.on.rectangle")
                    .font(.system(size: 40))
                    .foregroundStyle(arwalkTheme.accent.opacity(0.6))
                Text("AR 诱导需真机相机支持")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(arwalkTheme.ink1)
                if !destinationName.isEmpty {
                    Text("目的地：\(destinationName)")
                        .font(.system(size: 13))
                        .foregroundStyle(arwalkTheme.ink2)
                }
                Text("模拟器无法预览实景诱导，请在真机上体验")
                    .font(.system(size: 12))
                    .foregroundStyle(arwalkTheme.ink2.opacity(0.8))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundColor(.white)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(.black.opacity(0.35)))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭")
            .accessibilityIdentifier("arwalk-guidance-close")
            .padding(.leading, 16)
            .padding(.top, 8)
        }
    }
}
#endif
