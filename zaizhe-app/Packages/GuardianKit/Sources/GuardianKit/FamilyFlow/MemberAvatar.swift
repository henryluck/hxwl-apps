import GuardianCore
import SwiftUI

/// 成员头像徽（R-48 修复轮：原型家庭成员用插画头像——App 无真实照片入口，改为按角色
/// 分配插画默认头像：父母角色 = 两张老年头像、子女角色 = 两张年轻头像；按称呼稳定取
/// 同一张（同一成员每次相同）。只改实现、不改调用方签名（首页 / 设置页 / JoinedView 共用）。
public struct MemberAvatar: View {
    let name: String
    let role: FamilyRole
    var diameter: CGFloat = 38

    public init(name: String, role: FamilyRole, diameter: CGFloat = 38) {
        self.name = name
        self.role = role
        self.diameter = diameter
    }

    /// 角色对应的插画组（素材 = 原型素材库 336×336 人物插画：
    /// AvatarElderFemale/Female 老年组、AvatarYoung* 年轻组）
    private var assetPool: [String] {
        role == .parent
            ? ["AvatarElderFemale", "AvatarElderMale"]
            : ["AvatarYoungFemale", "AvatarYoungMale"]
    }

    /// 稳定选择：以称呼为键做固定散列（同一称呼恒取同一张；空名取第一张兜底）
    private var assetName: String {
        let hash = name.unicodeScalars.reduce(0) { ($0 &+ Int($1.value) &* 31) }
        let index = ((hash % 2) + 2) % 2
        return assetPool[index]
    }

    public var body: some View {
        Image(assetName)
            .resizable()
            .scaledToFill()
            .frame(width: diameter, height: diameter)
            .clipShape(Circle())
            .overlay(Circle().stroke(Color.white, lineWidth: diameter > 40 ? 2 : 0))
            .accessibilityHidden(true)
    }
}
