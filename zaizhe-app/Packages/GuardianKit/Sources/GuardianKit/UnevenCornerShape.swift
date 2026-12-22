import SwiftUI

/// 上下不等圆角（审核稿 guide1 照片卡 100/100/26/26 拱顶卡、guide3 照片 0/0/55/15；
/// GuestHomeView 门面卡 26/0 也复用）。iOS 16.0 兼容（UnevenRoundedRectangle 要 16.4）。
public struct UnevenCornerShape: Shape {
    var topRadius: CGFloat
    var bottomRadius: CGFloat
    /// 底部大圆角（guide3 左 55 / 右 15；传 0 = 与 bottomRadius 相同）
    var largeBottomRadius: CGFloat

    public init(topRadius: CGFloat, bottomRadius: CGFloat, largeBottomRadius: CGFloat = 0) {
        self.topRadius = topRadius
        self.bottomRadius = bottomRadius
        self.largeBottomRadius = largeBottomRadius
    }

    public func path(in rect: CGRect) -> Path {
        var path = Path()
        let w = rect.width, h = rect.height
        let tr = min(topRadius, w / 2, h / 2)
        let br = min(bottomRadius, w / 2, h / 2)
        let bl = min(largeBottomRadius > 0 ? largeBottomRadius : bottomRadius, w / 2, h / 2)
        path.move(to: CGPoint(x: tr, y: 0))
        path.addLine(to: CGPoint(x: w - tr, y: 0))
        path.addArc(center: CGPoint(x: w - tr, y: tr), radius: tr,
                    startAngle: .degrees(-90), endAngle: .degrees(0), clockwise: false)
        path.addLine(to: CGPoint(x: w, y: h - br))
        path.addArc(center: CGPoint(x: w - br, y: h - br), radius: br,
                    startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
        path.addLine(to: CGPoint(x: bl, y: h))
        path.addArc(center: CGPoint(x: bl, y: h - bl), radius: bl,
                    startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false)
        path.addLine(to: CGPoint(x: 0, y: tr))
        path.addArc(center: CGPoint(x: tr, y: tr), radius: tr,
                    startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
        path.closeSubpath()
        return path
    }
}
