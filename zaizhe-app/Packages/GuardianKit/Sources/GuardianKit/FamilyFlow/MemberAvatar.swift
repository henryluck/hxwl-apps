import GuardianCore
import SwiftUI

/// 成员头像徽。
///
/// 优先级：**真实头像**（`avatarURL` 非空 → 网络加载，失败回落插画）→ 插画默认头像
/// （父母角色 = 老年组两张、子女角色 = 年轻组两张；按 `seed`（成员 userId）奇偶定性别，
/// 同一成员恒定、同家庭两人天然错开；无 seed 按称呼散列）。
///
/// 素材 = 原型素材库 336×336 人物插画：AvatarElderFemale/Male 老年组、AvatarYoung* 年轻组。
public struct MemberAvatar: View {
    let name: String
    let role: FamilyRole
    var diameter: CGFloat = 38
    /// 性别选取种子（成员 userId）；nil = 按称呼散列回落
    var seed: Int?
    /// 真实头像绝对 URL（由 `FamilyService.avatarURL(_:)` 把服务端相对路径拼好）；nil = 用插画
    var avatarURL: URL?

    public init(name: String, role: FamilyRole, diameter: CGFloat = 38, seed: Int? = nil,
                avatarURL: URL? = nil) {
        self.name = name
        self.role = role
        self.diameter = diameter
        self.seed = seed
        self.avatarURL = avatarURL
    }

    /// 角色对应的插画组
    private var assetPool: [String] {
        role == .parent
            ? ["AvatarElderFemale", "AvatarElderMale"]
            : ["AvatarYoungFemale", "AvatarYoungMale"]
    }

    /// 插画选取：有 seed 按 seed 奇偶（偶 = 女 / 奇 = 男），无 seed 按称呼固定散列。
    private var assetName: String {
        let index: Int
        if let seed {
            index = ((seed % 2) + 2) % 2
        } else {
            let hash = name.unicodeScalars.reduce(0) { ($0 &+ Int($1.value) &* 31) }
            index = ((hash % 2) + 2) % 2
        }
        return assetPool[index]
    }

    public var body: some View {
        Group {
            if let avatarURL {
                RemoteAvatar(url: avatarURL) { fallback }
            } else {
                fallback
            }
        }
        .frame(width: diameter, height: diameter)
        .clipShape(Circle())
        .overlay(Circle().stroke(Color.white, lineWidth: diameter > 40 ? 2 : 0))
        .accessibilityHidden(true)
    }

    /// 插画默认头像（也是网络头像加载失败时的回落）
    private var fallback: some View {
        Image(assetName)
            .resizable()
            .scaledToFill()
    }
}

/// 网络头像：加载中与失败时都显示 `placeholder`（默认插画），避免闪空白。
/// 走系统 URLCache——同一 URL 二次展示（成员列表 ↔ 首页）直接命中磁盘缓存不再抖回插画。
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
