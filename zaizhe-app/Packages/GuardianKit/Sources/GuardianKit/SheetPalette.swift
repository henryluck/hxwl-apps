import SwiftUI

// MARK: - Task 48 WP-C 新增令牌与弹层宿主样式（简报要求：不改动 GuardianTheme.swift，
// 新令牌以 extension 追加在本文件，与另一包各自的新文件合并零冲突）

extension GuardianTheme {
    /// 邀请弹层关闭钮的描边圆环与 ×（审核稿 34 取色 ≈ 原型 var(--purple-deep)，圆底仍为 F2EEF9）
    public static let sheetCloseRing = Color(hex: "7241CA")
}

extension View {
    /// R-48-11：弹层宿主统一**实底白色面板**——默认半透明重模糊会透出底层红色 SOS 元素，
    /// 形似污渍（无电话 / 报平安 / 统计口径等弹层的 B 级差异）。iOS 16.4+ 用
    /// `presentationBackground`（覆盖整个呈现容器，含抓取区）；更早系统回退为内容白底。
    /// 路由级弹层在 RootView 的 sheet 宿主上统一调用一处；嵌套本地弹层（邀请二维码）各自调用。
    @ViewBuilder
    public func sheetOpaquePanel() -> some View {
        if #available(iOS 16.4, *) {
            presentationBackground(GuardianTheme.card)
        } else {
            background(GuardianTheme.card)
        }
    }
}

// MARK: - R-48-20：小信息弹层高度贴合内容（Task 48 最终小修 B / B7）

/// 内容高度量测键（`sheetFitContentHeight` 内部使用）
public struct SheetContentHeightKey: PreferenceKey {
    public static var defaultValue: CGFloat = 0
    public static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

extension View {
    /// 小信息弹层高度贴合内容：量出内容高 → `presentationDetents([.height(h)])`。
    /// 原型 37 一类紧凑小弹层此前用 `.medium`（≈53% 屏高）：标题距顶约 115pt、
    /// 按钮下方约 140pt 空白（r3 判上轮漏看，非回归）。
    ///
    /// 使用约束（复审 Minor）：
    /// - 高度靠量内容得到——内容里若有**垂直方向的弹性子视图**（`Spacer`、
    ///   `maxHeight: .infinity` 等），`padding` 必须保持默认 0：弹性子视图会把内容
    ///   撑到当前 detent 高，detent = measured + `padding` 就随每次量测逐拍上涨直到
    ///   `maxHeight`；当前五个落点均为默认 0。
    /// - 首帧 detent 从 `estimatedHeight` 过渡到实测值有一拍调整（iOS 16.4+ 有系统
    ///   过渡动画）——估值给准一些可以减小跳动。
    /// - iOS 16.0 起可用：只用 `presentationDetents(.height)`、GeometryReader、
    ///   `onPreferenceChange`。
    public func sheetFitContentHeight(estimatedHeight: CGFloat,
                                      padding: CGFloat = 0,
                                      minHeight: CGFloat = 120,
                                      maxHeight: CGFloat = 560) -> some View {
        modifier(SheetFitContentModifier(estimatedHeight: estimatedHeight,
                                         padding: padding,
                                         minHeight: minHeight,
                                         maxHeight: maxHeight))
    }
}

/// `sheetFitContentHeight` 的实现（见上）。注意：`measured` 已包含内容自带的
/// `.padding(20)`（background 量的是整个内容视图），`padding` 只是可选的额外
/// 呼吸余量（默认 0 = 完全贴合；首帧 grabber 区域与内容顶部留白由系统弹层绘制）。
struct SheetFitContentModifier: ViewModifier {
    let estimatedHeight: CGFloat
    var padding: CGFloat
    let minHeight: CGFloat
    let maxHeight: CGFloat
    @State private var measured: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .background(
                GeometryReader { geo in
                    Color.clear.preference(key: SheetContentHeightKey.self,
                                           value: geo.size.height)
                }
            )
            .onPreferenceChange(SheetContentHeightKey.self) { measured = $0 }
            .presentationDetents([.height(detentHeight)])
    }

    /// 量测前用估值，量出后 = 内容高 + 额外余量（夹取）
    private var detentHeight: CGFloat {
        let raw = measured > 0 ? measured + padding : estimatedHeight
        return min(max(raw, minHeight), maxHeight)
    }
}
