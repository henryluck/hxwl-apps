import Foundation
// 模块经包内 ObjC 桥 target（BaiduSDKsBridge，伞头引包内 Headers/）——library 型
// binaryTarget 免 modulemap 与 AMapSDKs 共享 include/ 冲突的解法（2026-11-25 定案）。
// 业务侧经 BaiduMapKit 即见全部 BMK 符号（AMapKit 同款 @_exported 转发）。
@_exported import BaiduSDKsBridge

/// 百度地图 SDK 生命周期门面（1118 AR 步行导航）。
///
/// 两个硬约束（设计文档 §5.1/红线）：
/// 1. **隐私门控**：`start` 只允许在 FactoryApp 隐私同意段之后调用（`field.privacyAgreed`
///    置位后的 GDT/BDASignal 同段）——百度 `setAgreePrivacy(true)` 必须先于任何引擎动作，
///    「同意时机=SDK 动作时机」的高德教训同款。门控判定纯函数见 `BaiduGate`（Capabilities，
///    可单测）。
/// 2. **坐标口径**：启动即全局设 `BMK_COORDTYPE_COMMON`（GCJ02）——SDK 输入输出坐标
///    均按该类型解释（BMKMapManager.h:31-39 全局约定），与高德坐标系一致，
///    **无需逐点转换**（1118 Ruling：逐点转换层冗余）。
@MainActor
public enum BaiduMapSDK {
    private static var manager: BMKMapManager?

    /// SDK 是否已初始化完成——**创建 `BMKMapView` 前必须为 true**。
    ///
    /// 【崩溃根因 2026-12-04】`BMKMapManager` 未 init 时建 `BMKMapView`（含子类），视图是
    /// 半初始化状态，SwiftUI 把它当 platform view 挂进宿主时，`PlatformViewHost
    /// .updateNestedHosts(_:colorSchemeChanged:)` 内部 dynamicCast 失败 →
    /// `swift_dynamicCast` 崩溃（线上：首次启动点 AR 导航必崩、二次启动正常）。
    /// 触发条件是**首次启动走完引导后立刻进 AR**：冷启时隐私尚未同意 → SDK 没启动。
    /// 任何 UI 侧建图前都先判这个标志，未就绪只渲染占位、绝不建视图。
    public private(set) static var isStarted = false

    /// 启动引擎（幂等）。AK 鉴权结果经 `BMKGeneralDelegate` 回调——本门面不消费
    /// （AK 绑定 com.jlsk.qnzndh，错误码留控制台日志排查）。
    /// **sim 上 no-op**（1118 定案）：sim 借片无 DUI/bx 实现且引擎链依赖分类，
    /// 惰性/强制加载两难——设备专属启动；sim 的 AR 能力走降级路径（设计文档 §5.2）。
    ///
    /// 返回是否「本次调用后 SDK 已就绪」。已启动过直接返回 true（幂等，可被
    /// 引导完成 / AR 页兜底等多处重复调用）。
    @discardableResult
    public static func start(ak: String) -> Bool {
        #if !targetEnvironment(simulator)
        if isStarted { return true }
        BMKMapManager.setAgreePrivacy(true)
        // GCJ02 = 枚举第二项（导入器对该成员的裁名不稳定，rawValue 直造最稳）
        _ = BMKMapManager.setCoordinateTypeUsedInBaiduMapSDK(BMK_COORD_TYPE(rawValue: 1)!)
        guard let m = BMKMapManager.sharedInstance() else { return false }
        _ = m.start(ak, generalDelegate: nil)
        manager = m
        // 拿到 manager 且 start 已调用 = 引擎已初始化，视图可安全创建。
        // （AK 鉴权是异步回调，失败只影响底图能否出图，不影响 BMKMapView 能否创建。）
        isStarted = true
        return true
        #else
        return false
        #endif
    }
}
