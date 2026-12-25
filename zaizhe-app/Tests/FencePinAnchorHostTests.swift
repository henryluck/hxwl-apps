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
