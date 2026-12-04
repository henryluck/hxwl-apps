import SwiftUI

// MARK: - ARWalk 移植主题适配（源 App 的 \.fieldTheme 环境键 → NavKit 静态色板）
//
// 源 App（FieldNavKit）的主题经环境键 `\.fieldTheme` 注入，取法是 `theme.bg` / `theme.ink1` 等；
// 本包的主题是静态色板 `NavTheme`（Theme.swift），属性名不同（ink / inkSoft / panel）。
// 为把 ARWalk 五个文件原样搬过来少改内容，这里给 View 提供同名 `theme` 计算属性做别名映射，
// 五个文件里的 `@Environment(\.fieldTheme) private var theme` 行删除即可，其余引用零改动。
//
// 映射表（源 → NavKit）：
//   bg      → bg        页面底色
//   surface → panel     卡片底色
//   accent  → accent    主题色
//   ink1    → ink       主文字
//   ink2    → inkSoft   次级文字
//   line    → line      描边

extension View {
    /// 源 App 主题入口的等价物；ARWalk 文件统一用 `theme.xxx` 取色
    var arwalkTheme: ARWalkThemePalette { ARWalkThemePalette() }
}

/// ARWalk 专用调色板别名（映射 NavTheme；字段名与源 App fieldTheme 对齐）
struct ARWalkThemePalette {
    var bg: Color { NavTheme.bg }
    var surface: Color { NavTheme.panel }
    var accent: Color { NavTheme.accent }
    var ink1: Color { NavTheme.ink }
    var ink2: Color { NavTheme.inkSoft }
    var line: Color { NavTheme.line }
}
