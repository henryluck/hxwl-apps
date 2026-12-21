import SwiftUI

// MARK: - 原型 SVG 移植图标（Task 48 修复轮 WP-A）

/// 原型内联 SVG 图标的矢量素材渲染（`Resources/Assets.xcassets` 的 Icon*.imageset，
/// PDF 模板渲染——着色跟随 `.foregroundColor`，线型与原型引擎 `icon()` 一致）。
/// 用法：`IconAsset("IconPinOutline", size: 23).foregroundColor(...)`。
public struct IconAsset: View {
    let name: String
    let size: CGFloat

    public init(_ name: String, size: CGFloat) {
        self.name = name
        self.size = size
    }

    public var body: some View {
        Image(name)
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
    }
}
