import AMapKit
import Capabilities
import CoreKit
import GuardianCore
import CoreLocation
import Foundation

// MARK: - 高德隐私合规与首启队列门控（模块内共享；契约 §4「隐私合规调用先于 SDK 初始化」）
//
// 与参考工程的顺序差异（有意为之）：参考 ensureInitialized（:378-390）先设 AMapServices
// key 再调隐私同意；spec §5.6 明确「隐私合规调用在初始化 SDK 之前完成」，故本模块
// 先 perform()（updatePrivacyShow/Agree）再 configureIfNeeded（enableHTTPS + apiKey）。

/// 隐私与 SDK 配置的可变态全部收敛主 actor（调用方：AMapMapService、AMapViews 门控
/// 视图、Coordinator.apply，均在主 actor；同 AMapMapService 的隔离口径）。
@MainActor
enum AMapPrivacy {
    /// 隐私是否已同意（幂等置位；唯一写入点 perform()）
    static var agreed = false
    /// SDK（AMapServices）是否已配置 key
    static var configured = false

    /// 当前定位授权是否已落定为允许（notDetermined / denied / restricted 都不算）。
    /// showsUserLocation 只在已获授权后开启——避免 SDK 自行弹系统授权框（spec §5.6）
    static var isLocationAuthorized: Bool {
        let status = CLLocationManager().authorizationStatus
        return status == .authorizedAlways || status == .authorizedWhenInUse
    }

    /// 地图与搜索各自一次隐私同意（幂等；参考 agreeSDKPrivacy/`agreePrivacyEarly` :392-403）
    static func perform() {
        guard !agreed else { return }
        MAMapView.updatePrivacyShow(.didShow, privacyInfo: .didContain)
        MAMapView.updatePrivacyAgree(.didAgree)
        AMapSearchAPI.updatePrivacyShow(.didShow, privacyInfo: .didContain)
        AMapSearchAPI.updatePrivacyAgree(.didAgree)
        agreed = true
    }

    /// SDK 配置：必须在隐私同意之后（spec §5.6）；key 为空不配置（isAvailable=false 口径）
    static func configureIfNeeded(key: String) {
        guard agreed, !configured, !key.isEmpty else { return }
        let services = AMapServices.shared()
        services?.enableHTTPS = true
        services?.apiKey = key
        configured = true
    }
}

// MARK: - MapService 高德实现（POI 关键字搜索 + 逆地理编码）

/// 主 actor 隔离（线程安全具名检查项）：两个 continuation 槽同时被检索发起方（非隔离
/// async 调用方在并发执行器上跑）与 SDK 回调（主线程）读写，全部收敛到 @MainActor——
/// 同 R-iOS-30 对 EntitlementReading 的处理，不用 @unchecked / 裸锁绕过。
@MainActor
public final class AMapMapService: NSObject, MapService {
    private let key: String
    /// 惰性创建（参考：AMapSearchAPI 惰性建 :493-494 等 6 处的同一口径）
    private var searchAPI: AMapSearchAPI?
    /// 单槽 continuation：新请求顶掉未完成的旧请求（参考 poiContinuation 同款）
    private var poiContinuation: CheckedContinuation<[MapPlace], Error>?
    private var reGeocodeContinuation: CheckedContinuation<MapReGeocode, Error>?
    /// 在途请求对象（M1 回调身份校验用）：被顶掉的旧请求响应仍会到达，凭对象身份
    /// 区分新旧，旧响应不落到新等待者（Task 36 输入即搜会连发请求，两轮检索交错更多）
    private var activePOIRequest: AMapPOISearchBaseRequest?
    private var activeReGeocodeRequest: AMapReGeocodeSearchRequest?
    /// 周边场所检索槽（V4.12.6 今日行程补名）：与关键字搜索分槽——补名是页面后台异步发起，
    /// 会与用户在地点编辑页的关键字搜索并发，共用一个槽会互相顶掉
    private var aroundContinuation: CheckedContinuation<[TrackVenueCandidate], Error>?
    private var activeAroundRequest: AMapPOIAroundSearchRequest?

    public init(key: String) {
        self.key = key
        super.init()
    }

    /// key 已配置且隐私已同意（Null 恒 false）——协议注释逐字（M4）。
    /// `configured` 以 `agreed` 为前置（configureIfNeeded 的 guard），故二者只读一个即可。
    public var isAvailable: Bool {
        !key.isEmpty && AMapPrivacy.configured
    }

    /// 隐私同意（壳层在首启队列放行时调用；幂等）
    public func agreePrivacy() {
        AMapPrivacy.perform()
        AMapPrivacy.configureIfNeeded(key: key)
    }

    /// 检索入口守卫：未同意隐私时如实报「地图服务未就绪」——绝不在这里偷偷执行隐私同意
    ///（SDK 收到同意会自行拉起定位授权框，抢跑权限顺序，参考 AMapProvider :30-41 注释）
    private func ensureReady() -> Bool {
        guard AMapPrivacy.agreed, AMapPrivacy.configured else { return false }
        if searchAPI == nil {
            searchAPI = AMapSearchAPI()
            searchAPI?.delegate = self
        }
        return true
    }

    // MARK: POI 关键字搜索（两轮：本城 cityLimit → 全国，合并强匹配优先）

    public func searchPOI(keyword: String, near: MapCoordinate?,
                          city: String?) async throws -> [MapPlace] {
        guard ensureReady() else { throw MapServiceError.unavailable }
        var local: [MapPlace] = []
        if let city, !city.isEmpty {
            local = try await keywordSearch(keyword: keyword, near: near, city: city, cityLimit: true)
        }
        let nationwide = try await keywordSearch(keyword: keyword, near: near,
                                                 city: Self.nationwideCity, cityLimit: false)
        return Self.rank(keyword: keyword, local: local, nationwide: nationwide)
    }

    /// 全国检索的 `city` 取值（参考 nationwideCity 同值）
    private static let nationwideCity = "全国"
    /// 单页条数（= request.offset），也是返回上限
    private static let pageSize = 20

    /// 单轮关键词检索（ObjC 委托回调 → async；坐标偏好 near 为 GCJ-02，直接透传）
    private func keywordSearch(keyword: String, near: MapCoordinate?, city: String,
                               cityLimit: Bool) async throws -> [MapPlace] {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<[MapPlace], Error>) in
            if let old = poiContinuation {
                poiContinuation = nil
                old.resume(returning: [])   // 并发防抖：旧请求按被替代如实终止（参考同款）
            }
            poiContinuation = continuation
            let request = AMapPOIKeywordsSearchRequest()
            request.keywords = keyword
            request.city = city
            request.cityLimit = cityLimit
            request.offset = Self.pageSize
            if let near {
                request.location = AMapGeoPoint.location(withLatitude: CGFloat(near.latitude),
                                                         longitude: CGFloat(near.longitude))
            }
            // M1：登记活跃请求对象，成功/失败回调按身份匹配（旧请求的迟到响应被忽略）
            activePOIRequest = request
            searchAPI?.aMapPOIKeywordsSearch(request)
        }
    }

    /// 合并排序（参考 rank 的分档保序口径；不用 sort——Swift sort 不稳定会打乱高德相关度）：
    /// ① 完全同名（关键词 ≥3 字才认强匹配，2 字半截词会把杂项同名 POI 顶到前面）；
    /// ② 以关键词开头；③ 本城其余；④ 全国其余。uid 去重，本城优先保留。
    static func rank(keyword: String, local: [MapPlace],
                     nationwide: [MapPlace]) -> [MapPlace] {
        var seen = Set<String>()
        var localUnique: [MapPlace] = []
        for place in local where seen.insert(place.id).inserted {
            localUnique.append(place)
        }
        var otherUnique: [MapPlace] = []
        for place in nationwide where seen.insert(place.id).inserted {
            otherUnique.append(place)
        }
        let wanted = keyword.trimmingCharacters(in: .whitespaces)
        let strongEligible = wanted.count >= 3
        func strength(_ place: MapPlace) -> Int {
            guard strongEligible else { return 0 }
            if place.name == wanted { return 2 }
            if place.name.hasPrefix(wanted) { return 1 }
            return 0
        }
        var exact: [MapPlace] = []
        var prefix: [MapPlace] = []
        var restLocal: [MapPlace] = []
        var restOther: [MapPlace] = []
        for place in localUnique {
            switch strength(place) {
            case 2: exact.append(place)
            case 1: prefix.append(place)
            default: restLocal.append(place)
            }
        }
        for place in otherUnique {
            switch strength(place) {
            case 2: exact.append(place)
            case 1: prefix.append(place)
            default: restOther.append(place)
            }
        }
        return Array((exact + prefix + restLocal + restOther).prefix(pageSize))
    }

    // MARK: 周边场所检索（V4.12.6 今日行程：无名停留 → 可信场所候选；裁决在 GuardianCore）

    public func venueCandidates(near latitude: Double, longitude: Double) async throws -> [TrackVenueCandidate] {
        guard ensureReady() else { throw MapServiceError.unavailable }
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<[TrackVenueCandidate], Error>) in
            if let old = aroundContinuation {
                aroundContinuation = nil
                old.resume(returning: [])   // 同槽并发防抖：旧请求按被替代如实结束
            }
            aroundContinuation = continuation
            let request = AMapPOIAroundSearchRequest()
            request.location = AMapGeoPoint.location(withLatitude: CGFloat(latitude), longitude: CGFloat(longitude))
            request.radius = TrackVenueResolver.searchRadiusM
            // types 必须显式传：周边检索 types 为空时高德默认只搜餐饮 / 生活服务 / 商务住宅，公园不返回
            request.types = TrackVenueResolver.searchTypes
            request.sortrule = 0   // 按距离排序（AMapPOISearchSortRuleDistance = 0）
            request.offset = 10
            request.page = 1
            activeAroundRequest = request
            searchAPI?.aMapPOIAroundSearch(request)
        }
    }

    // MARK: 逆地理编码（GCJ-02 → 结构化地址；地点编辑页自动填地址用，spec §5.6）

    public func reGeocode(latitude: Double, longitude: Double) async throws -> MapReGeocode {
        guard ensureReady() else { throw MapServiceError.unavailable }
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<MapReGeocode, Error>) in
            if let old = reGeocodeContinuation {
                reGeocodeContinuation = nil
                old.resume(throwing: MapServiceError.unavailable)
            }
            reGeocodeContinuation = continuation
            let request = AMapReGeocodeSearchRequest()
            request.requireExtension = false
            request.radius = 1_000
            // 坐标口径：入参已是 GCJ-02（调用方转好），AMapUI 不再转（spec §5.6）
            request.location = AMapGeoPoint.location(withLatitude: CGFloat(latitude),
                                                     longitude: CGFloat(longitude))
            // M1：登记活跃请求对象（同 POI）
            activeReGeocodeRequest = request
            // 注意 SDK 方法名拼写：ObjC 选择器 AMapReGoecodeSearch（官方头文件如此，非笔误），
            // Swift 导入名首字母小写为 aMapReGoecodeSearch（build 报错口径）
            searchAPI?.aMapReGoecodeSearch(request)
        }
    }
}

// MARK: - AMapSearchDelegate（回调 → continuation 收口）

/// @preconcurrency：ObjC 协议无标注导入（nonisolated 要求），而本类收敛 @MainActor——
/// 委托回调实际都在主线程（SDK 契约），允许隔离见证满足该要求（否则报「conformance
/// crosses into main actor-isolated code」警告，Swift 6 是错误）。
extension AMapMapService: @preconcurrency AMapSearchDelegate {
    public func onPOISearchDone(_ request: AMapPOISearchBaseRequest,
                                response: AMapPOISearchResponse) {
        // 周边场所检索（V4.12.6）：同一通用回调，按请求类型分流到独立槽；只做字段映射，
        // 不在这里裁决——距离 / 类型 / 附属设施复核统一在 GuardianCore.TrackVenueResolver
        if let around = request as? AMapPOIAroundSearchRequest {
            guard around === activeAroundRequest, let continuation = aroundContinuation else { return }
            aroundContinuation = nil
            activeAroundRequest = nil
            var out: [TrackVenueCandidate] = []
            for poi in response.pois ?? [] {
                let name = poi.name ?? ""
                let typecode = poi.typecode ?? ""
                guard !name.isEmpty, !typecode.isEmpty else { continue }
                out.append(TrackVenueCandidate(id: poi.uid ?? "", name: name,
                                               typecode: typecode, distance: Double(poi.distance)))
            }
            continuation.resume(returning: out)
            return
        }
        // M1：只认当前活跃请求——被顶掉的旧请求响应按身份忽略（新请求顶掉旧请求时
        // 旧 continuation 已以 [] 结束，这里的迟到响应不能再落到新等待者）
        guard request === activePOIRequest, let continuation = poiContinuation else { return }
        poiContinuation = nil
        activePOIRequest = nil
        var places: [MapPlace] = []
        for poi in response.pois ?? [] {
            // M7：无坐标的 POI 直接跳过——兜底 (0,0) 会把结果钉到几内亚湾
            guard let location = poi.location else { continue }
            let id = poi.uid ?? UUID().uuidString
            // 坐标口径：高德回调已是 GCJ-02，直接透传（本产品全链路 GCJ-02，spec §5.6）
            places.append(MapPlace(
                id: id,
                name: poi.name ?? "",
                address: poi.address ?? "",
                latitude: Double(location.latitude),
                longitude: Double(location.longitude)))
        }
        continuation.resume(returning: places)
    }

    public func onReGeocodeSearchDone(_ request: AMapReGeocodeSearchRequest,
                                      response: AMapReGeocodeSearchResponse) {
        // M1：身份校验同 POI
        guard request === activeReGeocodeRequest,
              let continuation = reGeocodeContinuation else { return }
        reGeocodeContinuation = nil
        activeReGeocodeRequest = nil
        guard let regeocode = response.regeocode else {
            continuation.resume(throwing: MapServiceError.unavailable)
            return
        }
        let component = regeocode.addressComponent
        continuation.resume(returning: MapReGeocode(
            formattedAddress: regeocode.formattedAddress ?? "",
            province: component?.province ?? "",
            city: component?.city ?? "",
            district: component?.district ?? ""))
    }

    public func aMapSearchRequest(_ request: Any!, didFailWithError error: Error!) {
        // POI 与逆地理共用同一个 AMapSearchAPI；失败回调带原请求对象 → 按对象身份只收口
        // 匹配的那一个槽，另一个在途槽不受牵连。收口语义不变：POI 以 [] 结束、逆地理抛
        // unavailable，不留永久挂起。
        var matched = false
        if request == nil {
            // N2 兜底：SDK 契约保证带请求对象，但万一传 nil（无身份可匹配）→ 收口全部
            // 在途槽，绝不因契约外输入挂起调用方
            if let continuation = aroundContinuation {
                aroundContinuation = nil
                activeAroundRequest = nil
                continuation.resume(returning: [])
                matched = true
            }
            if let continuation = reGeocodeContinuation {
                reGeocodeContinuation = nil
                activeReGeocodeRequest = nil
                continuation.resume(throwing: MapServiceError.unavailable)
                matched = true
            }
            if let continuation = poiContinuation {
                poiContinuation = nil
                activePOIRequest = nil
                continuation.resume(returning: [])
                matched = true
            }
        }
        if let sent = request as? AMapReGeocodeSearchRequest, sent === activeReGeocodeRequest {
            activeReGeocodeRequest = nil
            if let continuation = reGeocodeContinuation {
                reGeocodeContinuation = nil
                continuation.resume(throwing: MapServiceError.unavailable)
                matched = true
            }
        }
        if let sent = request as? AMapPOIKeywordsSearchRequest, sent === activePOIRequest {
            activePOIRequest = nil
            if let continuation = poiContinuation {
                poiContinuation = nil
                continuation.resume(returning: [])
                matched = true
            }
        }
        if let sent = request as? AMapPOIAroundSearchRequest, sent === activeAroundRequest {
            activeAroundRequest = nil
            if let continuation = aroundContinuation {
                aroundContinuation = nil
                continuation.resume(returning: [])
                matched = true
            }
        }
        if !matched {
            // 非 nil 且不匹配 = 迟到失败（槽已被顶掉/收口），保持忽略以防迟到污染
            Log.warn("[AMap] 检索失败（无匹配在途请求，忽略）: \(error.localizedDescription)")
        }
    }
}
