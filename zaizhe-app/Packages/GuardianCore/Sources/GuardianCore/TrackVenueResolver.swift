import Foundation

// MARK: - 可信场所复核（V4.12.6 今日行程 · 地点汇总）
// 高德周边检索的候选 POI 要过三道关才算「到访场所」——规格明确要避免「拿距离最近的药店、
// 学校、商铺代替真实目的地」。纯函数，不依赖任何厂商 SDK；AMapUI 把 AMapPOI 映射成
// TrackVenueCandidate 后交给这里裁决。

/// 周边检索候选（AMapUI 从高德 AMapPOI 映射；坐标 GCJ-02）
public struct TrackVenueCandidate: Equatable {
    public let id: String
    public let name: String
    /// 高德 typecode（六位：大类 2 + 中类 2 + 小类 2）
    public let typecode: String
    /// 到检索中心点的距离（米；高德周边检索返回）
    public let distance: Double

    public init(id: String, name: String, typecode: String, distance: Double) {
        self.id = id
        self.name = name
        self.typecode = typecode
        self.distance = distance
    }
}

public enum TrackVenueResolver {

    /// 检索半径（米）。停留代表点固定锚点到场所边界的最大范围
    public static let searchRadiusM: Int = 200

    /// 检索类型（高德 typecode 中类，`|` 分隔，直接作 AMapPOIAroundSearchRequest.types）。
    /// 周边检索 types 为空时高德默认只搜餐饮 / 生活服务 / 商务住宅——公园根本不返回，必须显式传。
    public static let searchTypes = [
        "110100",  // 公园广场
        "110200",  // 风景名胜
        "110300",  // 纪念馆
        "060100",  // 购物中心
        "060200",  // 商场
        "060300",  // 综合市场 / 超市
        "080100",  // 综合医院
        "080200",  // 专科医院
        "141200",  // 学校（高等院校 / 中学 / 小学）
        "140100",  // 体育场馆
        "140200",  // 文化场馆（剧院 / 图书馆 / 博物馆）
    ].joined(separator: "|")

    /// 复核用类型前缀（真会待 10 分钟以上的目的地）
    static let venueTypePrefixes = [
        "1101", "1102", "1103",           // 公园广场 / 风景名胜 / 纪念馆
        "0601", "0602", "0603",           // 购物中心 / 商场 / 综合市场
        "0801", "0802",                   // 医院
        "1412",                           // 学校
        "1401", "1402",                   // 体育场馆 / 文化场馆
    ]
    /// 「学校 / 商场」类：规格点名不能仅凭最近就当目的地，距离门槛收紧
    static let strictTypePrefixes = ["1412", "0601", "0602", "0603"]
    static let maxDistanceM: Double = 60
    static let strictDistanceM: Double = 30

    /// 附属设施 / 路过型关键词（名称包含即排除）
    static let excludedKeywords = [
        "出入口", "入口", "出口", "售票处", "收费处", "停车场", "停车位", "公厕", "洗手间", "厕所",
        "地铁站", "公交站", "加油站", "充电站", "充电桩", "药店", "药房", "便利店",
        "报刊亭", "快递", "驿站", "ATM", "银行", "网点", "门卫", "保安", "岗亭",
    ]
    /// 附属设施后缀（如「清溪公园-东门」「XX公园南门」→ 是门，不是场所）
    static let excludedSuffixes = [
        "东门", "西门", "南门", "北门", "正门", "侧门", "后门", "前门", "大门", "临时门",
        "入口", "出口", "停车场", "停车位", "售票处", "收费处", "公厕", "洗手间", "厕所",
    ]

    /// 单个候选是否可作为到访场所
    public static func accepted(_ c: TrackVenueCandidate) -> Bool {
        let name = c.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return false }
        if excludedKeywords.contains(where: { name.contains($0) }) { return false }
        if excludedSuffixes.contains(where: { name.hasSuffix($0) }) { return false }
        guard venueTypePrefixes.contains(where: { c.typecode.hasPrefix($0) }) else { return false }
        let strict = strictTypePrefixes.contains { c.typecode.hasPrefix($0) }
        return c.distance <= (strict ? strictDistanceM : maxDistanceM)
    }

    /// 候选列表 → 可信场所名（按距离升序取第一个通过复核的；没有 → nil，保持道路级展示）
    public static func pick(_ candidates: [TrackVenueCandidate]) -> String? {
        candidates
            .filter(accepted)
            .min { ($0.distance, $0.name) < ($1.distance, $1.name) }?
            .name
    }

    /// 该行程行是否需要场所解析：无名停留（服务端 places 未命中 → 名称回落「地点待确认」或「xx附近」）
    public static func needsResolve(name: String, kind: TrackVisitKind) -> Bool {
        guard kind == .stay else { return false }
        return name == "地点待确认" || name.hasSuffix("附近")
    }
}
