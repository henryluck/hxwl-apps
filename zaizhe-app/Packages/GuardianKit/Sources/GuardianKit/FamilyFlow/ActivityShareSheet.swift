import SwiftUI
import UIKit

// MARK: - 系统分享（Task 32；原型 navigator.share 的原生对应物）

/// `UIActivityViewController` 包装：分享邀请码文本或二维码图片。
/// iPhone 上必须挂 sourceRect 才不崩（iPad 检查）——本工程仅 iPhone，仍按规范给 popover 源留空实现。
public struct ActivityShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    public init(items: [Any]) {
        self.items = items
    }

    public func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    public func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
