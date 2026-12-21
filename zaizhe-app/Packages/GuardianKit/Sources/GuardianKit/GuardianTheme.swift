import CoreKit
import SwiftUI

/// 主题令牌（spec §5.9/契约 §6 逐字；系统字体；不跟随深色模式——工程已钉 UIUserInterfaceStyle: Light）。
public enum GuardianTheme {
    public static let background = Color(hex: "F2EEF9")
    public static let card = Color(hex: "FFFFFF")
    public static let separator = Color(hex: "E1D8F2")
    public static let primary = Color(hex: "765CC4")
    public static let lightPurple = Color(hex: "EFEAFA")
    public static let textPrimary = Color(hex: "241F31")
    public static let textSecondary = Color(hex: "585268")
    public static let textPurple = Color(hex: "5C4891")
    public static let sosRed = Color(hex: "DF4646")
    public static let successGreen = Color(hex: "2D6A46")
    public static let cardCorner: CGFloat = 20
    public static let hMargin: CGFloat = 17
}
