import Foundation
import CoreLocation
import SwiftUI
import Capabilities

#if canImport(BaiduMapKit)
import BaiduMapKit
#endif

// MARK: - 步行导航引擎门面（设备）
//
// 严格按官方《步行导航》开发指南的顺序：
//   注册代理 → initNaviEngine(导航页控制器)（须成功）→ routePlanWithParams:
//   → 算路结果 → startWalkNaviWithParentController:isPush:
// 导航页由 SDK 从「呈现父控制器」弹出；退出走 exitWalkCycleNaviView: 回调。
//
// 下面每条都是真机取证得来的（模拟器没有引擎，测不出来）：
//   A. 必须先 initNaviEngine 成功再算路（官方文档明示）。
//   B. walkNaviMode 默认是 NORMAL（普通步行导航），要 AR 得显式设。
//   C. initNaviEngine 的参数是「导航页」本身：SDK 当场建一张屏幕大小的 BMKWalkNaviView
//      加到它的 view 上。所以它必须是**离屏**控制器——放进屏幕层级会把导航视图叠到
//      当前页面上（1128 实测：右半屏出现一张北京的导航地图，盖住了自己的地图）。
//   D. 算路结果走 calcRouteDelegate 的 onNaviCalcRouteResult，只接 routePlanDelegate
//      的话回调永远不来（1128 实测：一直「正在规划步行路线」）。两条通道都接，先到者生效。
//   E. 诱导引擎在一条路线算完后保持「导航中」：这时再发算路会被当成偏航重算
//      （SDK 日志 bReRoute=1），结果只走偏航回调、不回算路代理。所以每次算路都用
//      全新引擎（1128 实测：退出导航后换目的地必卡到超时）。
//   F. 节点 type 缺省是 POIID：只赋坐标不设 type，SDK 按「poiid 为空」算路，回调不来。
//   G. SDK 弹导航页时不设呈现样式，导航页控制器要自己设成全屏，否则按卡片弹出、底部被裁。
//   H. 退出回调 exitWalkCycleNaviView 到的时候导航页还在屏上：SDK 是先回调、后拆 AR 引擎、
//      再撤页（1129 真机日志实证）。所以退出只销毁引擎、**不重算**——此刻重算会被 plan 的
//      窗口守卫拒掉，概览卡直接翻成「算路失败」。重算放到用户再点「开始」时
//      （ARWalkScreen.startGuidance）。
//   I. 多路线是**两段式**（BMKWalkNavigationManager.h:60-155）：enableMultiRoute → routePlan 出
//      路线列表（routePlanDelegate.onRoutePlanResult）→ getWalkNaviMulRouteInfos 拿全部路线 →
//      naviCalcRoute(i) 把第 i 条算成「当前路线」（calcRouteDelegate.onNaviCalcRouteResult）→
//      这时才能 startWalkNavi。1130 路线选择照此实现。
//   J. 两段式**运行行为 1130 真机已验**（用户操作、控制台全程录制）：同一 OD 可能只给 1 条
//      （1.6 公里那次），另一 OD 给 2 条（2.8 公里那次）；routePlanDelegate 先回列表、随后
//      calcRouteDelegate 回引擎算路；引擎当前路线交叉核对（finishPlan）没有触发不符。
//   K. **路线选定只在算路阶段有效**：引擎算完一条路线后原地再调 naviCalcRoute **10 秒无回调**
//      （1130 真机实证，三次复现）——my-rules 三.4⑤ 的推广。所以点胶囊 = 带下标重算
//      （真机约 0.35 秒），引擎不提供「已算过后换路线」的能力。

#if !targetEnvironment(simulator) && canImport(BaiduMapKit)

final class WalkNaviEngine: NSObject {
    static let shared = WalkNaviEngine()

    /// 导航页控制器——**离屏**、全屏呈现。SDK 在 initNaviEngine 时把整张导航视图加到它的
    /// view 上（见头注 C、G）。
    private var naviPage: UIViewController?
    /// 呈现父控制器：开始导航时由 SDK 从它 present 导航页——必须在窗口层级里。
    private weak var presentingParent: UIViewController?
    private(set) var isEngineReady = false
    /// 算路（plan）的收口：成功时带回全部路线 + 形状 + 引擎实际算好的那一条
    private var planCompletion: ((Result<WalkRoutePlan, Error>) -> Void)?
    /// 多路线两段式进行到哪一步（见头注 I）
    private var stage: Stage = .idle
    /// 路线列表（.listing 成功后记录）
    private var routeResults: [BMKWalkCycleRouteResult] = []
    /// 退出语音提示（系统语音，见 ARWalkExitVoice 头注）
    private let exitVoice = VoicePrompt()

    /// 多路线两段式的阶段（选定只在算路阶段有效，见头注 K——没有「算完再切」这个阶段）
    private enum Stage {
        case idle
        /// 路线列表已请求；selecting = 用户要的那条
        case listing(selecting: Int)
        /// 引擎正在把第 index 条算成「当前路线」（naviCalcRoute）
        case calc(index: Int)
    }

    private override init() { super.init() }

    /// `controller` 须已在窗口层级里：它只是「从哪里弹出导航页」，不承载任何界面
    func attach(host controller: UIViewController) { presentingParent = controller }

    func detach(host controller: UIViewController) {
        if presentingParent === controller { presentingParent = nil }
    }

    /// 发起算路（入参一律 GCJ-02，调用方负责转换）。见头注 A、E、F、I。
    /// 成功回调时引擎**已经算好** `selecting` 那条，可直接 startNavigation。
    func plan(from: CLLocationCoordinate2D, to: CLLocationCoordinate2D, selecting: Int,
              completion: @escaping (Result<WalkRoutePlan, Error>) -> Void) {
        destroyEngine()
        guard let parent = presentingParent, parent.viewIfLoaded?.window != nil else {
            NSLog("[WalkNavi] 算路失败：呈现父控制器不在窗口层级")
            completion(.failure(ARWalkRoutingError.unavailable))
            return
        }
        let page = UIViewController()
        // 全屏呈现（1129 真机实测：SDK 弹导航页时不设呈现样式，iOS 默认按卡片弹出——顶部留缝、
        // 比屏幕矮一截，而 SDK 内容按整屏画，底部的「退出」行被顶出屏幕外）。
        page.modalPresentationStyle = .fullScreen
        naviPage = page
        let manager = BMKWalkNavigationManager.shared()
        // 默认 NORMAL（普通步行导航，BMKWalkNavigationManager.h:33）——必须显式设 AR。
        // 枚举常量是全大写蛇形式，Swift 只去 BMK_ 前缀不做驼峰转换（编译器穷举提示实证）。
        manager.walkNaviMode = .WALK_NAVIGATION_MODE_WALK_AR
        manager.routePlanDelegate = self
        manager.calcRouteDelegate = self
        manager.managerDelegate = self
        // 多路线模式（1130 路线选择）：routePlan 先出路线列表，naviCalcRoute 选定后才能开始导航
        manager.enableMultiRoute = true
        isEngineReady = manager.initNaviEngine(page)
        guard isEngineReady else {
            NSLog("[WalkNavi] 算路失败：initNaviEngine 返回 NO")
            completion(.failure(ARWalkRoutingError.unavailable))
            return
        }
        planCompletion = completion
        stage = .listing(selecting: selecting)
        let param = BMKWalkNaviLaunchParam()
        let start = BMKWalkNaviRouteNodeInfo()
        start.location = from
        let end = BMKWalkNaviRouteNodeInfo()
        end.location = to
        start.type = .location
        end.type = .location
        param.startNode = start
        param.endNode = end
        NSLog("[WalkNavi] 发起算路(多路线, 要第%d条) from=(%.6f, %.6f) to=(%.6f, %.6f)",
              selecting, from.latitude, from.longitude, to.latitude, to.longitude)
        manager.routePlan(withParams: param)
    }

    /// 开始导航：SDK 从呈现父控制器 present 导航页。用 isPush NO——父控制器不在 UIKit 导航栈里，
    /// push 要求它有 UINavigationController。
    func startNavigation() -> Bool {
        guard isEngineReady, let parent = presentingParent, parent.viewIfLoaded?.window != nil else {
            NSLog("[WalkNavi] 无法开始导航：引擎未就绪或呈现父控制器不在窗口")
            return false
        }
        // 退出提示可能还在播：先收掉（同步收尾），免得和 SDK 的「步行导航开始」叠音
        exitVoice.stop()
        // 算路 / 切换还在途时不可开始（评审 M-2）：引擎可能正忙，先到的那次回调会把路线换掉
        guard case .idle = stage else {
            NSLog("[WalkNavi] 无法开始导航：算路/切换还在途（阶段=%@）", stageText)
            return false
        }
        let started = BMKWalkNavigationManager.shared().startWalkNavi(withParentController: parent, isPush: false)
        NSLog("[WalkNavi] startWalkNavi → %d", started)
        if started { hideLogos() }
        return started
    }

    /// 压掉导航页上的百度 logo（1128 需求：进了 AR 导航，左下角也不露「百度地图」）。
    ///
    /// 导航页有**两张**地图、各带一个 logo，且 AR 半屏态下不在同一棵子树里（1129 真机 dump 实证）：
    ///   - 小地图 `BWSmallMapView`（`BMKMapView` 子类）：AR 半屏态在屏的那张，在页面子树里。
    ///     SDK 进 AR 模式时才惰性创建，startWalkNavi 返回前已同步建好。
    ///   - 主地图 `getNaviMap()`：包在 `BMKMultiNaviView` 里，AR 半屏态被 SDK 摘离视图树，
    ///     点右下角「地图」展开成全屏平面导航时才挂回来。只扫页面子树会漏它（实测：展开后
    ///     logo 复现），所以单独扫一遍。
    ///
    /// 导航页只在 startWalkNavi 之后才上屏，此时两张地图都已建好，所以整个导航生命周期只在这里
    /// 压一次（一张地图实例压一次就够，见 `BaiduMapLogo.hide(in:)`）。日志无条件打：正常是 2，
    /// 少了就说明有 logo 没压到（比如 SDK 升级后 ivar 改名）。
    private func hideLogos() {
        var hidden = naviPage?.viewIfLoaded.map { BaiduMapLogo.hide(in: $0) } ?? 0
        if let naviMap = BMKWalkNavigationManager.shared().getNaviMap() {
            hidden += BaiduMapLogo.hide(in: naviMap)
        }
        NSLog("[WalkNavi] startWalkNavi 后压掉 %d 个百度 logo", hidden)
    }

    /// 销毁引擎。导航页控制器随之作废——下次算路换新的。在途的算路一并作废。
    private func destroyEngine() {
        stage = .idle
        planCompletion = nil
        routeResults = []
        guard isEngineReady || naviPage != nil else { return }   // 从没初始化过：不必销毁
        BMKWalkNavigationManager.destroy()
        isEngineReady = false
        naviPage = nil
    }

    // MARK: 两段式算路的收口（见头注 I、J）。两条代理通道都汇到 handleRouteResult，按 stage 分情况

    /// 阶段名（日志用）
    private var stageText: String {
        switch stage {
        case .idle: return "idle"
        case .listing: return "listing"
        case .calc(let index): return "calc(\(index))"
        }
    }

    /// 算路结果统一入口（主线程）。`.idle` 到货的一律丢弃（已被结算过 / 晚到的另一通道）。
    private func handleRouteResult(code: BMKWalkCycleRoutePlanErrorCode, channel: String) {
        NSLog("[WalkNavi] 算路回调 阶段=%@ code=%ld 通道=%@", stageText, code.rawValue, channel)
        let ok = code == BMKWalkCycleRoutePlanErrorCode(rawValue: 0)
        switch stage {
        case .idle:
            return   // 已被结算过（晚到的另一通道）
        case .listing(let selecting):
            guard ok else { failPlan(); return }
            // 列表拿到：非 nil 空数组同样落单路线兜底（评审 M-3）
            let manager = BMKWalkNavigationManager.shared()
            let multi = manager.getWalkNaviMulRouteInfos()
            let infos = (multi?.isEmpty == false) ? multi!
                : (manager.getWalkNaviRouteInfo().map { [$0] } ?? [])
            guard !infos.isEmpty else {
                NSLog("[WalkNavi] 路线列表为空")
                failPlan()
                return
            }
            routeResults = infos
            let wanted = min(max(selecting, 0), infos.count - 1)
            let list = infos.enumerated().map { "第\($0.offset)条:\($0.element.distance)米/\($0.element.duration)秒" }
                .joined(separator: " ")
            NSLog("[WalkNavi] 路线列表 %d 条 %@ 要第%d条", infos.count, list, wanted)
            // SDK 在 routePlan 后可能已自己算好第 0 条（引擎通道回的成功）——要的就是第 0 条时直接完成
            if channel == "calcRouteDelegate", wanted == 0 {
                finishPlan(selecting: 0)
            } else {
                stage = .calc(index: wanted)
                manager.naviCalcRoute(Int(wanted))
            }
        case .calc(let index):
            guard ok else { failPlan(); return }
            finishPlan(selecting: index)
        }
    }

    /// 算路流程收口：全部路线 + 形状 + 引擎实际算好的那一条。成功后引擎保持就绪，
    /// startNavigation 走的就是选中的这条。
    private func finishPlan(selecting requested: Int) {
        // 交叉核对（评审 I-2 防线）：SDK 回调顺序若有出入（U2），引擎「当前路线」可能不是我们要的
        // 那条。getWalkNaviRouteInfo 按头文件在引擎算路成功后有效——拿它对认引擎实际停在谁身上，
        // 界面与引擎保持一致（对不上时打警告，真机 U2/U5 核对这条日志）。
        let manager = BMKWalkNavigationManager.shared()
        var wanted = Self.clampIndex(count: routeResults.count, requested: requested)
        if let current = manager.getWalkNaviRouteInfo(),
           let match = routeResults.firstIndex(where: {
               $0.distance == current.distance && $0.duration == current.duration
           }) {
            if match != wanted {
                NSLog("[WalkNavi] ⚠️ 引擎当前在第%d条，与请求的第%d条不符——以引擎为准（回调顺序与预期不一致，见验收 U2）", match, wanted)
            }
            wanted = match
        }
        let routes = routeResults.map(Self.route(from:))
        let shapes = routeResults.enumerated().map { index, result in
            WalkRouteShape(index: index, coordinates: Self.coordinates(of: result))
        }
        NSLog("[WalkNavi] 算路完成 %d 条，引擎当前第%d条", routes.count, wanted)
        stage = .idle
        let completion = planCompletion
        planCompletion = nil
        completion?(.success(WalkRoutePlan(routes: routes, shapes: shapes, selectedIndex: wanted)))
    }

    /// 把请求的序号收敛到列表范围内
    private static func clampIndex(count: Int, requested: Int) -> Int {
        min(max(requested, 0), max(count - 1, 0))
    }

    private func failPlan() {
        NSLog("[WalkNavi] 算路失败（阶段=%@）", stageText)
        stage = .idle
        let completion = planCompletion
        planCompletion = nil
        completion?(.failure(ARWalkRoutingError.routeFailed))
    }

    // MARK: SDK 结果 → 路线数据

    private static func route(from result: BMKWalkCycleRouteResult) -> WalkRoute {
        WalkRoute(distanceMeters: Int(result.distance), durationSeconds: Int(result.duration),
                  trafficLights: Int(result.lightCount))
    }

    /// 画线坐标（GCJ-02，SDK 全局口径，直传）。NSValue 里是按字节编码的 CLLocationCoordinate2D。
    private static func coordinates(of result: BMKWalkCycleRouteResult) -> [CLLocationCoordinate2D] {
        result.positions.map { value in
            var coordinate = CLLocationCoordinate2D()
            value.getValue(&coordinate)
            return coordinate
        }
    }

    /// SDK 回调可能在它自己的线程；引擎状态与 UIKit 都要在主线程动
    private func onMain(_ body: @escaping () -> Void) {
        if Thread.isMainThread { body() } else { DispatchQueue.main.async(execute: body) }
    }
}

extension WalkNaviEngine: BMKWalkCycleRoutePlanDelegate {
    func onRoutePlanStart(_ naviType: BMKWalkCycleNavigationType) {
        NSLog("[WalkNavi] SDK 开始算路 naviType=%ld", naviType.rawValue)
    }

    func onRoutePlanResult(_ errorCode: BMKWalkCycleRoutePlanErrorCode,
                           naviType: BMKWalkCycleNavigationType) {
        onMain { self.handleRouteResult(code: errorCode, channel: "routePlanDelegate") }
    }
}

extension WalkNaviEngine: BMKWalkNaviCalcRouteDelegate {
    func onNaviCalcRouteResult(_ errorCode: BMKWalkCycleRoutePlanErrorCode,
                              naviType: BMKWalkCycleNavigationType) {
        onMain { self.handleRouteResult(code: errorCode, channel: "calcRouteDelegate") }
    }
}

extension WalkNaviEngine: BMKWalkCycleManagerDelegate {
    func exitWalkCycleNaviView(_ exitType: BMKNaviExitType, naviType: BMKWalkCycleNavigationType) {
        NSLog("[WalkNavi] 退出导航 exitType=%ld", exitType.rawValue)
        // 这里不重算（见头注 H）：只销毁引擎，按退出方式播一句提示。回调可能来自 SDK 线程，
        // 引擎与音频都等主线程下一拍再动。
        let announces = ARWalkExitVoice.announcesExit(type: exitType.rawValue)
        DispatchQueue.main.async {
            self.destroyEngine()
            if announces { self.exitVoice.speak(ARWalkExitVoice.prompt) }
        }
    }
}

/// 呈现父控制器的落点：嵌在 AR 页视图层级里，不画任何东西、不承载导航视图——
/// 只在开始导航时让 SDK 从它 present 导航页。
struct WalkNaviHostView: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> UIViewController { UIViewController() }

    func updateUIViewController(_ controller: UIViewController, context: Context) {
        WalkNaviEngine.shared.attach(host: controller)
    }

    static func dismantleUIViewController(_ controller: UIViewController, coordinator: ()) {
        WalkNaviEngine.shared.detach(host: controller)
    }
}

#endif
