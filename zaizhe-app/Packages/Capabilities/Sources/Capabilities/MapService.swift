import CoreGraphics
import CoreKit
import CoreLocation
import Foundation
import GuardianCore
import SwiftUI

// MARK: - 地图能力协议（契约 §3：GuardianKit/业务代码只认本协议；实现落 AMapUI，壳层装配）
// 坐标口径（spec §5.6）：本协议全部经纬度一律 GCJ-02（高德坐标）。系统定位得到的 WGS-84
// 由调用方先经 GuardianCore.CoordinateTransform 转换；AMapUI 不再自己转。
// 本文件只用 Foundation/CoreGraphics/CoreLocation/SwiftUI 类型，不 import 任何厂商 SDK。

/// GCJ-02 坐标
public struct MapCoordinate: Equatable {
    public var latitude: Double
    public var longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }
}

/// POI 检索结果（id = 高德 uid，去重键）
public struct MapPlace: Equatable, Identifiable {
    public let id: String
    public let name: String
    public let address: String
    public let latitude: Double
    public let longitude: Double

    public init(id: String, name: String, address: String, latitude: Double, longitude: Double) {
        self.id = id
        self.name = name
        self.address = address
        self.latitude = latitude
        self.longitude = longitude
    }
}

/// 围栏总览卡里的一个地点（GuardianKit 围栏列表页用；坐标为 GCJ-02）
public struct MapFencePin: Equatable, Identifiable {
    public let id: Int
    public let name: String
    public let coordinate: MapCoordinate
    public let radiusMeters: Double
    public init(id: Int, name: String, coordinate: MapCoordinate, radiusMeters: Double) {
        self.id = id
        self.name = name
        self.coordinate = coordinate
        self.radiusMeters = radiusMeters
    }
}

/// 逆地理编码结果（地点编辑页自动填 formattedAddress、可改）
public struct MapReGeocode: Equatable {
    public let formattedAddress: String
    public let province: String
    public let city: String
    public let district: String

    public init(formattedAddress: String, province: String, city: String, district: String) {
        self.formattedAddress = formattedAddress
        self.province = province
        self.city = city
        self.district = district
    }
}

/// 首页小地图的成员标注（latest 来自服务端 Member.latest，已是 GCJ-02）
public struct MapMemberMarker: Equatable, Identifiable {
    public let userId: Int
    public let name: String
    public let latitude: Double
    public let longitude: Double

    /// 成员身份即 id（接口面声明 Identifiable；计划原文漏了 id 的实现，编译报
    /// 「does not conform to protocol 'Identifiable'」——以 userId 满足，不改字段）
    public var id: Int { userId }

    public init(userId: Int, name: String, latitude: Double, longitude: Double) {
        self.userId = userId
        self.name = name
        self.latitude = latitude
        self.longitude = longitude
    }
}

/// 轨迹折线（V4.12.3 TR05：按重复级别着色——首次浅紫 #B09ADE、第二次 #9276CE、
/// 第三次起固定 #765CC4；3 pt 不透明实线，浅到深顺序绘制，几何重叠不合并）
public struct MapTrackSegment: Equatable {
    public let points: [MapCoordinate]
    /// 重复级别（nil = 旧服务端无着色信息，用最深色 #765CC4 与旧版一致）
    public let level: Int?

    public init(points: [MapCoordinate], level: Int? = nil) {
        self.points = points
        self.level = level
    }

    /// 线色 hex（无 # 前缀）
    public var colorHex: String {
        switch level {
        case 1: return "B09ADE"
        case 2: return "9276CE"
        default: return "765CC4"
        }
    }
}

/// 地图服务不可用（未配置 key / 未同意隐私 / Null 兜底）
public enum MapServiceError: Error, LocalizedError {
    case unavailable

    public var errorDescription: String? { "地图服务未就绪" }
}

// MARK: - 非视图能力（POI 搜索 / 逆地理 / 隐私同意）

/// 全部实现在主 actor（R-iOS-30 同款处理：不标协议会产生「conformance crosses into
/// main actor-isolated code」警告；AMapMapService 的 continuation 槽被并发发起方与
/// SDK 主线程回调同时读写，须收敛在 @MainActor）。
@MainActor
public protocol MapService: AnyObject {
    /// key 已配置且隐私已同意（Null 恒 false）；实现为 `!key.isEmpty && AMapPrivacy.configured`
    /// （configured 以 agreed 为前置，M4 口径）
    var isAvailable: Bool { get }
    func agreePrivacy()
    func searchPOI(keyword: String, near: MapCoordinate?, city: String?) async throws -> [MapPlace]
    func reGeocode(latitude: Double, longitude: Double) async throws -> MapReGeocode
    /// 周边场所候选（V4.12.6 今日行程：无名停留 → 可信场所名）。
    /// 返回检索中心点附近、已按 `TrackVenueResolver.searchTypes` 限定类型的高德 POI 原始候选；
    /// 是否算「到访场所」由 GuardianCore.TrackVenueResolver 复核，本层不裁决。
    /// 失败抛 unavailable；调用方按「保持道路级展示」处理。
    func venueCandidates(near latitude: Double, longitude: Double) async throws -> [TrackVenueCandidate]
}

// MARK: - 视图工厂（返回 AnyView，GuardianKit 经环境注入消费；契约 §4）

/// 轨迹页相机指令（Task 48 收尾修复 C-1；GuardianCore.TrackCameraState 的不可变快照，
/// 经协议传给实现——Capabilities 不持有可变状态）。id 单调递增、0 = 无指令，
/// 实现按 id 变化应用一次；action == nil（或 id 不变）时不产生任何效果。
public struct MapCameraRequest: Equatable {
    public let id: Int
    public let action: MapCameraAction?

    public init(id: Int, action: MapCameraAction?) {
        self.id = id
        self.action = action
    }

    /// 从页面侧的 TrackCameraState 取快照
    public init(_ state: TrackCameraState) {
        self.init(id: state.id, action: state.action)
    }

    /// 无指令（实现侧默认值；其余工厂调用点无需关心相机）
    public static let none = MapCameraRequest(id: 0, action: nil)
}

/// 视图工厂只在主 actor 调用（SwiftUI 页面）；理由同 MapService。
@MainActor
public protocol MapViews: AnyObject {
    func homeMiniMap(members: [MapMemberMarker], onTapMember: @escaping (Int) -> Void) -> AnyView
    /// 轨迹地图（Task 48 收尾修复 C-1 起带相机指令：放大 / 缩小 / 回到最新位置——
    /// 原型 child.html:637–640 data-camera 三钮；Null / 门控态下指令自然无效）
    /// `highlightedSegmentIndexes`（V4.12.5 T17）：选中移动段时该段路段下标集合，其余折线淡化；
    /// nil / 空 = 无选中。下标对应 `segments` 顺序。
    func trackMap(segments: [MapTrackSegment], latest: MapCoordinate?,
                  camera: MapCameraRequest,
                  highlightedSegmentIndexes: Set<Int>?) -> AnyView
    func fenceMap(center: MapCoordinate, radiusMeters: Double, editable: Bool,
                  onCenterChanged: @escaping (MapCoordinate) -> Void) -> AnyView
    /// 全部地点的图钉与围栏圆（所选地点高亮），点图钉回调该地点 id
    ///（Task 36 修复轮 R-fam-22 追加；原型 fences 总览图 child.html:1291–1297）
    func fenceOverview(pins: [MapFencePin], selectedId: Int?,
                       onTap: @escaping (Int) -> Void) -> AnyView
    func sosLocationCard(latitude: Double?, longitude: Double?) -> AnyView
    func placeCard(name: String, latitude: Double?, longitude: Double?, radiusMeters: Double?) -> AnyView
}

// MARK: - Null 兜底（契约 §3：NullMapViews 画占位）

@MainActor
public final class NullMapService: MapService {
    public init() {}

    public let isAvailable = false

    public func agreePrivacy() {}

    public func searchPOI(keyword: String, near: MapCoordinate?,
                          city: String?) async throws -> [MapPlace] {
        throw MapServiceError.unavailable
    }

    public func reGeocode(latitude: Double, longitude: Double) async throws -> MapReGeocode {
        throw MapServiceError.unavailable
    }

    public func venueCandidates(near latitude: Double, longitude: Double) async throws -> [TrackVenueCandidate] {
        throw MapServiceError.unavailable
    }
}

@MainActor
public final class NullMapViews: MapViews {
    public init() {}

    public func homeMiniMap(members: [MapMemberMarker],
                            onTapMember: @escaping (Int) -> Void) -> AnyView {
        AnyView(MapPlaceholderView(text: "地图服务未就绪"))
    }

    public func trackMap(segments: [MapTrackSegment], latest: MapCoordinate?,
                         camera: MapCameraRequest,
                         highlightedSegmentIndexes: Set<Int>? = nil) -> AnyView {
        // Null 兜底：占位视图不消费相机指令（按钮在页面侧保持可点，指令空转）
        AnyView(MapPlaceholderView(text: "地图服务未就绪"))
    }

    public func fenceMap(center: MapCoordinate, radiusMeters: Double, editable: Bool,
                         onCenterChanged: @escaping (MapCoordinate) -> Void) -> AnyView {
        AnyView(MapPlaceholderView(text: "地图服务未就绪"))
    }

    public func fenceOverview(pins: [MapFencePin], selectedId: Int?,
                              onTap: @escaping (Int) -> Void) -> AnyView {
        AnyView(MapPlaceholderView(text: "地图服务未就绪"))
    }

    public func sosLocationCard(latitude: Double?, longitude: Double?) -> AnyView {
        // 文案单一事实源（Task 44 6g-6）：GuardianCore.SOSCopy.noLocation
        AnyView(MapPlaceholderView(text: SOSCopy.noLocation))
    }

    public func placeCard(name: String, latitude: Double?, longitude: Double?,
                          radiusMeters: Double?) -> AnyView {
        AnyView(MapPlaceholderView(text: "「\(name)」位置待设置"))
    }
}

/// Null 占位视图（灰底圆角 + 文案；AMapUI 真实地图的门控期占位复用同一形态，
/// 故为 public——AMapViews/AMapMapView 跨包使用）。
/// 色值直书 hex：`GuardianTheme` 令牌在 GuardianKit，Capabilities 不能反向依赖（契约 §3）
public struct MapPlaceholderView: View {
    let text: String

    public init(text: String) {
        self.text = text
    }

    public var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 20)
                .fill(Color(hex: "EFEAFA"))      // 原型色，无对应令牌（令牌在 GuardianKit，不可反向依赖）
            Text(text)
                .font(.system(size: 13))
                .foregroundColor(Color(hex: "585268"))   // 原型色，无对应令牌
                .multilineTextAlignment(.center)
                .padding()
        }
    }
}
