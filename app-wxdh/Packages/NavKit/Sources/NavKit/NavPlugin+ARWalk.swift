import Capabilities
import SwiftUI

/// AR 步行导航插件（移植自参考工程 1118）：百度 WalkNavi 实景诱导，Pro 会员功能。
/// Tab 渲染条件由壳层控制：spec.plugins 含 field_arwalk 且 integrations.baidu 配置在位才出现。
public enum ARWalkPlugin: AppPlugin {
    public static let manifest = PluginManifest(
        id: "field_arwalk",
        name: "AR导航",
        version: "1.0.0",
        summary: "AR 实景步行诱导",
        minIOS: "16.0",
        needsWidgetExtension: false,
        tabTitle: "AR导航",
        tabIcon: "arkit"
    )

    @MainActor
    public static func makeEntryView(context: PluginContext) -> AnyView? {
        // AR 页需要权益（isPro）与定位/检索（NavAppModel 的 LocationService/SearchService）——
        // 复用 NavPlugin 的 model 组装口径：pay + theme 从 PluginContext 来。
        let model = NavAppModel(pay: context.pay, theme: context.theme)
        return AnyView(ARWalkScreen(model: model))
    }
}
