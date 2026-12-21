import Foundation

// MARK: - 常用地点（围栏）表单（Task 36；原型 fences 页 + ios-server places.py 口径）

/// 地点编辑与列表的纯判定（半径档位、5 个上限、「家」不可删、提交前两条原型校验）。
public enum PlaceForm {
    /// 半径档位（服务端 `ALLOWED_RADII`；原型 chips「100/200/300/500 米」）
    public static let allowedRadii: [Int] = [100, 200, 300, 500]
    /// 地点上限（服务端 `MAX_PLACES = 5`）
    public static let maxPlaces = 5
    /// 「家」的固定名（服务端建家即写入，不可改名不可删除）
    public static let homeName = "家"
    /// 新建默认半径（服务端 `DEFAULT_HOME_RADIUS_M`）
    public static let defaultRadius = 200

    /// 是否可删（「家」不可删）
    public static func canDelete(isHome: Bool) -> Bool { !isHome }

    /// 是否还能新增（已满 5 个不可加）
    public static func canAdd(placesCount: Int) -> Bool { placesCount < maxPlaces }

    /// 底部新增按钮文案（原型 `+ 添加常用地点（N/5）` / `已达上限（最多 5 个地点）`）
    public static func addButtonTitle(placesCount: Int) -> String {
        canAdd(placesCount: placesCount)
            ? "+ 添加常用地点（\(placesCount)/\(maxPlaces)）"
            : "已达上限（最多 \(maxPlaces) 个地点）"
    }

    /// 「已设置地点」徽标（原型 `N / 5`）
    public static func quotaBadge(placesCount: Int) -> String {
        "\(placesCount) / \(maxPlaces)"
    }

    /// 地图卡上的半径徽标（原型 `半径 {r}m`）
    public static func radiusBadge(_ radius: Int) -> String {
        "半径 \(radius)m"
    }

    /// 家庭设置里「常用地点与围栏」行的摘要（原型 `v3FenceSummary`）
    public static func summary(placesCount: Int, firstPlaceName: String?) -> String {
        guard placesCount > 0, let firstPlaceName, !firstPlaceName.isEmpty else {
            return "未设置（0/\(maxPlaces)）"
        }
        return "已设 \(placesCount)/\(maxPlaces) · \(firstPlaceName)"
    }

    // MARK: 提交前校验（原型两条 toast 口径；其余约束交服务端文案兜底）

    public enum Problem: Equatable {
        /// 名称或地址为空（原型：`请填写地点名称和详细地址`）
        case missingNameOrAddress
        /// 非家的地点占用「家」名（原型：`名称已使用，请使用其他地点名称`）
        case homeNameReused
        /// 该地点尚无确定坐标且用户未在地图 / 搜索结果里选过中心点
        /// （R-47-1；服务端 `app/family/places.py:89` 文案逐字）
        case missingCoordinates
    }

    /// 提交前校验。`isHome` 时名称固定为「家」、地址必填（原型保存前要求两栏非空）。
    public static func prevalidate(name: String, address: String, isHome: Bool) -> [Problem] {
        var problems: [Problem] = []
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedAddress = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedName.isEmpty || trimmedAddress.isEmpty {
            problems.append(.missingNameOrAddress)
        }
        if !isHome, trimmedName == homeName {
            problems.append(.homeNameReused)
        }
        return problems
    }

    /// 提交前校验（R-47-1 带坐标入参版）：在原型两条之后追加「未选点」判定——
    /// 该地点尚无确定坐标（新增，或既有地点坐标为空）且用户没点过地图 / 没选过
    /// 搜索结果 → 不放行（否则围栏会落到初始中心占位，服务端对新建未带坐标
    /// 本就返回 9028「请在地图上选择地点位置」，`app/family/places.py:88-89`）。
    /// 编辑已有坐标的地点未重新选点 → 放行并沿用原坐标（`places.py:97` 口径）。
    public static func prevalidate(name: String, address: String, isHome: Bool,
                                   hasCoordinates: Bool, hasPickedCenter: Bool) -> [Problem] {
        var problems = prevalidate(name: name, address: address, isHome: isHome)
        if !hasCoordinates, !hasPickedCenter {
            problems.append(.missingCoordinates)
        }
        return problems
    }

    /// 校验结果对应的提示文案（原型 toast 逐字；未选点为服务端文案逐字）
    public static func toast(for problem: Problem) -> String {
        switch problem {
        case .missingNameOrAddress: return "请填写地点名称和详细地址"
        case .homeNameReused: return "名称已使用，请使用其他地点名称"
        case .missingCoordinates: return "请在地图上选择地点位置"
        }
    }

    // MARK: R-47-2（Task 47 修复轮）：新增 / 待设置坐标时的初始地图中心

    /// 初始地图中心的候选点（经纬度对；GuardianCore 不依赖 Capabilities.MapCoordinate，
    /// 视图层自行映射）。
    public struct CenterCandidate: Equatable {
        public let latitude: Double
        public let longitude: Double

        public init(latitude: Double, longitude: Double) {
            self.latitude = latitude
            self.longitude = longitude
        }
    }

    /// 成员最新位置候选（`Member.latest`；ts 用于「取最新」判定）
    public struct LatestLocationCandidate: Equatable {
        public let latitude: Double
        public let longitude: Double
        public let ts: Millis

        public init(latitude: Double, longitude: Double, ts: Millis) {
            self.latitude = latitude
            self.longitude = longitude
            self.ts = ts
        }
    }

    /// 初始地图中心（R-47-2）：家庭「家」的坐标优先——即使成员点更新；
    /// 无有效家坐标 → 成员最新位置里 `ts` 最新的点；都没有 → nil（调用方回落
    /// 自己的默认中心）。理由：`searchPOI(keyword:near: center)` 以初始中心为
    /// 「附近」基准，恒用自拟默认中心会让北京以外的用户搜到偏向北京的结果。
    /// 「家」的有效坐标（lat / lng 成对非空）由调用方过滤后传入。
    public static func initialCenter(home: CenterCandidate?,
                                     memberLatests: [LatestLocationCandidate]) -> CenterCandidate? {
        if let home { return home }
        return memberLatests.max(by: { $0.ts < $1.ts }).map {
            CenterCandidate(latitude: $0.latitude, longitude: $0.longitude)
        }
    }
}
