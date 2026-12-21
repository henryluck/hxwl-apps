import Foundation
import GDTAction

/// 广点通转化归因门面：初始化 / CAID 获取 / START_APP 行为上报。
/// 对接文档：docs/tianshu/对接广点通/对接广点通.txt
/// 凭据（actionSetId/secretKey）由 spec.integrations.ads.config 下发，不在包内硬编码。
public enum GDTAttribution {

    /// 初始化 SDK（App 启动同步调用；须在任何中台归因请求之前）
    public static func setup(actionSetId: String, secretKey: String) {
        // ObjC +init:secretKey: 方法名与 Swift 构造器语法冲突（导入后无法直呼），
        // 经选择器调用；与文档 [GDTAction init:secretKey:] 等价
        GDTAction.perform(NSSelectorFromString("init:secretKey:"),
                          with: actionSetId, with: secretKey)
        GDTAction.start()
    }

    /// CAID 信息：挂中台归因请求 adhead.zgxMap（与 phoneId/IDFA 同层级）。
    ///
    /// SDK 2.1.4 返回两种形态（文档 361-815 的接入示例就是**整个返回值原样挂 zgxMap**）：
    /// - 成功：`{code: 0, message: "OK", data: [{value: <hex>, version: "20250325"}, …]}`
    ///   （真机 2026-10-13 实测，data 为 CAID 版本数组）；
    /// - 失败/未就绪：`{code: 51000/51002/30003…, message: "中文描述"}`——中文 message 混进
    ///   adhead 会令 ios-server 转发 Authorization 头时 ascii 编码炸 5000，必须过滤。
    ///
    /// ⚠️ 历史 bug（1013「所有请求 caid 全空」根因）：旧守卫找的是 `map["caid"] as? String`
    /// ——SDK 从没有过这个键，成功形态也被当失败丢弃。现按 `code == 0 且 data 数组含非空
    /// value` 判成功；兼容旧形态的 `"caid"` 字符串键。
    /// 失败留痕去重键（上次打过的错误签名）：caidMap 被**每次中台请求 + 归因前的
    /// 0.2s 就绪探针轮询**高频调用，逐次全打会刷屏——按结果签名去重，只在错误
    /// 状态变化时输出一条（my-rules #55 口径）。调用方全在主线程（makeAdhead/探针）。
    private static var lastLoggedFailure: String?

    public static func caidMap() -> [String: Any]? {
        let raw = GDTAction.getCaid() as? [String: Any]
        guard let map = raw else {
            if Self.lastLoggedFailure != "非字典" {
                Self.lastLoggedFailure = "非字典"
                NSLog("[GDT] getCaid 返回非字典（zgxMap 将缺失）")
            }
            return nil
        }
        // 旧形态兼容：顶层 caid 字符串
        if let caid = map["caid"] as? String, !caid.isEmpty { return map }
        // 2.1.4 形态：code==0 且 data 数组至少含一个非空 value
        let code = (map["code"] as? NSNumber)?.intValue
        let values = map["data"] as? [[String: Any]]
        let hasValue = values?.contains { ($0["value"] as? String)?.isEmpty == false } ?? false
        guard code == 0, hasValue else {
            // 失败留痕（含 code/message），真机 Console.app 可直接看错误码。签名去重：
            // 冷启「30003 请求中」窗口只打一条（登录/数盟上报等早期请求各调一次 caidMap，
            // 归因探针还按 0.2s 轮询——不判变化会连打）。恢复成功后清键，下次失败再打。
            let signature = "\(code ?? -1)"
            if Self.lastLoggedFailure != signature {
                Self.lastLoggedFailure = signature
                NSLog("[GDT] getCaid 未就绪（zgxMap 将缺失，该笔不带；归因上报另有 ≤2s 就绪等待）: %@", map)
            }
            return nil
        }
        Self.lastLoggedFailure = nil
        return map
    }

    /// 融合归因：应用被 URL Scheme / Universal Link 唤起时上报 START_APP
    public static func logStartApp(url: URL) {
        GDTAction.logAction("START_APP", actionParam: ["open_url": url.absoluteString])
    }
}
