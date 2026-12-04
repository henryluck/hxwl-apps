import SwiftUI
import CoreLocation
import Capabilities

#if canImport(BaiduMapKit)
import BaiduMapKit
#endif

/// 底图图层（R-074-01：图层菜单 卫星/标准；百度 SDK 无「简洁」档，不硬造）
enum ARWalkMapLayer: String, CaseIterable {
    case satellite = "卫星地图"
    case standard = "标准地图"
}

/// 百度地图底图（1128 需求：AR 页默认显示百度地图 + 搜索选点）。
/// 只承担「定位点 + 目的地落钉 + 视野居中」的展示面；步行导航引擎由 BMKWalkNavigationManager
/// 在诱导页独立接管，两层不共用视图。sim：占位卡（SDK 分片无 sim 档，台账定案）。
struct ARWalkMapView: View {
    /// 落钉目的地（nil = 视野跟随用户位置）
    let destination: WalkDestination?
    /// 用户当前位置（WGS-84，App 全局口径；喂给地图前转 GCJ-02）
    let userLocation: CLLocation?
    /// 每变化一次把视野拉回用户位置（定位按钮点一次 +1）
    let recenterToken: Int
    /// 路线形状（1130 路线选择）；空 = 不画线（sim 分支本来就不画）
    let routeShapes: [WalkRouteShape]
    /// 选中的路线序号（高亮那条）
    let selectedRouteIndex: Int
    /// 概览卡底边到屏幕顶的距离：视野框路线的上边距基准，别让线被卡片盖住
    let topInset: CGFloat
    /// 底图图层（R-074-01；默认卫星——照原型 satellite 默认值）
    var layer: ARWalkMapLayer = .satellite
    /// 百度 SDK 是否已就绪（真机）。**false 时绝不建 `BMKMapView`**：
    /// SDK 未初始化就建图，SwiftUI 挂载该 platform view 时会在
    /// `PlatformViewHost.updateNestedHosts` 里 dynamicCast 失败崩溃（见 `BaiduMapSDK.isStarted`）。
    /// 默认 true 保持既有调用口径；AR 页会显式传入真实状态。
    var sdkReady: Bool = true
    /// 主题：NavKit 静态色板（源 App 的 \\.fieldTheme 环境键不存在，移植适配）

    var body: some View {
        #if !targetEnvironment(simulator) && canImport(BaiduMapKit)
        if sdkReady {
            BaiduARMapRepresentable(destination: destination, userLocation: userLocation,
                                   recenterToken: recenterToken,
                                   routeShapes: routeShapes, selectedRouteIndex: selectedRouteIndex,
                                   topInset: topInset, layer: layer,
                                   accent: UIColor(arwalkTheme.accent))
        } else {
            // SDK 未就绪（隐私门控漏启 / 引擎初始化失败）：只给占位，绝不建 SDK 视图。
            ARWalkMapPlaceholder(title: "地图引擎未就绪", subtitle: "正在尝试启动，请稍候…")
        }
        #else
        ARWalkMapPlaceholder(title: "百度地图仅真机显示", subtitle: "模拟器无 SDK 分片")
        #endif
    }
}

/// 底图占位（模拟器 / SDK 未就绪）：铺满同尺寸，只说明状态，不创建任何 SDK 视图。
private struct ARWalkMapPlaceholder: View {
    let title: String
    let subtitle: String

    var body: some View {
        ZStack {
            LinearGradient(colors: [arwalkTheme.accent.opacity(0.12), arwalkTheme.accent.opacity(0.05)],
                           startPoint: .top, endPoint: .bottom)
            VStack(spacing: 10) {
                Image(systemName: "map")
                    .font(.system(size: 40))
                    .foregroundStyle(arwalkTheme.accent.opacity(0.5))
                Text(title)
                    .font(.system(size: 12))
                    .foregroundStyle(arwalkTheme.ink2)
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(arwalkTheme.ink2.opacity(0.8))
                }
            }
        }
    }
}

#if !targetEnvironment(simulator) && canImport(BaiduMapKit)
private struct BaiduARMapRepresentable: UIViewRepresentable {
    let destination: WalkDestination?
    let userLocation: CLLocation?
    let recenterToken: Int
    let routeShapes: [WalkRouteShape]
    let selectedRouteIndex: Int
    let topInset: CGFloat
    let layer: ARWalkMapLayer
    let accent: UIColor

    static func baiduMapType(_ layer: ARWalkMapLayer) -> BMKMapType {
        layer == .satellite ? .satellite : .standard
    }

    func makeUIView(context: Context) -> ARWalkBaiduMapView {
        let mv = ARWalkBaiduMapView(frame: .zero)
        mv.zoomLevel = 15
        mv.mapType = Self.baiduMapType(layer)
        // 定位图层（1129 需求：地图上显示当前位置）。SDK 自 v5 起不再内置定位，
        // 位置数据由 updateUIView 用 App 自己的定位喂进来。
        mv.showsUserLocation = true
        // 1130 路线画线：coordinator 兼作地图代理，生成折线的 View（见 viewFor）
        mv.delegate = context.coordinator
        return mv
    }

    func updateUIView(_ mv: ARWalkBaiduMapView, context: Context) {
        let coordinator = context.coordinator
        coordinator.accent = accent
        // 图层切换（R-074-01）：卫星 ↔ 标准
        let wantedType = Self.baiduMapType(layer)
        if mv.mapType != wantedType { mv.mapType = wantedType }

        // 定位点：只在位置变了的时候喂（本视图随传感器以 20fps 重绘，不必每次都喂）
        if let userLocation, userLocation.timestamp != coordinator.lastLocationTimestamp {
            coordinator.lastLocationTimestamp = userLocation.timestamp
            mv.updateLocationData(Self.baiduUserLocation(from: userLocation))
        }

        // 回到当前位置：定位按钮点过（token 变了）、或刚从「已选目的地」退回默认页
        if coordinator.seenRecenterToken != recenterToken {
            coordinator.seenRecenterToken = recenterToken
            coordinator.centeredOnUser = false
        }
        let hadDestination = coordinator.hadDestination
        coordinator.hadDestination = (destination != nil)
        if destination == nil, hadDestination { coordinator.centeredOnUser = false }

        // 尚未居中过用户且有定位 → 居中一次（之后不追着定位跑，等用户点定位按钮）。
        // 首次创建时直接落位，之后带动画。
        if !coordinator.centeredOnUser, let center = Self.gcjCenter(of: userLocation) {
            mv.setCenter(center, animated: coordinator.hasCenteredOnce)
            if mv.zoomLevel < 15 { mv.zoomLevel = 15 }
            coordinator.centeredOnUser = true
            coordinator.hasCenteredOnce = true
        }

        // 路线画线（1130）：形状变了重建覆盖物；只是选中项变了改样式。
        // ⚠️ 必须在目的地落钉之前——落钉分支里有提前 return，会把这段跳掉。
        let shapesChanged = coordinator.drawnShapes != routeShapes
        if shapesChanged {
            if !coordinator.polylines.isEmpty { mv.removeOverlays(coordinator.polylines.map(\.overlay)) }
            coordinator.polylines = routeShapes.enumerated().compactMap { index, shape in
                guard shape.coordinates.count >= 2 else { return nil }
                var coords = shape.coordinates
                guard let polyline = BMKPolyline(coordinates: &coords, count: UInt(coords.count)) else { return nil }
                return (overlay: polyline, index: shape.index)
            }
            if !coordinator.polylines.isEmpty { mv.addOverlays(coordinator.polylines.map(\.overlay)) }
        }
        if shapesChanged || coordinator.drawnSelected != selectedRouteIndex
            || abs(coordinator.drawnTopInset - topInset) > 0.5 {
            // 重新套样式（刚建的覆盖物此时可能还没有 View——代理回调用的是同一套样式，不漏）
            for (overlay, index) in coordinator.polylines {
                guard let view = mv.view(for: overlay) as? BMKPolylineView else { continue }
                Self.applyStyle(to: view, selected: index == selectedRouteIndex, accent: accent)
            }
            coordinator.drawnSelected = selectedRouteIndex
            coordinator.drawnShapes = routeShapes
            // 视野框住选中的整条路线；上边距让开概览卡，下边距让开定位钮和悬浮 Tab 条
            if let selected = coordinator.polylines.first(where: { $0.index == selectedRouteIndex })?.overlay {
                mv.setVisibleMapRect(selected.boundingMapRect,
                                     edgePadding: UIEdgeInsets(top: topInset, left: 32, bottom: 140, right: 32),
                                     animated: true)
            }
            coordinator.drawnTopInset = topInset
        }

        if let dest = destination {
            // 同一目的地只落一次钉（避免每次 SwiftUI 重绘都清钉重建）
            guard coordinator.pinned != dest else { return }
            coordinator.pinned = dest
            mv.removeAnnotations(mv.annotations ?? [])
            let ann = BMKPointAnnotation()
            ann.coordinate = dest.coordinate
            ann.title = dest.name
            mv.addAnnotation(ann)
            // 画了路线时视野刚框住整条路线，不再把目的地单独居中
            if coordinator.polylines.isEmpty { mv.setCenter(dest.coordinate, animated: true) }
        } else {
            coordinator.pinned = nil
        }
    }

    /// 路线样式：选中 = 主题色加粗（与概览卡选中胶囊同色），其余 = 灰细线（导航 Tab 同语言）
    private static func applyStyle(to view: BMKPolylineView, selected: Bool, accent: UIColor) {
        view.strokeColor = selected ? accent : UIColor.systemGray.withAlphaComponent(0.7)
        view.lineWidth = selected ? 6 : 4
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, BMKMapViewDelegate {
        /// 已画上图的折线及其路线序号（overlay 恒为 BMKPolyline）
        var polylines: [(overlay: BMKPolyline, index: Int)] = []
        var drawnShapes: [WalkRouteShape] = []
        var drawnSelected = -1
        /// 上次框视野用的上边距：胶囊长出来会撑高顶部一列（评审 M-1），变了要重新框
        var drawnTopInset: CGFloat = 0
        var accent = UIColor.systemBlue
        var pinned: WalkDestination?
        var centeredOnUser = false
        var hasCenteredOnce = false
        var seenRecenterToken = 0
        var hadDestination = false
        var lastLocationTimestamp: Date?

        /// 生成折线的 View：样式在刚建时由代理给（此时尚未走 updateUIView 的换样式段也不漏）
        func mapView(_ mapView: BMKMapView, viewFor overlay: BMKOverlay) -> BMKOverlayView? {
            guard let polyline = overlay as? BMKPolyline else { return nil }
            guard let view = BMKPolylineView(polyline: polyline) else { return nil }
            let selected = polylines.first(where: { $0.overlay === polyline })?.index == drawnSelected
            BaiduARMapRepresentable.applyStyle(to: view, selected: selected, accent: accent)
            return view
        }
    }

    // MARK: 坐标：App 的定位是 WGS-84，SDK 全局坐标口径是 GCJ-02（启动时设）——喂给地图前必须转

    private static func gcjCenter(of location: CLLocation?) -> CLLocationCoordinate2D? {
        guard let location else { return nil }
        let gcj = wgs84ToGcj02(latitude: location.coordinate.latitude,
                              longitude: location.coordinate.longitude)
        return CLLocationCoordinate2D(latitude: gcj.latitude, longitude: gcj.longitude)
    }

    private static func baiduUserLocation(from location: CLLocation) -> BMKUserLocation {
        let user = BMKUserLocation()
        user.location = CLLocation(coordinate: gcjCenter(of: location) ?? location.coordinate,
                                  altitude: location.altitude,
                                  horizontalAccuracy: location.horizontalAccuracy,
                                  verticalAccuracy: location.verticalAccuracy,
                                  course: location.course,
                                  speed: location.speed,
                                  timestamp: location.timestamp)
        user.isUpdating = true
        return user
    }
}

/// 压百度 logo（1128 需求：去掉左下角百度地图 logo）。默认页底图 `ARWalkBaiduMapView` 与
/// SDK 自建的导航页（WalkNaviEngine）共用同一个入口。
///
/// ⚠️ `BMKMapView` 本体没有隐藏开关（公开 API 只有 `logoPosition` 六个方位）。logo 是它的私有
/// ivar `_logoView`（`nm` 实证：`OBJC_IVAR_$_BMKMapView._logoView`，8 字节对象），这里用运行时按
/// ivar 名取：`class_getInstanceVariable` 找不到即 nil，**不抛异常**（别用 KVC
/// `value(forKey:)`——key 不存在会 NSUnknownKeyException 崩）。外层包装 `BMKMultiNaviView` 倒有
/// 公开的 `showLogo`，但它只是一次性 setter——内部同样是取这张 logo 再 `setHidden:`，而 AR 页
/// 在屏的小地图 `BWSmallMapView` 又没有这层包装——所以统一走 `_logoView`，只留一种机制。
enum BaiduMapLogo {
    /// SDK 私有 ivar `_logoView`（8.0.0 归档元数据实证）；SDK 升级若改名，这里返回
    /// nil → logo 重新出现（不崩），届时重新 nm 核对。
    static func view(of mapView: BMKMapView) -> UIView? {
        guard let ivar = class_getInstanceVariable(BMKMapView.self, "_logoView") else { return nil }
        // 当前 Xcode 工具链把 object_getIvar 导入为返回 Any（非 Unmanaged）；ivar 为空对象时转 UIView 得 nil
        return object_getIvar(mapView, ivar) as? UIView
    }

    /// 给 `root` 子树里的每张百度地图（`BMKMapView` 及子类）压一次 logo，返回压下去的张数
    /// （logo 本就隐藏的不计）。
    ///
    /// 调用方只需保证「地图建好后调一次」：一张地图实例的 logo 在 init 时建、活到 dealloc，SDK
    /// 自身不会置回可见（8.0.0 反汇编实证：动它 `isHidden` 的只有 `BMKMultiNaviView.showLogo`，
    /// 导航页没人置 YES）。
    @discardableResult
    static func hide(in root: UIView) -> Int {
        var hidden = 0
        if let map = root as? BMKMapView, let logo = view(of: map), !logo.isHidden {
            logo.isHidden = true
            hidden = 1
        }
        return hidden + root.subviews.reduce(0) { $0 + hide(in: $1) }
    }
}

/// 隐藏百度 logo 的底图。取 logo 见 `BaiduMapLogo`。
///
/// 时机：进窗口、布局、加子视图三处压 `isHidden`，外加 KVO `isHidden`（SDK 若置回 NO 立即
/// 压回去）——1128 写的防御式实现（按 `BaiduMapLogo.hide(in:)` 的结论压一次即可），已真机
/// 验证、行为无误，保留不动。
/// `didAddSubview` 在 `super.init` 期间也会被调（SDK 初始化时就加子视图），
/// Swift 相位 1 期间碰存储属性会崩——用 `window != nil` 挡掉初始化期（进窗口
/// 后 `didMoveToWindow` 必再压一次，不漏）。
final class ARWalkBaiduMapView: BMKMapView {
    private var logoObservation: NSKeyValueObservation?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil else { return }
        BaiduMapLogo.hide(in: self)
        observeLogoIfNeeded()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        BaiduMapLogo.hide(in: self)
        observeLogoIfNeeded()
    }

    override func didAddSubview(_ subview: UIView) {
        super.didAddSubview(subview)
        guard window != nil else { return }   // 初始化期：不碰 self 的存储属性
        BaiduMapLogo.hide(in: self)
    }

    private func observeLogoIfNeeded() {
        guard logoObservation == nil, let logo = BaiduMapLogo.view(of: self) else { return }
        logo.isHidden = true
        logoObservation = logo.observe(\.isHidden, options: [.new]) { view, change in
            if change.newValue == false { view.isHidden = true }   // SDK 置回可见 → 再压回去
        }
    }
}
#endif
