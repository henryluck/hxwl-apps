import Foundation

// MARK: - 坐标点

/// 经纬度点（Foundation-only；GuardianCore 不依赖 CoreLocation）。
public struct GeoPoint: Equatable {
    public let latitude: Double
    public let longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }
}

// MARK: - WGS-84 ↔ GCJ-02（移植 $R/Packages/NavFieldKitCore/CoordinateTransform.swift，算法不改）

/// 中国大陆坐标系转换：WGS-84 ↔ GCJ-02（俗称「火星坐标」）。
///
/// 本 App 口径（spec §5.6）：系统定位得到的 WGS-84 先转换成 GCJ-02，再上报、存储、显示；
/// 围栏距离计算也在 GCJ-02 上进行。两者在大陆相差约 300~800 米。
/// 反解（GCJ-02 → WGS-84）用不动点迭代，5 次内收敛到亚米级。
/// 算法为业界公开的标准实现（Krasovsky 1940 椭球 + 偏移多项式）。纯函数，可单测。
public enum CoordinateTransform {

    /// Krasovsky 1940 长半轴（米）
    private static let kA = 6_378_245.0
    /// Krasovsky 1940 第一偏心率平方
    private static let kEE = 0.006_693_421_622_965_943

    /// 是否在大陆范围外（范围外不做偏移：港澳台/境外 WGS-84 与 GCJ-02 一致）
    public static func isOutOfChina(latitude: Double, longitude: Double) -> Bool {
        !(longitude > 73.66 && longitude < 135.05 && latitude > 3.86 && latitude < 53.55)
    }

    private static func transformLatitude(_ x: Double, _ y: Double) -> Double {
        var ret = -100.0 + 2.0 * x + 3.0 * y + 0.2 * y * y + 0.1 * x * y + 0.2 * sqrt(abs(x))
        ret += (20.0 * sin(6.0 * x * .pi) + 20.0 * sin(2.0 * x * .pi)) * 2.0 / 3.0
        ret += (20.0 * sin(y * .pi) + 40.0 * sin(y / 3.0 * .pi)) * 2.0 / 3.0
        ret += (160.0 * sin(y / 12.0 * .pi) + 320.0 * sin(y * .pi / 30.0)) * 2.0 / 3.0
        return ret
    }

    private static func transformLongitude(_ x: Double, _ y: Double) -> Double {
        var ret = 300.0 + x + 2.0 * y + 0.1 * x * x + 0.1 * x * y + 0.1 * sqrt(abs(x))
        ret += (20.0 * sin(6.0 * x * .pi) + 20.0 * sin(2.0 * x * .pi)) * 2.0 / 3.0
        ret += (20.0 * sin(x * .pi) + 40.0 * sin(x / 3.0 * .pi)) * 2.0 / 3.0
        ret += (150.0 * sin(x / 12.0 * .pi) + 300.0 * sin(x / 30.0 * .pi)) * 2.0 / 3.0
        return ret
    }

    /// WGS-84 → GCJ-02（上报、存储、显示前调用）
    public static func wgs84ToGcj02(latitude: Double, longitude: Double) -> (latitude: Double, longitude: Double) {
        if isOutOfChina(latitude: latitude, longitude: longitude) { return (latitude, longitude) }
        let dLat = transformLatitude(longitude - 105.0, latitude - 35.0)
        let dLon = transformLongitude(longitude - 105.0, latitude - 35.0)
        let radLat = latitude / 180.0 * .pi
        var magic = sin(radLat)
        magic = 1 - kEE * magic * magic
        let sqrtMagic = sqrt(magic)
        let dLatDeg = (dLat * 180.0) / ((kA * (1 - kEE)) / (magic * sqrtMagic) * .pi)
        let dLonDeg = (dLon * 180.0) / (kA / sqrtMagic * cos(radLat) * .pi)
        return (latitude + dLatDeg, longitude + dLonDeg)
    }

    /// GCJ-02 → WGS-84。解析式反解不存在，用不动点迭代：每次用「当前估计 → GCJ 的偏移量」回补，
    /// 5 次内收敛到亚米级。
    public static func gcj02ToWgs84(latitude: Double, longitude: Double) -> (latitude: Double, longitude: Double) {
        if isOutOfChina(latitude: latitude, longitude: longitude) { return (latitude, longitude) }
        var lat = latitude
        var lon = longitude
        for _ in 0..<5 {
            let forward = wgs84ToGcj02(latitude: lat, longitude: lon)
            lat += latitude - forward.latitude
            lon += longitude - forward.longitude
        }
        return (lat, lon)
    }

    /// GeoPoint 版本：WGS-84 → GCJ-02
    public static func wgs84ToGcj02(_ point: GeoPoint) -> GeoPoint {
        let converted = wgs84ToGcj02(latitude: point.latitude, longitude: point.longitude)
        return GeoPoint(latitude: converted.latitude, longitude: converted.longitude)
    }

    /// GeoPoint 版本：GCJ-02 → WGS-84
    public static func gcj02ToWgs84(_ point: GeoPoint) -> GeoPoint {
        let converted = gcj02ToWgs84(latitude: point.latitude, longitude: point.longitude)
        return GeoPoint(latitude: converted.latitude, longitude: converted.longitude)
    }
}

// MARK: - 距离计算

/// 球面距离（haversine，平均地球半径 6371008.8 米）；输入两点坐标系必须一致
/// （本 App 一律在 GCJ-02 上计算围栏距离，spec §5.6）。
public enum GeoMath {

    /// IUGG 平均地球半径（米）
    public static let earthRadiusMeters = 6_371_008.8

    /// 两点球面距离（米）
    public static func distanceMeters(a: GeoPoint, b: GeoPoint) -> Double {
        distanceMeters(aLat: a.latitude, aLng: a.longitude, bLat: b.latitude, bLng: b.longitude)
    }

    /// 两点球面距离（米；散参版本，便于与转换函数配对使用）
    public static func distanceMeters(aLat: Double, aLng: Double, bLat: Double, bLng: Double) -> Double {
        let lat1 = aLat / 180.0 * .pi
        let lat2 = bLat / 180.0 * .pi
        let dLat = (bLat - aLat) / 180.0 * .pi
        let dLng = (bLng - aLng) / 180.0 * .pi
        let h = sin(dLat / 2) * sin(dLat / 2)
            + cos(lat1) * cos(lat2) * sin(dLng / 2) * sin(dLng / 2)
        return 2 * earthRadiusMeters * asin(sqrt(h))
    }
}
