import Capabilities
import GuardianCore
import SwiftUI

/// 查看地点小地图卡（spec 附录 A「地点进出事件『查看地点』→ 弹出地点小地图卡」）。
/// 坐标缺失（无名称坐标事件/「家」待设置）→ placeCard 自带占位（-d13.md NullMapViews 口径）。
public struct PlaceCardSheet: View {
    let context: PlaceCardContext
    let mapViews: any MapViews
    let onClose: () -> Void

    public init(context: PlaceCardContext, mapViews: any MapViews, onClose: @escaping () -> Void) {
        self.context = context
        self.mapViews = mapViews
        self.onClose = onClose
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(context.name)
                    .font(.system(size: 19, weight: .medium))
                    .foregroundColor(GuardianTheme.textPrimary)
                    .lineLimit(1)
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(GuardianTheme.textSecondary)
                }
                .accessibilityIdentifier("placecard.close")
            }
            mapViews.placeCard(name: context.name,
                               latitude: context.latitude,
                               longitude: context.longitude,
                               radiusMeters: context.radiusMeters.map(Double.init))
                .frame(height: 220)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .padding(20)
        // 高度贴合内容：标题行 + 220 地图只有 ~320pt，medium 半屏下上下各空 ~90pt
        .sheetFitContentHeight(estimatedHeight: 330)
    }
}
