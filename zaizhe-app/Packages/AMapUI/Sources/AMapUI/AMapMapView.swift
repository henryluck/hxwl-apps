import AMapKit
import Capabilities
import CoreKit
import CoreLocation
import SwiftUI
import UIKit

// MARK: - 配置驱动的 MAMapView 封装（AMapViews 五类视图共用）

/// 标注规格（id 形如 "member-<userId>" / "fence-center" / "sos" / "start" / "latest"）
struct MapAnnotationSpec: Equatable, Identifiable {
    enum PinStyle: Equatable {
        case member, home, sos, start, latest, fence
    }

    let id: String
    let coordinate: MapCoordinate
    let title: String
    var pinStyle: PinStyle = .member
    var draggable = false
    /// 非 nil 时点按回调 userId（首页小地图点成员）
    var memberUserId: Int? = nil
}

/// 圆形范围（围栏；GCJ-02 中心 + 米制半径）
struct AMapCircleSpec: Equatable {
    let center: MapCoordinate
    let radiusMeters: Double
}

/// 地图配置（AMapViews 工厂每次渲染重建；updateUIView 按数据差异刷新叠加层）
struct AMapMapConfig {
    var annotations: [MapAnnotationSpec] = []
    var circle: AMapCircleSpec? = nil
    var polylines: [[MapCoordinate]] = []
    /// 折线颜色（hex 无 #；与 polylines 等长，缺省用旧版深紫）。V4.12.3 重复路段着色用
    var polylineColors: [String] = []
    /// 折线宽度（pt；V4.12.3 固定 3）
    var polylineWidth: CGFloat = 4
    /// 高亮的折线下标集合（V4.12.5 T17：选中移动段 → 该段路段保持原色，其余折线淡化）。
    /// nil / 空 = 无选中，全部原色。下标与 polylines 一一对应（按段标识而非列表下标，
    /// 由页面侧按时间范围映射）。
    var highlightedPolylineIndexes: Set<Int>? = nil
    /// 仅在已获定位授权后为 true（AMapPrivacy.isLocationAuthorized 门控，spec §5.6）
    var showsUserLocation = false
    /// 居中请求（配合 centerToken：token 变化才执行，避免重复 setCenter）。
    /// centerToken = 0 表示「无指令」（协调器初值同为 0）：首帧要不要居中由调用方决定
    /// ——TrackMapView 有轨迹时首帧不居中（走 fitOverlays），无轨迹时 onAppear 置 token
    /// 发指令（I1 口径）；其余工厂传 1 表示首帧即居中。
    var centerOn: MapCoordinate? = nil
    var centerToken = 0
    var zoomLevel: CGFloat = 14
    /// 用户侧相机指令（Task 48 收尾修复 C-1：轨迹页 ＋／−／准星钮）。
    /// 与 centerToken 分轨：centerToken 管首帧居中（含 setZoomLevel(config.zoomLevel)），
    /// camera 管用户在屏操作——zoom ±1 相对**当前**级别（夹在地图允许范围内），
    /// recenter 只 setCenter、不改缩放（沿用居中分支会重置用户的缩放）。
    /// 默认无指令，其余工厂调用点不受影响。
    var camera: MapCameraRequest = .none
    /// 视野包络全部叠加层（轨迹全览）
    var fitOverlays = false
    var onTapCoordinate: (MapCoordinate) -> Void = { _ in }
    var onTapMember: (Int) -> Void = { _ in }
    var onCenterDragged: (MapCoordinate) -> Void = { _ in }
}

/// MAMapView 的 SwiftUI 封装（保留高德 logo 与版权标识，不做隐藏——spec §5.6；
/// 参考工程的 minimizeLogo 不移植）
struct AMapMapView: UIViewRepresentable {
    let config: AMapMapConfig
    let apiKey: String

    func makeUIView(context: Context) -> MAMapView {
        AMapPrivacy.configureIfNeeded(key: apiKey)
        let view = MAMapView(frame: .zero)
        // 个性化样式优先级高于 mapType，必须显式关掉（参考 makeMapUIView 同款注释）
        view.customMapStyleEnabled = false
        view.overrideUserInterfaceStyle = .light
        view.isRotateEnabled = false
        view.delegate = context.coordinator
        view.zoomLevel = config.zoomLevel
        // showsUserLocation 门控：未授权不开蓝点（SDK 开蓝点会自行拉授权框）
        view.showsUserLocation = config.showsUserLocation && AMapPrivacy.isLocationAuthorized
        if view.showsUserLocation {
            view.userTrackingMode = .follow
        }
        // 围栏编辑：点按改中心
        let tap = UITapGestureRecognizer(target: context.coordinator,
                                         action: #selector(Coordinator.handleTap(_:)))
        tap.delegate = context.coordinator
        view.addGestureRecognizer(tap)
        // 授权联动：任何入口授权落定后自动补开蓝点（参考 authWatchManager :1311-1345）
        context.coordinator.attachAuthWatcherIfNeeded()
        return view
    }

    func updateUIView(_ view: MAMapView, context: Context) {
        context.coordinator.apply(config, to: view)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(config: config)
    }

    // MARK: 协调器（叠加层 diff、点按/拖动回调、授权联动）

    final class Coordinator: NSObject, MAMapViewDelegate, UIGestureRecognizerDelegate,
                             CLLocationManagerDelegate {
        private var config: AMapMapConfig
        private var lastAnnotations: [MapAnnotationSpec] = []
        private var lastCircle: AMapCircleSpec?
        /// 当前加到地图上的圆（添加时实例；R-iOS-41 删旧圆用它按身份摘除）
        private var addedCircle: MACircle?
        private var lastPolylines: [[MapCoordinate]] = []
        /// 已加折线 → 颜色 hex（按 overlay 身份登记；rendererFor 查色）
        private var strokeColorsByOverlay: [ObjectIdentifier: String] = [:]
        /// 折线实例 → polylines 下标（V4.12.5 T17 高亮判定用）
        private var polylineIndexByOverlay: [ObjectIdentifier: Int] = [:]
        private var lastHighlightedPolylineIndexes: Set<Int>? = nil
        private var lastPolylineColors: [String] = []
        /// 已执行的居中指令 token（0 = 尚无指令，I1：首帧是否居中由 config 的 centerToken 决定）
        private var lastCenterToken = 0
        /// 已执行的用户相机指令 id（Task 48 收尾修复 C-1；按 config.camera.id 变化执行一次）
        private var lastCameraID = 0
        private var lastFitToken = false
        private var authWatchManager: CLLocationManager?
        private weak var mapView: MAMapView?
        /// 本次 apply 里发生移动/换标题的 spec id（viewFor 对重加钉关掉落下动画；
        /// addAnnotations 返回后清空——若 SDK 延迟回调 viewFor 则该次抑制失效，仅表现为
        /// 多一次落下动画，无功能影响，留待模拟器冒烟核对）
        private var pendingNoDropIDs: Set<String> = []

        /// 围栏中心标：28pt 紫色实心圆 + 白环，图像中心即真实坐标（centerOffset 归零）。
        /// 用 UIGraphicsImageRenderer 现画，不引入资源文件；@2x/@3x 按屏幕 scale 出图。
        static let fenceCenterImage: UIImage = {
            let side: CGFloat = 28
            let format = UIGraphicsImageRendererFormat.default()
            format.scale = UIScreen.main.scale
            let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format)
            return renderer.image { ctx in
                let cg = ctx.cgContext
                let rect = CGRect(x: 0, y: 0, width: side, height: side)
                cg.setFillColor(UIColor.white.cgColor)
                cg.addPath(UIBezierPath(ovalIn: rect).cgPath)
                cg.fillPath()
                cg.setFillColor(UIColor(red: 0.46, green: 0.36, blue: 0.77, alpha: 1).cgColor)
                cg.addPath(UIBezierPath(ovalIn: rect.insetBy(dx: 4, dy: 4)).cgPath)
                cg.fillPath()
            }
        }()

        init(config: AMapMapConfig) {
            self.config = config
            super.init()
        }

        func apply(_ newConfig: AMapMapConfig, to view: MAMapView) {
            config = newConfig
            mapView = view
            if newConfig.annotations != lastAnnotations {
                lastAnnotations = newConfig.annotations
                // N1 按 id 增量（修正上轮 M6 回归）：MAMapKit 没有「外部更新自定义标注坐标」
                // 的通道——MAAnnotation.coordinate 协议侧只读、setCoordinate: 仅拖拽方向回写、
                // 普通 Swift 存储属性赋值不产生 KVO，SDK 感知不到就地改坐标。因此坐标或标题
                // 变化的标注走**单钉 remove + re-add**（零 KVO 依赖）；只删消失的、只加新增的，
                // 未变化的标注不动（不再整组删加，避免拖动结束重放 drop 动画）。
                var existingByID: [String: MapAnnotation] = [:]
                for case let annotation as MapAnnotation in view.annotations ?? [] {
                    existingByID[annotation.specID] = annotation
                }
                let newIDs = Set(newConfig.annotations.map(\.id))
                var movedSpecIDs = Set<String>()
                var removedAnnotations: [MapAnnotation] = []
                var addedAnnotations: [MapAnnotation] = []
                for spec in newConfig.annotations {
                    guard let existing = existingByID[spec.id] else {
                        addedAnnotations.append(MapAnnotation(spec: spec))
                        continue
                    }
                    let newCoordinate = CLLocationCoordinate2D(latitude: spec.coordinate.latitude,
                                                               longitude: spec.coordinate.longitude)
                    let coordinateChanged = existing.coordinate.latitude != newCoordinate.latitude
                        || existing.coordinate.longitude != newCoordinate.longitude
                    let titleChanged = existing.title != spec.title
                    // 测试反馈（12.24 表 row=28，二次根因）：围栏中心标**不走 remove + re-add**。
                    // 拖动结束时 SDK 已经通过 setCoordinate 把落点就地写进 annotation，此时
                    // 若 SwiftUI 把新坐标回灌进 config 再触发单钉重建，高德会把新建标注放回
                    // 复用视图的旧 frame——表现为「钉子跳回原处 / 与手指落点错开」，与
                    // centerOffset 无关（前几轮只改 centerOffset 故始终修不好）。
                    // 测试反馈（12.28 表 row=28 三次根因）：上一轮把围栏钉的坐标差异**一律**跳过，
                    // 却漏了「点按地图 / 搜索结果选点」这条外部改坐标路径——它不经 SDK 拖拽，
                    // annotation 坐标仍是旧的，跳过后钉子留在原地、只有圆跟着走（真机录屏：
                    // 点地图后圆已移到手指处，钉子仍停在左上角，下一帧才追上）。
                    // 现按来源分流：
                    //   · 拖动结束回灌：annotation 坐标已由 SDK 就地写 == spec 坐标 → 不动（上轮修复）
                    //   · 外部改坐标（点按/搜索）：annotation 仍是旧坐标 ≠ spec → **就地**改坐标并
                    //     同步视图 frame；不走 remove+re-add（同 runloop 内重建会被放回复用视图旧 frame）
                    if spec.pinStyle == .fence {
                        if coordinateChanged {
                            existing.setCoordinate(newCoordinate)
                            if let unmanaged = view.perform(Selector(("viewForAnnotation:")),
                                                            with: existing),
                               let annotationView = unmanaged.takeUnretainedValue()
                                   as? MAAnnotationView {
                                annotationView.center = view.convert(newCoordinate, toPointTo: view)
                            }
                        }
                        if existing.specDraggable != spec.draggable {
                            existing.specDraggable = spec.draggable
                            if let unmanaged = view.perform(Selector(("viewForAnnotation:")),
                                                            with: existing),
                               let annotationView = unmanaged.takeUnretainedValue()
                                   as? MAAnnotationView {
                                annotationView.isDraggable = spec.draggable
                            }
                        }
                        continue
                    }
                    if coordinateChanged || titleChanged {
                        // 单钉移除 + 重新加入（新建对象带新坐标/标题/拖拽开关）
                        movedSpecIDs.insert(spec.id)
                        removedAnnotations.append(existing)
                        addedAnnotations.append(MapAnnotation(spec: spec))
                    } else if existing.specDraggable != spec.draggable {
                        // 坐标/标题没变但可编辑性翻转：同步存续视图的 isDraggable
                        //（模型与视图层都更新——viewFor 只在创建/复用重绑时设置一次）。
                        // 取回 API viewForAnnotation: 在 MAMapKit/AMapNaviKit 双模块重复声明 →
                        // Swift 歧义（同 addOverlay:/removeOverlay: 坑），走参考工程的
                        // perform(Selector) 逃逸通道；getter 返回 autoreleased 对象 →
                        // takeUnretainedValue
                        existing.specDraggable = spec.draggable
                        if let unmanaged = view.perform(Selector(("viewForAnnotation:")),
                                                        with: existing),
                           let annotationView = unmanaged.takeUnretainedValue()
                               as? MAPinAnnotationView {
                            annotationView.isDraggable = spec.draggable
                        }
                    }
                }
                for (specID, existing) in existingByID where !newIDs.contains(specID) {
                    removedAnnotations.append(existing)
                }
                if !removedAnnotations.isEmpty {
                    view.removeAnnotations(removedAnnotations)
                }
                if !addedAnnotations.isEmpty {
                    // viewFor 期间按 movedSpecIDs 关掉重加钉的落下动画（apply 末尾清空）
                    pendingNoDropIDs = movedSpecIDs
                    view.addAnnotations(addedAnnotations)
                }
                pendingNoDropIDs = []
            }
            if newConfig.circle != lastCircle {
                lastCircle = newConfig.circle
                // R-iOS-41：删旧圆必须用添加时持有的那个实例——removeOverlay 按对象身份匹配，
                // 新建一个 MACircle(center:radius:) 去删永远删不掉（围栏每改一次半径/中心就
                // 叠一层新圆）。不能用 view.overlays 按类型取：SDK 的定位精度圈
                // userLocationAccuracyCircle 也是 MACircle，按类型会误删。折线与标注的删除
                // 路径均按 view.overlays / view.annotations 现存实例操作，无同类问题。
                //（addOverlay:/removeOverlay: 在 MAMapKit/AMapNaviKit 双模块重复声明 → Swift
                // 歧义，单数通道改走参考工程的 add(_)/removeOverlays([_]) 口径。）
                if let addedCircle {
                    view.removeOverlays([addedCircle])
                }
                addedCircle = nil
                if let circle = newConfig.circle {
                    let overlay = MACircle(center: CLLocationCoordinate2D(latitude: circle.center.latitude,
                                                                          longitude: circle.center.longitude),
                                           radius: circle.radiusMeters)
                    view.add(overlay)
                    addedCircle = overlay
                }
            }
            if newConfig.polylines != lastPolylines || newConfig.polylineColors != lastPolylineColors {
                lastPolylines = newConfig.polylines
                lastPolylineColors = newConfig.polylineColors
                let oldLines = (view.overlays ?? []).compactMap { $0 as? MAPolyline }
                view.removeOverlays(oldLines)
                strokeColorsByOverlay.removeAll()
                // V4.12.3 TR05：浅 → 深顺序绘制，深色后画压在浅色上（重合时视觉以最深一次为准）
                for (index, segment) in newConfig.polylines.enumerated() {
                    var coords = segment.map {
                        CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude)
                    }
                    // MAPolyline 用可失败初始化器（polylineWithCoordinates:count: 的 Swift
                    // 导入名，参考 showRoutes 同款；factory 写法 polyline(withCoordinates:) 不存在）
                    guard !coords.isEmpty,
                          let polyline = MAPolyline(coordinates: &coords,
                                                    count: UInt(coords.count)) else { continue }
                    view.add(polyline)
                    strokeColorsByOverlay[ObjectIdentifier(polyline)] =
                        index < newConfig.polylineColors.count ? newConfig.polylineColors[index] : "765CC4"
                    polylineIndexByOverlay[ObjectIdentifier(polyline)] = index
                }
            }
            // V4.12.5 T17：选中态变化 → 不重画折线，只让渲染器重取样式（摘旧例重加会丢身份；
            // 走 renderer 的 strokeColor 需触发重绘——对每条折线执行 renderer.setNeedsUpdate 不可达，
            // 因此用「移除 + 重新加入同一实例」让 SDK 重新创建 renderer）
            if newConfig.highlightedPolylineIndexes != lastHighlightedPolylineIndexes {
                lastHighlightedPolylineIndexes = newConfig.highlightedPolylineIndexes
                let lines = (view.overlays ?? []).compactMap { $0 as? MAPolyline }
                if !lines.isEmpty {
                    view.removeOverlays(lines)
                    for line in lines {
                        view.add(line)
                        if let idx = polylineIndexByOverlay[ObjectIdentifier(line)] {
                            strokeColorsByOverlay[ObjectIdentifier(line)] = lastPolylineColors.indices.contains(idx)
                                ? lastPolylineColors[idx] : "765CC4"
                        }
                    }
                }
            }
            // M2 蓝点门控双向开关：want = 配置要求 && 已获授权——授权联动回调同口径。
            // 配置为 false 的地图授权后也不出蓝点（目标态与当前态不同才写，避免打断跟随动画）
            let wantUserLocation = newConfig.showsUserLocation && AMapPrivacy.isLocationAuthorized
            if view.showsUserLocation != wantUserLocation {
                view.showsUserLocation = wantUserLocation
                view.userTrackingMode = wantUserLocation ? .follow : .none
            }
            if newConfig.centerToken != lastCenterToken, let center = newConfig.centerOn {
                lastCenterToken = newConfig.centerToken
                // 先 zoom 后 center（zoom 锚点位移不吞 center 指令，参考 trackMapCenter 注释）
                view.setZoomLevel(newConfig.zoomLevel, animated: false)
                view.setCenter(CLLocationCoordinate2D(latitude: center.latitude,
                                                      longitude: center.longitude),
                               animated: true)
            }
            // 用户侧相机指令（Task 48 收尾修复 C-1）：按 id 变化执行一次。
            // zoom ±1 相对当前级别（夹在地图允许范围内）；recenter 只 setCenter、
            // 不带 setZoomLevel——居中分支顺带的 zoom 重置会覆盖用户的缩放。
            if newConfig.camera.id != lastCameraID, let action = newConfig.camera.action {
                lastCameraID = newConfig.camera.id
                switch action {
                case .zoomIn:
                    view.setZoomLevel(min(view.zoomLevel + 1, view.maxZoomLevel), animated: true)
                case .zoomOut:
                    view.setZoomLevel(max(view.zoomLevel - 1, view.minZoomLevel), animated: true)
                case .recenter:
                    if let center = newConfig.centerOn {
                        view.setCenter(CLLocationCoordinate2D(latitude: center.latitude,
                                                              longitude: center.longitude),
                                       animated: true)
                    }
                case let .focus(lat, lng):
                    // V4.12.5 T17：停留行 → 聚焦停留中心（街道级），先缩放后居中
                    view.setZoomLevel(max(view.zoomLevel, 17), animated: true)
                    view.setCenter(CLLocationCoordinate2D(latitude: lat, longitude: lng), animated: true)
                case let .fit(points):
                    // V4.12.5 T17：移动行 → 包络该段起终（单点退化为聚焦）
                    guard let first = points.first else { return }
                    if points.count == 1 {
                        view.setZoomLevel(max(view.zoomLevel, 17), animated: true)
                        view.setCenter(CLLocationCoordinate2D(latitude: first.lat, longitude: first.lng),
                                       animated: true)
                        return
                    }
                    // MAMapPoint 包络（与 FenceOverviewMapView.fitCamera 同口径，像素单位由 SDK 换算）
                    let mapPoints = points.map {
                        MAMapPointForCoordinate(CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lng))
                    }
                    guard let firstPt = mapPoints.first else { return }
                    var minX = firstPt.x, minY = firstPt.y, maxX = firstPt.x, maxY = firstPt.y
                    for p in mapPoints.dropFirst() {
                        minX = min(minX, p.x); minY = min(minY, p.y)
                        maxX = max(maxX, p.x); maxY = max(maxY, p.y)
                    }
                    // 退化（单点 / 同一像素）：撑开最小跨度，避免 setVisibleMapRect 得到无穷缩放
                    if maxX - minX < 200 { let c = (maxX + minX) / 2; minX = c - 100; maxX = c + 100 }
                    if maxY - minY < 200 { let c = (maxY + minY) / 2; minY = c - 100; maxY = c + 100 }
                    view.setVisibleMapRect(MAMapRectMake(minX, minY, maxX - minX, maxY - minY),
                                           edgePadding: UIEdgeInsets(top: 48, left: 48, bottom: 48, right: 48),
                                           animated: true)
                }
            }
            if newConfig.fitOverlays != lastFitToken {
                lastFitToken = newConfig.fitOverlays
                if newConfig.fitOverlays {
                    fitOverlays(to: view)
                }
            }
        }

        /// 视野包络全部叠加层（参考 fitTrack :1230-1252 的 bounding mapRect 口径）。
        /// overlays 元素是 Any（NSArray 无标注导入）；boundingMapRect 走具体类取
        ///（MAOverlay existential 侧该成员被导入成方法——build 报错口径；
        /// 参考 fitTrack 同样用具体类 MAPolyline 的属性）。
        private func fitOverlays(to view: MAMapView) {
            let rects = (view.overlays ?? []).compactMap { overlay -> (minX: Double, minY: Double, maxX: Double, maxY: Double)? in
                let rect: MAMapRect
                if let polyline = overlay as? MAPolyline {
                    rect = polyline.boundingMapRect
                } else if let circle = overlay as? MACircle {
                    rect = circle.boundingMapRect
                } else {
                    return nil
                }
                return (rect.origin.x, rect.origin.y,
                        rect.origin.x + rect.size.width, rect.origin.y + rect.size.height)
            }
            guard let first = rects.first else { return }
            var minX = first.minX
            var minY = first.minY
            var maxX = first.maxX
            var maxY = first.maxY
            for rect in rects.dropFirst() {
                minX = min(minX, rect.minX)
                minY = min(minY, rect.minY)
                maxX = max(maxX, rect.maxX)
                maxY = max(maxY, rect.maxY)
            }
            view.setVisibleMapRect(MAMapRectMake(minX, minY, maxX - minX, maxY - minY),
                                   edgePadding: UIEdgeInsets(top: 60, left: 60, bottom: 60, right: 60),
                                   animated: true)
        }

        // MARK: 点按 / 拖动回调

        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            guard let view = mapView else { return }
            let point = gesture.location(in: view)
            let coordinate = view.convert(point, toCoordinateFrom: nil)
            config.onTapCoordinate(MapCoordinate(latitude: coordinate.latitude,
                                                 longitude: coordinate.longitude))
        }

        public func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                                      shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            true   // 地图平移/捏合手势共存
        }

        public func mapView(_ mapView: MAMapView, viewFor annotation: any MAAnnotation)
            -> MAAnnotationView? {
            // 蓝点交给 SDK（返回 nil 用默认样式）
            if annotation is MAUserLocation {
                return nil
            }
            // 围栏中心标走普通 MAAnnotationView（自绘圆图，锚点=图像中心）；其余样式沿用
            // MAPinAnnotationView 大头针（锚点=底尖，成员/家/SOS 等到达点语义）。
            if let mapAnnotation = annotation as? MapAnnotation, mapAnnotation.specStyle == .fence {
                let identifier = "zaizhe.fenceCenter"
                // 初始化器为 ObjC 可失败导入：新建失败时退回复用队列，仍失败则本帧不显示
                let reused = mapView.dequeueReusableAnnotationView(withIdentifier: identifier)
                    as? MAAnnotationView
                guard let fenceView = reused
                        ?? MAAnnotationView(annotation: annotation, reuseIdentifier: identifier) else {
                    return reused
                }
                fenceView.annotation = annotation
                // 测试反馈（12.24 表 row=28）：此前用 MAPinAnnotationView 默认大头针（锚点=
                // 底尖）+ centerOffset(0,-12) 做视觉补偿——但 centerOffset 只挪图片不挪坐标：
                // 拖动结束时 SDK 按钉视图「底尖」落点算新坐标，钉身却整体在坐标上方，于是
                // 「手动位置和选中的位置不符合」。改为以中心为锚的圆形中心标，centerOffset
                // 归零：点击/拖动落点与圆心严格一致，也符合「围栏中心点」语义（不是到达点）。
                fenceView.image = Self.fenceCenterImage
                fenceView.centerOffset = .zero
                fenceView.canShowCallout = false
                fenceView.isDraggable = mapAnnotation.specDraggable
                return fenceView
            }
            let identifier = "zaizhe.pin"
            var annotationView = mapView.dequeueReusableAnnotationView(withIdentifier: identifier)
                as? MAPinAnnotationView
            if annotationView == nil {
                annotationView = MAPinAnnotationView(annotation: annotation, reuseIdentifier: identifier)
                annotationView?.animatesDrop = true
            } else {
                annotationView?.annotation = annotation
            }
            // M5：气泡只在有标题时启用（复用视图也随标注同步）——轨迹起点钉 title 为空，
            // 原型起点标注不带文字，不该弹「最新位置」式气泡
            annotationView?.canShowCallout = !(annotation.title ?? "").isEmpty
            if let mapAnnotation = annotation as? MapAnnotation {
                // N1：单钉重加（移动/换标题）不重放落下动画——本次 apply 记录的移动 id；
                // 新建与复用队列取回的视图都要覆盖（复用视图带着上次的 animatesDrop=true）
                if pendingNoDropIDs.contains(mapAnnotation.specID) {
                    annotationView?.animatesDrop = false
                }
                annotationView?.isDraggable = mapAnnotation.specDraggable
                switch mapAnnotation.specStyle {
                case .member, .home: annotationView?.pinColor = .purple
                case .fence: break   // 已在上方走 MAAnnotationView 分支返回
                case .sos, .latest: annotationView?.pinColor = .red
                case .start: annotationView?.pinColor = .green
                }
            }
            return annotationView
        }

        public func mapView(_ mapView: MAMapView, didSelect annotationView: MAAnnotationView) {
            guard let mapAnnotation = annotationView.annotation as? MapAnnotation,
                  let userId = mapAnnotation.specMemberUserId else { return }
            config.onTapMember(userId)
        }

        public func mapView(_ mapView: MAMapView, annotationView view: MAAnnotationView,
                            didChange newState: MAAnnotationViewDragState,
                            fromOldState oldState: MAAnnotationViewDragState) {
            guard newState == .ending,
                  view.annotation is MapAnnotation else { return }
            let coordinate = view.annotation?.coordinate ?? CLLocationCoordinate2D()
            config.onCenterDragged(MapCoordinate(latitude: coordinate.latitude,
                                                 longitude: coordinate.longitude))
        }

        // MARK: 叠加层渲染（折线与圆的样式）

        public func mapView(_ mapView: MAMapView, rendererFor overlay: any MAOverlay)
            -> MAOverlayRenderer? {
            if let circle = overlay as? MACircle {
                // renderer 初始化器可失败（initWithCircle: 的 Swift 导入），解包后再设样式
                guard let renderer = MACircleRenderer(circle: circle) else { return nil }
                renderer.fillColor = UIColor(red: 0x76 / 255.0, green: 0x5C / 255.0, blue: 0xC4 / 255.0,
                                             alpha: 0.12)
                renderer.strokeColor = UIColor(red: 0x76 / 255.0, green: 0x5C / 255.0, blue: 0xC4 / 255.0,
                                               alpha: 0.66)
                renderer.lineWidth = 1.5
                return renderer
            }
            if let polyline = overlay as? MAPolyline {
                guard let renderer = MAPolylineRenderer(polyline: polyline) else { return nil }
                // V4.12.3 TR05：按 overlay 身份取色（加入时登记）；3 pt 不透明实线、圆角
                let hex = strokeColorsByOverlay[ObjectIdentifier(polyline)] ?? "765CC4"
                // V4.12.5 T17：选中移动段时，非该段的折线淡化（保留色相，不另配色）
                if let highlighted = config.highlightedPolylineIndexes, !highlighted.isEmpty,
                   let idx = polylineIndexByOverlay[ObjectIdentifier(polyline)], !highlighted.contains(idx) {
                    let base = Self.uiColor(hex: hex)
                    renderer.strokeColor = base.withAlphaComponent(0.22)
                    renderer.lineWidth = max(config.polylineWidth - 1, 1.5)
                } else {
                    renderer.strokeColor = Self.uiColor(hex: hex)
                    renderer.lineWidth = config.polylineWidth
                }
                renderer.lineJoinType = kMALineJoinRound
                renderer.lineCapType = kMALineCapRound
                return renderer
            }
            return nil
        }

        /// hex（无 #）→ UIColor（CoreKit 未提供 UIColor(hex:)；AMapUI 不依赖 GuardianKit）
        private static func uiColor(hex: String) -> UIColor {
            var value: UInt64 = 0
            Scanner(string: hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted))
                .scanHexInt64(&value)
            return UIColor(red: CGFloat((value >> 16) & 0xFF) / 255,
                           green: CGFloat((value >> 8) & 0xFF) / 255,
                           blue: CGFloat(value & 0xFF) / 255, alpha: 1)
        }

        // MARK: 授权联动（参考 authWatchManager :1311-1345 的移植）

        func attachAuthWatcherIfNeeded() {
            guard authWatchManager == nil else { return }
            let manager = CLLocationManager()
            manager.delegate = self
            authWatchManager = manager
        }

        func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
            let status = manager.authorizationStatus
            let authorized = status == .authorizedAlways || status == .authorizedWhenInUse
            Task { @MainActor in
                guard let view = mapView else { return }
                // M2：授权不越过配置——联动目标 = 已授权 && 本图配置要求蓝点。
                // 五类工厂现都传 false；后续任务要蓝点由工厂显式传 showsUserLocation: true
                let want = authorized && config.showsUserLocation
                if view.showsUserLocation != want {
                    view.showsUserLocation = want
                    view.userTrackingMode = want ? .follow : .none
                }
            }
        }
    }
}

// MARK: - 标注对象（MAAnnotation 的 Swift 实现；setCoordinate 供拖动回调）

final class MapAnnotation: NSObject, MAAnnotation {
    /// id 透传自 MapAnnotationSpec（拖动/点按回调侧用它识别）
    let specID: String
    let specStyle: MapAnnotationSpec.PinStyle
    /// 可编辑性随配置翻转（围栏页编辑态开/关；M6 按 id 复用时就地更新）
    var specDraggable: Bool
    let specMemberUserId: Int?
    var coordinate = CLLocationCoordinate2D()
    var title: String!
    var subtitle: String!

    init(spec: MapAnnotationSpec) {
        self.specID = spec.id
        self.specStyle = spec.pinStyle
        self.specDraggable = spec.draggable
        self.specMemberUserId = spec.memberUserId
        self.coordinate = CLLocationCoordinate2D(latitude: spec.coordinate.latitude,
                                                 longitude: spec.coordinate.longitude)
        self.title = spec.title
        self.subtitle = nil
        super.init()
    }

    /// 拖动时由 SDK 调（MAAnnotation @optional；围栏中心拖动落点）
    func setCoordinate(_ newCoordinate: CLLocationCoordinate2D) {
        coordinate = newCoordinate
    }
}
