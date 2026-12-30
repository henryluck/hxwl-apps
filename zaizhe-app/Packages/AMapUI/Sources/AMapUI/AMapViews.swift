import AMapKit
import CoreKit
import Capabilities
import GuardianCore
import Combine
import Foundation
import SwiftUI

// MARK: - MapViews 高德实现（首页小地图 / 轨迹地图 / 围栏地图 / SOS 位置卡 / 地点小地图卡）
// 所有坐标入参一律 GCJ-02（spec §5.6；WGS-84 → GCJ-02 的转换由调用方经
// GuardianCore.CoordinateTransform 完成，本包不再转）。

public final class AMapViews: NSObject, MapViews {
    /// 首启队列放行通知（门控期占位视图收到后换真图；参考 privacyReleaseNotification :42-43）
    public static let privacyReleaseNotification = Notification.Name("zaizhe.amapPrivacyRelease")
    /// 队列是否已放行（壳层启动序列处置位；未放行或未配置时所有视图画「地图服务未就绪」占位，
    /// 参考 awaitingQueueRelease/isWarmingUp :53-79）
    private static var queueReleased = false
    /// releaseForFirstLaunchQueue 配置 SDK 用的 key（init 时登记）
    private static var storedKey = ""

    public static var queueReleasedSnapshot: Bool { queueReleased }

    /// 首启队列放行（壳层在引导/订阅页序列结束后调用；幂等）。执行：隐私同意 → SDK 配置 → 广播重建。
    /// 唯一在这里执行隐私同意——SDK 收到同意会自行拉起定位授权框，「同意时机=弹框时机」
    /// 必须由壳层首启队列控制（参考 releaseForFirstLaunchQueue :53-62 与 :30-41 注释）
    public static func releaseForFirstLaunchQueue() {
        guard !queueReleased else { return }
        queueReleased = true
        if !storedKey.isEmpty {
            AMapPrivacy.perform()
            AMapPrivacy.configureIfNeeded(key: storedKey)
        }
        NotificationCenter.default.post(name: privacyReleaseNotification, object: nil)
    }

    private let key: String

    public init(key: String) {
        self.key = key
        super.init()
        if Self.storedKey.isEmpty {
            Self.storedKey = key
        }
    }

    // MARK: MapViews

    public func homeMiniMap(members: [MapMemberMarker],
                            onTapMember: @escaping (Int) -> Void) -> AnyView {
        AnyView(GatedMapView(placeholderText: "地图服务未就绪") {
            AMapMapView(
                config: AMapMapConfig(
                    annotations: members.map {
                        MapAnnotationSpec(id: "member-\($0.userId)",
                                          coordinate: MapCoordinate(latitude: $0.latitude,
                                                                    longitude: $0.longitude),
                                          title: $0.name,
                                          pinStyle: .member,
                                          memberUserId: $0.userId)
                    },
                    centerOn: members.first.map {
                        MapCoordinate(latitude: $0.latitude, longitude: $0.longitude)
                    },
                    centerToken: 1,
                    onTapMember: onTapMember),
                apiKey: self.key)
        })
    }

    public func trackMap(segments: [MapTrackSegment], latest: MapCoordinate?,
                         camera: MapCameraRequest,
                         highlightedSegmentIndexes: Set<Int>? = nil) -> AnyView {
        // R-iOS-42：轨迹地图同样经门控容器——不满足「已放行且已配置」不创建任何 MAMapView。
        // camera（Task 48 收尾 C-1）：门控未放行时闭包不执行、指令自然无效。
        AnyView(GatedMapView(placeholderText: "地图服务未就绪") {
            TrackMapView(segments: segments, latest: latest, camera: camera,
                         highlightedSegmentIndexes: highlightedSegmentIndexes, apiKey: self.key)
        })
    }

    public func fenceMap(center: MapCoordinate, radiusMeters: Double, editable: Bool,
                         onCenterChanged: @escaping (MapCoordinate) -> Void) -> AnyView {
        // R-iOS-42：围栏地图同上
        AnyView(GatedMapView(placeholderText: "地图服务未就绪") {
            FenceMapView(initialCenter: center, radiusMeters: radiusMeters, editable: editable,
                         apiKey: self.key, onCenterChanged: onCenterChanged)
        })
    }

    /// R-fam-22：围栏总览（原型 fences 总览图 child.html:1291–1297）——全部地点的图钉与
    /// 围栏圆、所选地点高亮，点图钉回调该地点 id。门控占位与既有工厂方法一致。
    public func fenceOverview(pins: [MapFencePin], selectedId: Int?,
                              onTap: @escaping (Int) -> Void) -> AnyView {
        AnyView(GatedMapView(placeholderText: "地图服务未就绪") {
            FenceOverviewMapView(pins: pins, selectedId: selectedId,
                                 apiKey: self.key, onTap: onTap)
        })
    }

    public func sosLocationCard(latitude: Double?, longitude: Double?) -> AnyView {
        guard let latitude, let longitude else {
            // spec §4.4：拿不到求助位置 → SOSCopy.noLocation（文案单一事实源，Task 44 6g-6）
            return AnyView(MapPlaceholderView(text: SOSCopy.noLocation))
        }
        return AnyView(GatedMapView(placeholderText: "地图服务未就绪") {
            AMapMapView(
                config: AMapMapConfig(
                    annotations: [MapAnnotationSpec(id: "sos",
                                                    coordinate: MapCoordinate(latitude: latitude,
                                                                              longitude: longitude),
                                                    title: "求助位置",
                                                    pinStyle: .sos)],
                    centerOn: MapCoordinate(latitude: latitude, longitude: longitude),
                    centerToken: 1,
                    zoomLevel: 16),
                apiKey: self.key)
        })
    }

    public func placeCard(name: String, latitude: Double?, longitude: Double?,
                          radiusMeters: Double?) -> AnyView {
        guard let latitude, let longitude else {
            // 「家」待设置口径：坐标为 nil 画占位（围栏页可改）
            return AnyView(MapPlaceholderView(text: "「\(name)」位置待设置"))
        }
        return AnyView(GatedMapView(placeholderText: "地图服务未就绪") {
            AMapMapView(
                config: AMapMapConfig(
                    annotations: [MapAnnotationSpec(id: "place",
                                                    coordinate: MapCoordinate(latitude: latitude,
                                                                              longitude: longitude),
                                                    title: name,
                                                    pinStyle: .home)],
                    circle: radiusMeters.map {
                        AMapCircleSpec(center: MapCoordinate(latitude: latitude, longitude: longitude),
                                       radiusMeters: $0)
                    },
                    centerOn: MapCoordinate(latitude: latitude, longitude: longitude),
                    centerToken: 1,
                    zoomLevel: 15),
                apiKey: self.key)
        })
    }
}

// MARK: - 门控容器（「已放行 且 AMapPrivacy.configured」不满足时画占位、不创建任何
// MAMapView；放行通知到达后重估自愈换真图——R-iOS-42）

private struct GatedMapView<Content: View>: View {
    let placeholderText: String
    @ViewBuilder let content: () -> Content
    /// 门控快照（两条件均单调置位：queueReleased 唯一写点 releaseForFirstLaunchQueue、
    /// configured 唯一写点 AMapPrivacy.configureIfNeeded，true 后不回退）
    @State private var released = AMapViews.queueReleasedSnapshot && AMapPrivacy.configured

    var body: some View {
        Group {
            if released {
                content()
            } else {
                MapPlaceholderView(text: placeholderText)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: AMapViews.privacyReleaseNotification)) { _ in
            // R-iOS-42：放行通知 ≠ 门必开——key 为空时 releaseForFirstLaunchQueue 不做
            // 隐私同意、configured 恒 false，此时必须停在「地图服务未就绪」占位，
            // 绝不能创建 MAMapView（SDK 未同意时建图会触发其回退自初始化/黑图，
            // 参考 AMapProvider.swift :66 实证注释）。两条件均单调置位，重估即可。
            released = AMapViews.queueReleasedSnapshot && AMapPrivacy.configured
        }
        .onAppear {
            released = AMapViews.queueReleasedSnapshot && AMapPrivacy.configured
        }
    }
}

// MARK: - 轨迹地图（分段折线 + 起点/最新点标注。Task 48 收尾修复 C-1 起**不带**内建
// 「回到最新位置」钮——回中语义由页面准星（track.recenter）经 camera 指令接管，
// 内建钮曾与页面控件在同一右下角几何重叠、且点不到）

private struct TrackMapView: View {
    let segments: [MapTrackSegment]
    let latest: MapCoordinate?
    /// 页面侧相机指令（放大 / 缩小 / 回中 / 聚焦 / 包络；协调器按 id 变化应用）
    let camera: MapCameraRequest
    /// V4.12.5 T17：选中移动段 → 该段下标集合，其余折线淡化
    let highlightedSegmentIndexes: Set<Int>?
    let apiKey: String
    /// 首帧无轨迹时的初始居中计数（I1：token 必须进 config 的 centerToken，
    /// 协调器按 token 变化居中——旧实现只写本地 @State，config 不变导致居中无效）
    @State private var initialCenterToken = 0

    private var hasTrackPoints: Bool { !segments.flatMap(\.points).isEmpty }

    var body: some View {
        AMapMapView(
            config: AMapMapConfig(
                annotations: startAndLatestAnnotations,
                polylines: segments.map(\.points),
                // V4.12.3 TR05：按重复级别着色（浅 → 深），3 pt 不透明实线
                polylineColors: segments.map(\.colorHex),
                polylineWidth: 3,
                highlightedPolylineIndexes: highlightedSegmentIndexes,
                // I1 居中语义（centerToken=0 表示无指令，协调器初值同为 0）：
                // ① 首帧有轨迹 → fitOverlays 包络全线，首帧不发单点居中指令；
                // ② 首帧无轨迹 → onAppear 置 token=1，居中最新点。
                // 用户回中/缩放走 config.camera（页面准星与 ＋/－ 钮），不经本 token。
                centerOn: latest,
                centerToken: initialCenterToken,
                camera: camera,
                fitOverlays: hasTrackPoints),
            apiKey: apiKey)
        .onAppear {
            // ② 只在无轨迹段时置初始居中；有轨迹的首帧保持包络全线，不改写为单点居中
            if !hasTrackPoints {
                initialCenterToken = 1
            }
        }
    }

    private var startAndLatestAnnotations: [MapAnnotationSpec] {
        var specs: [MapAnnotationSpec] = []
        if let first = segments.first?.points.first {
            // M5：原型轨迹页起点钉不带文字（「出发」为旧计划自拟）→ title 空串、无气泡
            specs.append(MapAnnotationSpec(id: "start",
                                           coordinate: first,
                                           title: "",
                                           pinStyle: .start))
        }
        if let latest {
            specs.append(MapAnnotationSpec(id: "latest",
                                           coordinate: latest,
                                           title: "最新位置",
                                           pinStyle: .latest))
        }
        return specs
    }
}

// MARK: - 围栏地图（圆形范围 + 中心图钉；编辑态点按或拖动改中心并回调；半径变化联动重画）

private struct FenceMapView: View {
    let initialCenter: MapCoordinate
    let radiusMeters: Double
    let editable: Bool
    let apiKey: String
    let onCenterChanged: (MapCoordinate) -> Void
    @State private var pin: MapCoordinate

    init(initialCenter: MapCoordinate, radiusMeters: Double, editable: Bool,
         apiKey: String, onCenterChanged: @escaping (MapCoordinate) -> Void) {
        self.initialCenter = initialCenter
        self.radiusMeters = radiusMeters
        self.editable = editable
        self.apiKey = apiKey
        self.onCenterChanged = onCenterChanged
        _pin = State(initialValue: initialCenter)
    }

    var body: some View {
        AMapMapView(
            config: AMapMapConfig(
                annotations: [MapAnnotationSpec(id: "fence-center",
                                                coordinate: pin,
                                                title: "",
                                                pinStyle: .fence,
                                                draggable: editable)],
                // 半径变化联动：radiusMeters 变 → circle 数据变 → updateUIView 重画（Step 5 的 diff）
                circle: AMapCircleSpec(center: pin, radiusMeters: radiusMeters),
                centerOn: initialCenter,
                centerToken: 1,
                zoomLevel: 15,
                onTapCoordinate: { tapped in
                    guard editable else { return }
                    pin = tapped
                    onCenterChanged(tapped)
                },
                onCenterDragged: { dragged in
                    guard editable else { return }
                    pin = dragged
                    onCenterChanged(dragged)
                }),
            apiKey: apiKey)
        // 外部改中心（搜索/逆地理填入）→ 图钉与圆跟随
        .onChange(of: initialCenter) { newCenter in
            pin = newCenter
        }
    }
}

// MARK: - 围栏总览地图（R-fam-22：全部地点的图钉 + 围栏圆、所选高亮、点图钉回调）
// 有意不复用 AMapMapView：其 config 只支持单个圆（circle: AMapCircleSpec?），而总览需要
// 每地点一个圆；专用协调器做增量 diff，不动既有五类视图与 AMapMapView.swift 的任何行为。
// 蓝点：本页是所选地点的总览，不显示本机定位（config.showsUserLocation 概念不存在于此，
// 创建 MAMapView 时不置 showsUserLocation，绝不拉授权框——与 Task 30 蓝点口径一致）。

private struct FenceOverviewMapView: UIViewRepresentable {
    let pins: [MapFencePin]
    let selectedId: Int?
    let apiKey: String
    let onTap: (Int) -> Void

    func makeUIView(context: Context) -> MAMapView {
        AMapPrivacy.configureIfNeeded(key: apiKey)
        let view = MAMapView(frame: .zero)
        // 个性化样式优先级高于 mapType，必须显式关掉（AMapMapView.makeUIView 同款）
        view.customMapStyleEnabled = false
        view.overrideUserInterfaceStyle = .light
        view.isRotateEnabled = false
        view.delegate = context.coordinator
        view.zoomLevel = 14
        return view
    }

    func updateUIView(_ view: MAMapView, context: Context) {
        context.coordinator.apply(pins: pins, selectedId: selectedId, to: view)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onTap: onTap)
    }

    final class Coordinator: NSObject, MAMapViewDelegate {
        private var onTap: (Int) -> Void
        private var lastPins: [MapFencePin] = []
        private var lastSelectedId: Int?
        /// 添加时持有的圆实例（placeId → overlay）。删除必须按添加时的实例摘除——
        /// 参照 AMapMapView.swift 的 R-iOS-41 注释：新建 MACircle(center:radius:) 去删
        /// 永远删不掉（removeOverlay 按对象身份匹配）；也不能按类型取 view.overlays，
        /// 会误删 SDK 的 userLocationAccuracyCircle（同为 MACircle）。
        private var addedCircles: [Int: MACircle] = [:]
        /// 圆实例 → placeId（rendererFor 侧按它查选中态定样式）
        private var circlePlaceIds: [ObjectIdentifier: Int] = [:]
        /// 本次 apply 里因选中态切换重加的图钉（viewFor 对重加关掉落下动画；AMapMapView
        /// 的 pendingNoDropIDs 同口径——若 SDK 延迟回调 viewFor 则该次抑制失效，仅表现
        /// 为多一次落下动画，无功能影响）
        private var pendingQuietIDs: Set<String> = []

        init(onTap: @escaping (Int) -> Void) {
            self.onTap = onTap
            super.init()
        }

        func apply(pins: [MapFencePin], selectedId: Int?, to view: MAMapView) {
            let pinsChanged = pins != lastPins
            let selectionChanged = selectedId != lastSelectedId
            guard pinsChanged || selectionChanged else { return }
            let previousSelectedId = lastSelectedId
            lastPins = pins
            lastSelectedId = selectedId

            if pinsChanged {
                applyPins(pins, to: view)
                applyCircles(pins, to: view)
                fitCamera(pins: pins, to: view)
            } else if selectionChanged {
                // 仅选中态变化：受影响图钉重加（标题随选中切换 → 名称气泡只挂所选）、
                // 两个圆摘旧例重加让 rendererFor 重上样式
                restyleSelection(previousSelectedId: previousSelectedId, selectedId: selectedId, in: view)
            }
        }

        // MARK: 图钉（按 id 增量：只删消失的、只加新增的、坐标/名称变化的单钉移除重加）

        private func applyPins(_ pins: [MapFencePin], to view: MAMapView) {
            let specs = pins.map { pin in
                MapAnnotationSpec(id: "place-\(pin.id)",
                                  coordinate: pin.coordinate,
                                  // 名称气泡只挂所选图钉（SDK pinColor 只有紫/红/绿三枚举，
                                  // 原型的浅紫未选中钉色不可达——高亮走气泡 + 更醒目的围栏圆）
                                  title: pin.id == lastSelectedId ? pin.name : "",
                                  pinStyle: .home,
                                  memberUserId: pin.id)
            }
            var existingByID: [String: MapAnnotation] = [:]
            for case let annotation as MapAnnotation in view.annotations ?? [] {
                existingByID[annotation.specID] = annotation
            }
            let newIDs = Set(specs.map(\.id))
            var removedAnnotations: [MapAnnotation] = []
            var addedAnnotations: [MapAnnotation] = []
            for spec in specs {
                guard let existing = existingByID[spec.id] else {
                    addedAnnotations.append(MapAnnotation(spec: spec))
                    continue
                }
                let coordinateChanged = existing.coordinate.latitude != spec.coordinate.latitude
                    || existing.coordinate.longitude != spec.coordinate.longitude
                let identityChanged = existing.specMemberUserId != spec.memberUserId
                let titleChanged = existing.title != spec.title
                if coordinateChanged || identityChanged || titleChanged {
                    // 单钉移除 + 重新加入（MAMapKit 无外部更新坐标/标题的通道，AMapMapView N1 同口径）
                    removedAnnotations.append(existing)
                    addedAnnotations.append(MapAnnotation(spec: spec))
                }
            }
            for (specID, existing) in existingByID where !newIDs.contains(specID) {
                removedAnnotations.append(existing)
            }
            if !removedAnnotations.isEmpty {
                view.removeAnnotations(removedAnnotations)
            }
            if !addedAnnotations.isEmpty {
                view.addAnnotations(addedAnnotations)
            }
        }

        // MARK: 围栏圆（按 placeId 增量：参数变化或消失才摘例重加）

        private func applyCircles(_ pins: [MapFencePin], to view: MAMapView) {
            var wanted: [Int: MapFencePin] = [:]
            for pin in pins { wanted[pin.id] = pin }
            for (placeId, circle) in addedCircles where wanted[placeId] == nil {
                view.removeOverlays([circle])
                circlePlaceIds[ObjectIdentifier(circle)] = nil
                addedCircles[placeId] = nil
            }
            for pin in pins {
                if let existing = addedCircles[pin.id] {
                    // 半径或中心没变就不动；变了摘旧例重加（R-iOS-41 身份口径）
                    let centerChanged = existing.coordinate.latitude != pin.coordinate.latitude
                        || existing.coordinate.longitude != pin.coordinate.longitude
                    let radiusChanged = abs(existing.radius - pin.radiusMeters) > 0.5
                    if centerChanged || radiusChanged {
                        view.removeOverlays([existing])
                        circlePlaceIds[ObjectIdentifier(existing)] = nil
                        addCircle(for: pin, to: view)
                    }
                } else {
                    addCircle(for: pin, to: view)
                }
            }
        }

        private func addCircle(for pin: MapFencePin, to view: MAMapView) {
            // MACircle(center:radius:) 是可失败初始化器（SDK 导入口径），解包后再加
            guard let overlay = MACircle(
                center: CLLocationCoordinate2D(latitude: pin.coordinate.latitude,
                                               longitude: pin.coordinate.longitude),
                radius: pin.radiusMeters) else { return }
            view.add(overlay)
            addedCircles[pin.id] = overlay
            circlePlaceIds[ObjectIdentifier(overlay)] = pin.id
        }

        /// 选中态变化：旧/新选中的图钉重加（标题切换 → 名称气泡只挂所选，pendingQuietIDs
        /// 抑制落下动画），两个圆摘旧例重加让 rendererFor 重上样式
        private func restyleSelection(previousSelectedId: Int?, selectedId: Int?, in view: MAMapView) {
            let affected = Set([previousSelectedId, selectedId].compactMap { $0 })
            var removedAnnotations: [MapAnnotation] = []
            var addedAnnotations: [MapAnnotation] = []
            for case let annotation as MapAnnotation in view.annotations ?? [] {
                guard let placeId = annotation.specMemberUserId, affected.contains(placeId),
                      let pin = lastPins.first(where: { $0.id == placeId }) else { continue }
                pendingQuietIDs.insert("place-\(placeId)")
                removedAnnotations.append(annotation)
                addedAnnotations.append(MapAnnotation(spec: MapAnnotationSpec(
                    id: "place-\(pin.id)",
                    coordinate: pin.coordinate,
                    title: pin.id == selectedId ? pin.name : "",
                    pinStyle: .home,
                    memberUserId: pin.id)))
            }
            if !removedAnnotations.isEmpty {
                view.removeAnnotations(removedAnnotations)
            }
            if !addedAnnotations.isEmpty {
                view.addAnnotations(addedAnnotations)
            }
            pendingQuietIDs.removeAll()
            for placeId in affected {
                guard let pin = lastPins.first(where: { $0.id == placeId }),
                      let existing = addedCircles[placeId] else { continue }
                view.removeOverlays([existing])
                circlePlaceIds[ObjectIdentifier(existing)] = nil
                addCircle(for: pin, to: view)
            }
        }

        /// 相机取景：1 个地点以其为中心、按既有 placeCard 口径取景；多个地点包络全部圆
        ///（AMapMapView.fitOverlays 的 boundingMapRect + edge padding 口径）
        private func fitCamera(pins: [MapFencePin], to view: MAMapView) {
            guard !pins.isEmpty else { return }
            if pins.count == 1 {
                view.setZoomLevel(15, animated: false)
                view.setCenter(CLLocationCoordinate2D(latitude: pins[0].coordinate.latitude,
                                                      longitude: pins[0].coordinate.longitude),
                               animated: false)
                return
            }
            let rects = addedCircles.values.map { $0.boundingMapRect }
            guard let first = rects.first else { return }
            var minX = first.origin.x, minY = first.origin.y
            var maxX = first.origin.x + first.size.width
            var maxY = first.origin.y + first.size.height
            for rect in rects.dropFirst() {
                minX = min(minX, rect.origin.x)
                minY = min(minY, rect.origin.y)
                maxX = max(maxX, rect.origin.x + rect.size.width)
                maxY = max(maxY, rect.origin.y + rect.size.height)
            }
            view.setVisibleMapRect(MAMapRectMake(minX, minY, maxX - minX, maxY - minY),
                                   edgePadding: UIEdgeInsets(top: 40, left: 40, bottom: 40, right: 40),
                                   animated: false)
        }

        // MARK: MAMapViewDelegate

        public func mapView(_ mapView: MAMapView, viewFor annotation: any MAAnnotation)
            -> MAAnnotationView? {
            if annotation is MAUserLocation {
                return nil   // 蓝点交给 SDK（本图不开启蓝点，防御同款）
            }
            let identifier = "zaizhe.fenceOverview.pin"
            var annotationView = mapView.dequeueReusableAnnotationView(withIdentifier: identifier)
                as? MAPinAnnotationView
            if annotationView == nil {
                annotationView = MAPinAnnotationView(annotation: annotation, reuseIdentifier: identifier)
                annotationView?.animatesDrop = true
            } else {
                annotationView?.annotation = annotation
            }
            if let mapAnnotation = annotation as? MapAnnotation {
                // 名称气泡只挂所选图钉（高亮手段之一）；选中切换的重加不重放落下动画
                if pendingQuietIDs.contains(mapAnnotation.specID) {
                    annotationView?.animatesDrop = false
                }
                annotationView?.canShowCallout = !(mapAnnotation.title ?? "").isEmpty
                annotationView?.pinColor = .purple   // SDK 三色枚举，原型 #765CC4 同族
            }
            return annotationView
        }

        /// 点图钉 → 回调地点 id（参照 AMapMapView 的 didSelect → onTapMember 通道，
        /// 复用 specMemberUserId 承载 placeId）
        public func mapView(_ mapView: MAMapView, didSelect annotationView: MAAnnotationView) {
            guard let mapAnnotation = annotationView.annotation as? MapAnnotation,
                  let placeId = mapAnnotation.specMemberUserId else { return }
            onTap(placeId)
        }

        public func mapView(_ mapView: MAMapView, rendererFor overlay: any MAOverlay)
            -> MAOverlayRenderer? {
            if let circle = overlay as? MACircle {
                guard let renderer = MACircleRenderer(circle: circle) else { return nil }
                let selected = circlePlaceIds[ObjectIdentifier(circle)] == lastSelectedId
                // 所选地点的围栏更醒目（原型 active 描边 1.8/填充 .20 vs 未选中 1.1/.10）
                renderer.fillColor = UIColor(red: 0x76 / 255.0, green: 0x5C / 255.0, blue: 0xC4 / 255.0,
                                             alpha: selected ? 0.20 : 0.12)
                renderer.strokeColor = UIColor(red: 0x76 / 255.0, green: 0x5C / 255.0, blue: 0xC4 / 255.0,
                                               alpha: selected ? 0.85 : 0.66)
                renderer.lineWidth = selected ? 2.4 : 1.5
                return renderer
            }
            return nil
        }
    }
}
