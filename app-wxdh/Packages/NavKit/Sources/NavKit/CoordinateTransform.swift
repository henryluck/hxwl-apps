import Foundation

/// 中国大陆坐标系转换：WGS-84 ↔ GCJ-02（俗称「火星坐标」）。
///
/// ## 为什么必须有这一层
///
/// 这是本工程最容易静默出错的一处**跨系统边界**：
/// - `CLLocationManager`（本 App 的 `SensorEngine`）在大陆返回的是 **WGS-84**（GPS 原始大地坐标）；
/// - 高德 SDK（`MAMapView` / `AMapNaviDriveManager` / `AMapSearchAPI`）全线使用 **GCJ-02**。
///
/// 两者在大陆相差 **约 300~800m**（随位置变化，不是常量偏移）。把 WGS-84 直接喂给高德，
/// 表现为「地图把我定位到一公里外」「路线画在隔壁街道」「蓝色定位点与路线起点对不上」——
/// 用户 2026-09-21 反馈的「定位错误，实际上我是在框选的位置，结果给我定位到距离一公里的地方」
/// 即此症状。
///
/// ## 约定（改动前先读）
///
/// - **App 侧（`PoiSuggestion` / `SensorEngine.coordinate` / `FieldCenter` / 天气 / 高程）一律 WGS-84**；
/// - **`AMapProvider` 内部（送进高德、以及高德回调里的坐标）一律 GCJ-02**；
/// - 转换只在 `AMapProvider` 的边界做：**入参转 GCJ-02，回调结果转回 WGS-84**。
/// - 反解（GCJ-02 → WGS-84）用迭代逼近，误差 < 1e-6 度（约 0.1m），足够导航精度。
///
/// 算法为业界公开的标准实现（Krasovsky 1940 椭球 + 偏移多项式）。纯函数，可单测。

/// Krasovsky 1940 长半轴（米）
private let kA = 6_378_245.0
/// Krasovsky 1940 第一偏心率平方
private let kEE = 0.006_693_421_622_965_943

/// 是否在大陆范围外（范围外不做偏移：港澳台/境外用 WGS-84 与 GCJ-02 一致）
public func isOutOfChina(latitude: Double, longitude: Double) -> Bool {
    !(longitude > 73.66 && longitude < 135.05 && latitude > 3.86 && latitude < 53.55)
}

private func transformLatitude(_ x: Double, _ y: Double) -> Double {
    var ret = -100.0 + 2.0 * x + 3.0 * y + 0.2 * y * y + 0.1 * x * y + 0.2 * sqrt(abs(x))
    ret += (20.0 * sin(6.0 * x * .pi) + 20.0 * sin(2.0 * x * .pi)) * 2.0 / 3.0
    ret += (20.0 * sin(y * .pi) + 40.0 * sin(y / 3.0 * .pi)) * 2.0 / 3.0
    ret += (160.0 * sin(y / 12.0 * .pi) + 320.0 * sin(y * .pi / 30.0)) * 2.0 / 3.0
    return ret
}

private func transformLongitude(_ x: Double, _ y: Double) -> Double {
    var ret = 300.0 + x + 2.0 * y + 0.1 * x * x + 0.1 * x * y + 0.1 * sqrt(abs(x))
    ret += (20.0 * sin(6.0 * x * .pi) + 20.0 * sin(2.0 * x * .pi)) * 2.0 / 3.0
    ret += (20.0 * sin(x * .pi) + 40.0 * sin(x / 3.0 * .pi)) * 2.0 / 3.0
    ret += (150.0 * sin(x / 12.0 * .pi) + 300.0 * sin(x / 30.0 * .pi)) * 2.0 / 3.0
    return ret
}

/// WGS-84 → GCJ-02（送进高德前调用）
public func wgs84ToGcj02(latitude: Double, longitude: Double) -> (latitude: Double, longitude: Double) {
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

/// GCJ-02 → WGS-84（高德回调结果转回 App 坐标系时调用）。
/// 解析式反解不存在，用不动点迭代：每次用「当前估计 → GCJ 的偏移量」回补，5 次内收敛到亚米级。
public func gcj02ToWgs84(latitude: Double, longitude: Double) -> (latitude: Double, longitude: Double) {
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
