import AMapKit
@testable import AMapUI
import Capabilities
import CoreKit
import UIKit
import XCTest

/// 测试反馈 12.24 表 row=28「手动位置和选中的位置不符合」——验证围栏中心标的**锚点语义**。
///
/// 根因：此前围栏中心用 `MAPinAnnotationView` 默认大头针（锚点=图像底尖）+ `centerOffset(0,-12)`
/// 做视觉补偿。但高德 SDK 的 `centerOffset` 只挪图片、不挪坐标——拖动结束时 SDK 按视图
/// 「底尖」落点算新坐标，钉身却整体浮在坐标上方，于是用户看到的圆心与实际选中的坐标不符。
///
/// 修复：`.fence` 样式改走普通 `MAAnnotationView` + 自绘圆形中心标，`centerOffset = .zero`，
/// 使「视觉中心 == 坐标」。本测试直接驱动真实 `MAMapViewDelegate.viewFor` 拿到 SDK 实际
/// 使用的标注视图，断言锚点与图像几何——这是拖动落点计算的唯一输入。
@MainActor
final class FencePinAnchorHostTests: XCTestCase {

    private var coordinator: AMapMapView.Coordinator!
    private var mapView: MAMapView!

    override func setUp() {
        super.setUp()
        let coord: AMapMapView.Coordinator? = AMapMapView.Coordinator(config: AMapMapConfig())
        let map: MAMapView? = MAMapView(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        // 高德 SDK 在宿主测试进程里不可用时按环境问题跳过（不是锚点逻辑失败）
        guard let coord, let map, AMapMapView.Coordinator.fenceCenterImage.cgImage != nil else {
            coordinator = nil; mapView = nil
            return
        }
        coordinator = coord
        mapView = map
        mapView.delegate = coordinator
    }

    private var sdkAvailable: Bool { coordinator != nil && mapView != nil }

    private func skipIfSDKUnavailable() throws {
        guard sdkAvailable else {
            throw XCTSkip("高德 SDK 在测试宿主不可用（MAMapView/标注图构造失败）")
        }
    }

    private var fenceSpec: MapAnnotationSpec {
        MapAnnotationSpec(id: "fence-center",
                          coordinate: MapCoordinate(latitude: 23.1291, longitude: 113.2644),
                          title: "围栏中心", pinStyle: .fence, draggable: true)
    }

    private var memberSpec: MapAnnotationSpec {
        MapAnnotationSpec(id: "member-7",
                          coordinate: MapCoordinate(latitude: 23.1300, longitude: 113.2650),
                          title: "妈妈", pinStyle: .member, draggable: false, memberUserId: 7)
    }

    /// 直接按 spec 构造 MapAnnotation 交给 viewFor——不依赖 MAMapView 未入窗口时
    /// addAnnotations 是否同步生效（viewFor 的输入只有 annotation，与地图状态无关）。
    private func fenceAnnotation() -> MAAnnotation { MapAnnotation(spec: fenceSpec) }
    private func memberAnnotation() -> MAAnnotation { MapAnnotation(spec: memberSpec) }

    // MARK: 围栏中心标

    func testFencePinUsesPlainAnnotationViewNotBottomAnchoredPin() throws {
        try skipIfSDKUnavailable()
        let view = try XCTUnwrap(coordinator.mapView(mapView, viewFor: fenceAnnotation()))
        // MAPinAnnotationView 的锚点是底尖——正是 row 28 的根因，围栏中心不得使用
        XCTAssertFalse(view is MAPinAnnotationView,
                       "围栏中心标不能是大头针（锚点=底尖），否则拖动落点与圆心不符")
        XCTAssertTrue(view is MAAnnotationView)
        XCTAssertEqual(view.reuseIdentifier, "zaizhe.fenceCenter")
    }

    func testFencePinCenterOffsetIsZeroSoVisualCenterEqualsCoordinate() throws {
        try skipIfSDKUnavailable()
        let view = try XCTUnwrap(coordinator.mapView(mapView, viewFor: fenceAnnotation()))
        XCTAssertEqual(view.centerOffset, .zero,
                       "centerOffset 只挪图片不挪坐标；非零会让视觉中心与 SDK 落点算出的坐标分离")
    }

    func testFencePinImageIsCenteredCircleAnchoredAtMiddle() throws {
        try skipIfSDKUnavailable()
        let view = try XCTUnwrap(coordinator.mapView(mapView, viewFor: fenceAnnotation()))
        let image = try XCTUnwrap(view.image, "围栏中心标应使用自绘圆形图像")
        // 以中心为锚：四条边到中心的距离相等（区别于大头针——底尖在图像底边中点）
        let center = CGPoint(x: image.size.width / 2, y: image.size.height / 2)
        XCTAssertEqual(image.size.width, image.size.height, accuracy: 0.5,
                       "圆形中心标应为正方形画布")
        for corner in [CGPoint(x: 0, y: 0), CGPoint(x: image.size.width, y: 0),
                       CGPoint(x: 0, y: image.size.height),
                       CGPoint(x: image.size.width, y: image.size.height)] {
            let dx = corner.x - center.x, dy = corner.y - center.y
            XCTAssertEqual(sqrt(dx * dx + dy * dy), image.size.width / sqrt(2), accuracy: 0.5)
        }
    }

    func testFencePinHonorsDraggableSpec() throws {
        try skipIfSDKUnavailable()
        let view = try XCTUnwrap(coordinator.mapView(mapView, viewFor: fenceAnnotation()))
        XCTAssertTrue(view.isDraggable, "围栏编辑页需要拖动改中心")
        XCTAssertFalse(view.canShowCallout, "中心标不弹气泡（原型无）")
    }

    func testDragEndReportsAnnotationCoordinateNotImageOffset() throws {
        try skipIfSDKUnavailable()
        // 拖动结束回调必须用 annotation.coordinate（SDK 已按锚点换算）——不再叠加视觉补偿
        var reported: MapCoordinate?
        var config = AMapMapConfig()
        config.onCenterDragged = { reported = $0 }
        let dragCoordinator = AMapMapView.Coordinator(config: config)
        let annotation = fenceAnnotation()
        let view = try XCTUnwrap(dragCoordinator.mapView(mapView, viewFor: annotation))
        view.annotation = annotation
        dragCoordinator.mapView(mapView, annotationView: view,
                                didChange: .ending, fromOldState: .dragging)
        XCTAssertEqual(reported?.latitude ?? 0, annotation.coordinate.latitude, accuracy: 1e-9)
        XCTAssertEqual(reported?.longitude ?? 0, annotation.coordinate.longitude, accuracy: 1e-9)
    }

    /// **二次根因（2026-12-26）**：拖动结束后 SwiftUI 把新坐标回灌进 config 再触发
    /// `apply`，此前会走「单钉 remove + re-add」。高德对同一 runloop 内 remove+add 的标注
    /// 会把它放回**复用视图的旧 frame**——表现为钉子跳回原处 / 与手指落点错开。这与
    /// centerOffset 无关（前几轮只改 centerOffset 故始终修不好）。
    ///
    /// 围栏钉的坐标由 SDK 经 `setCoordinate` 就地维护，`apply` 对 `.fence` 必须跳过重建。
    func testFenceAnnotationIsNotRemovedAndReAddedAfterDrag() throws {
        try skipIfSDKUnavailable()
        let annotation = MapAnnotation(spec: fenceSpec)
        mapView.addAnnotation(annotation)

        // 模拟拖动结束：SDK 已把落点写进 annotation
        let dragged = CLLocationCoordinate2D(latitude: 23.1400, longitude: 113.2700)
        annotation.setCoordinate(dragged)
        // SwiftUI 回灌：config 带新坐标 + 同一 id
        var config = AMapMapConfig()
        config.annotations = [MapAnnotationSpec(id: "fence-center",
                                               coordinate: MapCoordinate(latitude: dragged.latitude,
                                                                         longitude: dragged.longitude),
                                               title: "围栏中心", pinStyle: .fence, draggable: true)]
        coordinator.apply(config, to: mapView)

        let survivors = (mapView.annotations ?? []).compactMap { $0 as? MapAnnotation }
        XCTAssertEqual(survivors.count, 1, "围栏钉不得被 remove+re-add（会被放回旧 frame）")
        XCTAssertTrue(survivors.first === annotation,
                      "必须是同一个 annotation 实例——重建即触发高德旧 frame 回退")
        let survivor: MapAnnotation = try XCTUnwrap(survivors.first)
        XCTAssertEqual(survivor.coordinate.latitude, dragged.latitude, accuracy: 1e-9)
        XCTAssertEqual(survivor.coordinate.longitude, dragged.longitude, accuracy: 1e-9)
    }

    /// **三次根因（2026-12-28 表 row=28）**：上轮对 `.fence` 一律跳过坐标差异，漏掉了
    /// 「点按地图 / 搜索结果选点」这条**外部**改坐标路径——annotation 未经拖拽、坐标仍是旧的，
    /// 跳过后钉子留在原地、只有圆跟着走。现按来源分流：annotation 坐标 ≠ spec 坐标即外部改点，
    /// 必须**就地**改坐标（同一实例、不 remove+re-add）。
    func testFenceAnnotationMovesInPlaceWhenCenterChangedExternally() throws {
        try skipIfSDKUnavailable()
        let annotation = MapAnnotation(spec: fenceSpec)
        mapView.addAnnotation(annotation)

        // 用户点按地图：PlaceEditView 把新中心回灌进 config，annotation 仍是旧坐标
        let tapped = CLLocationCoordinate2D(latitude: 23.1350, longitude: 113.2680)
        var config = AMapMapConfig()
        config.annotations = [MapAnnotationSpec(id: "fence-center",
                                               coordinate: MapCoordinate(latitude: tapped.latitude,
                                                                         longitude: tapped.longitude),
                                               title: "围栏中心", pinStyle: .fence, draggable: true)]
        coordinator.apply(config, to: mapView)

        let survivors = (mapView.annotations ?? []).compactMap { $0 as? MapAnnotation }
        XCTAssertEqual(survivors.count, 1)
        XCTAssertTrue(survivors.first === annotation, "外部改点也不得 remove+re-add（会回到旧 frame）")
        let survivor: MapAnnotation = try XCTUnwrap(survivors.first)
        XCTAssertEqual(survivor.coordinate.latitude, tapped.latitude, accuracy: 1e-9,
                       "点按地图后围栏钉坐标必须就地更新——否则钉子留在原地、只有圆跟着走")
        XCTAssertEqual(survivor.coordinate.longitude, tapped.longitude, accuracy: 1e-9)
    }

    /// 对照组：非围栏钉（成员钉）坐标变化仍走 remove+re-add——外部更新成员位置时
    /// MAMapKit 没有「就地改坐标」通道（MAAnnotation.coordinate 只读、无 KVO）。
    func testMemberAnnotationStillRebuildsOnCoordinateChange() throws {
        try skipIfSDKUnavailable()
        let annotation = MapAnnotation(spec: memberSpec)
        mapView.addAnnotation(annotation)

        var config = AMapMapConfig()
        config.annotations = [MapAnnotationSpec(id: "member-7",
                                               coordinate: MapCoordinate(latitude: 23.1500,
                                                                         longitude: 113.2800),
                                               title: "妈妈", pinStyle: .member, draggable: false,
                                               memberUserId: 7)]
        coordinator.apply(config, to: mapView)

        let survivors = (mapView.annotations ?? []).compactMap { $0 as? MapAnnotation }
        XCTAssertEqual(survivors.count, 1)
        XCTAssertFalse(survivors.first === annotation, "成员钉坐标变化应重建（SDK 无就地更新通道）")
        let rebuilt: MapAnnotation = try XCTUnwrap(survivors.first)
        XCTAssertEqual(rebuilt.coordinate.latitude, 23.1500, accuracy: 1e-9)
    }

    // MARK: 回归保护：到达点语义的钉不受影响

    func testMemberPinStillUsesBottomAnchoredPinView() throws {
        try skipIfSDKUnavailable()
        let view = try XCTUnwrap(coordinator.mapView(mapView, viewFor: memberAnnotation()))
        XCTAssertTrue(view is MAPinAnnotationView,
                      "成员/家/SOS 是「到达点」语义，应保持大头针底尖锚点")
        XCTAssertEqual(view.reuseIdentifier, "zaizhe.pin")
        XCTAssertEqual((view as? MAPinAnnotationView)?.pinColor, .purple)
    }
}
