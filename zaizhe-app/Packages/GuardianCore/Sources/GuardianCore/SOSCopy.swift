import Foundation

// MARK: - SOS 文案（Task 41；原型 child.html showSOS / family.html showSosAlert 逐字）

/// SOS 全屏警示层与求助详情弹层的固定文案与拼接（文案唯一来源：原型）。
public enum SOSCopy {

    // MARK: 全屏警示层（family.html:2135）
    /// 标题
    public static let alertTitle = "收到 SOS 求助"
    /// 副文案
    public static let alertSubtitle = "家庭成员发起了紧急求助"
    /// 主按钮（打开求助详情弹窗）
    public static let alertProcess = "去处理"
    /// 次按钮（直拨发起人电话）
    public static let alertCall = "拨打电话"
    /// 底部文字按钮（关闭警示层，稍后在列表/横幅处理）
    public static let alertLater = "稍后处理"

    // MARK: 求助详情弹窗（child.html showSOS）
    /// 位置卡标题
    public static let locationCaption = "求助时的位置"
    /// 无位置占位（与服务端 SOSItem.hasLocation=false 同口径）
    public static let noLocation = "未能获取求助时的位置"
    /// 响应按钮
    public static let respondButton = "我来响应"
    /// 拨号按钮
    public static let callButton = "打电话"
    /// 待响应态的底部文字按钮
    public static let laterButton = "稍后处理"

    /// 弹窗标题：推送打开（incoming）→ 全屏同款标题；列表/横幅进入 → 「{who}的 SOS 求助」
    public static func sheetTitle(whoName: String, incoming: Bool) -> String {
        incoming ? alertTitle : "\(whoName)的 SOS 求助"
    }

    /// 抬头行（原型 `clock+' 发起 · '+(pending ? '待响应' : (responder||'家人')+'已响应')`）
    public static func headerLine(createdAt: Millis, isPending: Bool, responderName: String?) -> String {
        let clock = TimeText.clock(createdAt)
        if isPending { return "\(clock) 发起 · 待响应" }
        let responder = (responderName?.isEmpty == false ? responderName : nil) ?? "家人"
        return "\(clock) 发起 · \(responder)已响应"
    }
}
