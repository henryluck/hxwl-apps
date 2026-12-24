import GuardianCore
import SwiftUI

/// 家庭系统头像目录（V4.12.2）：服务端 avatarId ↔ FamilyAvatars.xcassets 的 imageset 名一一对应。
///
/// 四类各 3 张：family_mother_01…03 / family_father_01…03 / family_son_01…03 / family_daughter_01…03。
/// 服务端在建家/入家事务内按可信 group 分配并保证同家庭内不重复；客户端只负责按 id 展示，
/// 不自行挑选、不猜性别。
public enum FamilyAvatarCatalog {
    public static let groups = ["mother", "father", "son", "daughter"]
    public static let variantsPerGroup = 3

    /// 全部合法 avatarId
    public static var allIds: [String] {
        groups.flatMap { g in (1...variantsPerGroup).map { String(format: "family_%@_%02d", g, $0) } }
    }

    /// 是否为素材目录内的合法 id
    public static func isKnown(_ avatarId: String?) -> Bool {
        guard let id = avatarId, !id.isEmpty else { return false }
        return UIImage(named: id) != nil
    }

    /// 按 avatarId 取系统头像；未知/缺失返回 nil（由调用方走占位）。
    public static func image(for avatarId: String?) -> UIImage? {
        guard let id = avatarId, !id.isEmpty else { return nil }
        return UIImage(named: id)
    }
}

/// 成员头像徽。
///
/// 优先级（V4.12.2）：
/// 1. **自选照片** `avatarURL` 非空 → 网络加载，失败回落到下一级
/// 2. **系统头像** `avatarId`（服务端分配，FamilyAvatars.xcassets）
/// 3. **文字占位** `placeholderSlot` 非零 → 圆形底 + 昵称首字
/// 4. **旧插画回落**（旧服务端/未分配）：父母 = 老年组、子女 = 年轻组，按 seed 奇偶
///
/// 需求「不猜性别」只针对新分配；第 4 级仅服务历史数据。
public struct MemberAvatar: View {
    let name: String
    let role: FamilyRole
    var diameter: CGFloat = 38
    /// 旧插画性别种子（成员 userId）；nil = 按称呼散列回落
    var seed: Int?
    /// 自选照片绝对 URL（`FamilyService.avatarURL(_:)`）；nil = 未设置
    var avatarURL: URL?
    /// 系统头像 id（服务端 avatarId）
    var avatarId: String?
    /// 文字占位序号（服务端 placeholderSlot；0 = 未占位）
    var placeholderSlot: Int = 0

    public init(name: String, role: FamilyRole, diameter: CGFloat = 38, seed: Int? = nil,
                avatarURL: URL? = nil, avatarId: String? = nil, placeholderSlot: Int = 0) {
        self.name = name
        self.role = role
        self.diameter = diameter
        self.seed = seed
        self.avatarURL = avatarURL
        self.avatarId = avatarId
        self.placeholderSlot = placeholderSlot
    }

    /// 便于从 `Member` / `User` 直接构造。
    public init(member: Member, diameter: CGFloat = 38, avatarURL: URL? = nil) {
        self.init(name: member.displayTitle, role: FamilyRole(rawValue: member.role) ?? .child,
                  diameter: diameter, seed: member.userId, avatarURL: avatarURL,
                  avatarId: member.avatarId, placeholderSlot: member.placeholderSlot ?? 0)
    }

    /// 旧插画组（仅作最后一级回落）
    private var legacyPool: [String] {
        role == .parent
            ? ["AvatarElderFemale", "AvatarElderMale"]
            : ["AvatarYoungFemale", "AvatarYoungMale"]
    }

    private var legacyAssetName: String {
        let index: Int
        if let seed {
            index = ((seed % 2) + 2) % 2
        } else {
            let hash = name.unicodeScalars.reduce(0) { ($0 &+ Int($1.value) &* 31) }
            index = ((hash % 2) + 2) % 2
        }
        return legacyPool[index]
    }

    public var body: some View {
        Group {
            if let avatarURL {
                RemoteAvatar(url: avatarURL) { systemOrFallback }
            } else {
                systemOrFallback
            }
        }
        .frame(width: diameter, height: diameter)
        .clipShape(Circle())
        .overlay(Circle().stroke(Color.white, lineWidth: diameter > 40 ? 2 : 0))
        .accessibilityHidden(true)
    }

    /// 系统头像 → 文字占位 → 旧插画
    @ViewBuilder private var systemOrFallback: some View {
        if let image = FamilyAvatarCatalog.image(for: avatarId) {
            Image(uiImage: image).resizable().scaledToFill()
        } else if placeholderSlot > 0 {
            PlaceholderAvatar(name: name, slot: placeholderSlot, diameter: diameter)
        } else {
            Image(legacyAssetName).resizable().scaledToFill()
        }
    }
}

/// 文字占位头像：圆形纯色底（按 slot 1–6 固定色）+ 昵称首字（最多 1 个字素）。
struct PlaceholderAvatar: View {
    let name: String
    let slot: Int
    let diameter: CGFloat

    /// 6 种低饱和底色，与家庭氛围一致；按 slot 固定，同一成员换机不变
    private static let palette: [Int: Color] = [
        1: Color(red: 0.96, green: 0.80, blue: 0.45),   // 暖黄
        2: Color(red: 0.55, green: 0.78, blue: 0.72),   // 青绿
        3: Color(red: 0.80, green: 0.70, blue: 0.90),   // 淡紫
        4: Color(red: 0.95, green: 0.68, blue: 0.68),   // 粉红
        5: Color(red: 0.62, green: 0.76, blue: 0.92),   // 天蓝
        6: Color(red: 0.80, green: 0.82, blue: 0.70),   // 草绿
    ]

    private var background: Color { Self.palette[slot] ?? Self.palette[1]! }

    private var initial: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let first = trimmed.first.map(String.init) ?? "家"
        return String(first.prefix(1))
    }

    var body: some View {
        ZStack {
            Circle().fill(background)
            Text(initial)
                .font(.system(size: diameter * 0.42, weight: .semibold, design: .rounded))
                .foregroundColor(.white)
                .minimumScaleFactor(0.6)
                .lineLimit(1)
        }
    }
}

/// 网络头像：加载中与失败时都显示 `placeholder`（默认头像），避免闪空白。
/// 走系统 URLCache——同一 URL 二次展示（成员列表 ↔ 首页）直接命中磁盘缓存不再抖回默认。
private struct RemoteAvatar<Placeholder: View>: View {
    let url: URL
    @ViewBuilder let placeholder: () -> Placeholder

    var body: some View {
        AsyncImage(url: url, transaction: .init(animation: .easeIn(duration: 0.15))) { phase in
            switch phase {
            case .success(let image):
                image.resizable().scaledToFill()
            default:
                placeholder()
            }
        }
    }
}
