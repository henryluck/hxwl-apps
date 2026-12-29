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
///
/// 测试反馈（12.28 表 row=35 第 2 条）：切换 Tab 时头像先闪一下默认头像再变成设置过的头像。
/// 根因是 `AsyncImage` 每次视图重建都从 `.empty` 阶段开始——先渲染占位（系统头像/插画），
/// 等 URLSession 从 URLCache 读回（哪怕命中磁盘缓存）后才切到真图，中间至少一帧可见占位。
/// 修法：进程级 `AvatarImageCache` 内存缓存，命中时**构造期同步**直接出图、不经异步阶段；
/// 未命中才走 URLSession 加载并在成功后写入缓存。同一进程内二次展示不再闪。
struct RemoteAvatar<Placeholder: View>: View {
    let url: URL
    @ViewBuilder let placeholder: () -> Placeholder
    /// 内存缓存命中图（internal：宿主测试断言「构造即命中」；private(set) 不影响视图）
    @State internal var cached: UIImage?

    init(url: URL, @ViewBuilder placeholder: @escaping () -> Placeholder) {
        self.url = url
        self.placeholder = placeholder
        // 构造期同步查缓存：首帧就直接出真图，不先画占位再切换（onAppear 查会晚一帧）
        _cached = State(initialValue: AvatarImageCache.image(for: url))
    }

    @State private var loading = false

    var body: some View {
        Group {
            if let cached {
                Image(uiImage: cached).resizable().scaledToFill()
            } else {
                placeholder()
                    .onAppear { Task { await loadIfNeeded() } }
            }
        }
    }

    /// 未命中内存缓存：走共享 URLSession（底层仍是系统 URLCache，磁盘命中即回）拿 UIImage，
    /// 写入内存缓存后 `cached` 置位触发重绘。用 URLSession 而非 AsyncImage——后者 success
    /// 阶段只给 SwiftUI `Image`，取不到 `UIImage` 存不进缓存。
    /// internal async：宿主测试直接 await（不依赖 onAppear 触发）。
    @MainActor
    func loadIfNeeded() async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        if let image = await AvatarImageCache.load(url) {
            AvatarImageCache.store(image, for: url)
            cached = image
        }
    }
}

/// 进程级头像内存缓存（头像 URL 带版本/文件名，内容不可变，不设过期；内存警告时整体清空）。
enum AvatarImageCache {
    private static let lock = NSLock()
    private static var storage: [URL: UIImage] = [:]
    /// 收到内存警告整体清空（头像很小、可随时从 URLCache/网络重新加载）
    private static let warningObserver: NSObjectProtocol = NotificationCenter.default.addObserver(
        forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main
    ) { _ in removeAll() }
    @inline(__always) private static func warmUp() { _ = warningObserver }

    static func image(for url: URL) -> UIImage? {
        warmUp()
        lock.lock(); defer { lock.unlock() }
        return storage[url]
    }

    static func store(_ image: UIImage, for url: URL) {
        lock.lock(); defer { lock.unlock() }
        storage[url] = image
    }

    static func removeAll() {
        lock.lock(); defer { lock.unlock() }
        storage.removeAll()
    }

    /// 可注入的加载器（测试替换；默认 URLSession + 系统请求缓存，磁盘命中即秒回）
    @MainActor static var load: (URL) async -> UIImage? = { url in
        guard let (data, _) = try? await URLSession.shared.data(from: url) else { return nil }
        return UIImage(data: data)
    }
}
