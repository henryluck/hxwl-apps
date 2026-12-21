import XCTest
@testable import GuardianCore

/// CoordinateTransform：WGS-84 ↔ GCJ-02（移植参考实现的护栏测试，Foundation-only 用 GeoMath 算距离）。
final class CoordinateTransformTests: XCTestCase {

    /// 大陆已知点：偏移必须落在真实量级 300–800 米（不同城市偏移不同，验证多项式生效）
    func testOffsetMagnitudeInMainland() {
        let samples: [(name: String, lat: Double, lon: Double)] = [
            ("北京", 39.9042, 116.4074),
            ("上海", 31.2304, 121.4737),
            ("杭州", 30.2741, 120.1551),
            ("广州", 23.1291, 113.2644),
            ("成都", 30.5728, 104.0668),
        ]
        for sample in samples {
            let gcj = CoordinateTransform.wgs84ToGcj02(latitude: sample.lat, longitude: sample.lon)
            let distance = GeoMath.distanceMeters(aLat: sample.lat, aLng: sample.lon,
                                                  bLat: gcj.latitude, bLng: gcj.longitude)
            XCTAssertGreaterThan(distance, 300, "\(sample.name) 偏移过小，转换没生效？")
            XCTAssertLessThan(distance, 800, "\(sample.name) 偏移过大，疑似重复偏移")
        }
    }

    /// 偏移不是常数：不同城市偏移向量不同（防止写死一个固定 delta）
    func testOffsetIsNotConstant() {
        let beijing = CoordinateTransform.wgs84ToGcj02(latitude: 39.9042, longitude: 116.4074)
        let guangzhou = CoordinateTransform.wgs84ToGcj02(latitude: 23.1291, longitude: 113.2644)
        let dLatBeijing = beijing.latitude - 39.9042
        let dLatGuangzhou = guangzhou.latitude - 23.1291
        XCTAssertNotEqual(dLatBeijing, dLatGuangzhou, accuracy: 1e-9)
    }

    /// 往返误差 < 1 米：GCJ → WGS → GCJ
    func testRoundTripFromGcj() {
        let samples: [(Double, Double)] = [
            (39.91005, 116.39742),   // 天安门附近（GCJ-02）
            (31.23500, 121.48000),
            (23.13000, 113.27000),
        ]
        for (lat, lon) in samples {
            let wgs = CoordinateTransform.gcj02ToWgs84(latitude: lat, longitude: lon)
            let back = CoordinateTransform.wgs84ToGcj02(latitude: wgs.latitude, longitude: wgs.longitude)
            let error = GeoMath.distanceMeters(aLat: lat, aLng: lon, bLat: back.latitude, bLng: back.longitude)
            XCTAssertLessThan(error, 1, "往返误差 \(error)m 过大")
        }
    }

    /// 往返另一个方向：WGS → GCJ → WGS
    func testRoundTripFromWgs() {
        let wgs = GeoPoint(latitude: 30.2741, longitude: 120.1551)
        let gcj = CoordinateTransform.wgs84ToGcj02(wgs)
        let back = CoordinateTransform.gcj02ToWgs84(gcj)
        XCTAssertLessThan(GeoMath.distanceMeters(a: wgs, b: back), 1)
    }

    /// 境外点不做偏移，原样返回（东京 / 纽约 / 伦敦）
    func testOutOfChinaUnchanged() {
        let samples: [(Double, Double)] = [
            (35.6762, 139.6503),   // 东京
            (40.7128, -74.0060),   // 纽约
            (51.5074, -0.1278),    // 伦敦
        ]
        for (lat, lon) in samples {
            let gcj = CoordinateTransform.wgs84ToGcj02(latitude: lat, longitude: lon)
            XCTAssertEqual(gcj.latitude, lat, accuracy: 1e-12)
            XCTAssertEqual(gcj.longitude, lon, accuracy: 1e-12)
            let wgs = CoordinateTransform.gcj02ToWgs84(latitude: lat, longitude: lon)
            XCTAssertEqual(wgs.latitude, lat, accuracy: 1e-12)
            XCTAssertEqual(wgs.longitude, lon, accuracy: 1e-12)
        }
    }

    /// 大陆范围判定边界（经纬度框）
    func testOutOfChinaBoundary() {
        XCTAssertFalse(CoordinateTransform.isOutOfChina(latitude: 39.9042, longitude: 116.4074))
        XCTAssertTrue(CoordinateTransform.isOutOfChina(latitude: 60.0, longitude: 116.4074))   // 纬度越上界
        XCTAssertTrue(CoordinateTransform.isOutOfChina(latitude: 39.9042, longitude: 140.0))   // 经度越上界
        XCTAssertTrue(CoordinateTransform.isOutOfChina(latitude: 0.0, longitude: 0.0))
    }

    /// 幂等性：同一输入重复调用结果完全一致（无隐藏状态）
    func testDeterministic() {
        let a = CoordinateTransform.wgs84ToGcj02(latitude: 39.9042, longitude: 116.4074)
        let b = CoordinateTransform.wgs84ToGcj02(latitude: 39.9042, longitude: 116.4074)
        XCTAssertEqual(a.latitude, b.latitude)
        XCTAssertEqual(a.longitude, b.longitude)
    }

    /// GeoPoint 封装与散参版本结果一致
    func testGeoPointWrapperMatchesScalarVersion() {
        let point = GeoPoint(latitude: 31.2304, longitude: 121.4737)
        let wrapped = CoordinateTransform.wgs84ToGcj02(point)
        let scalar = CoordinateTransform.wgs84ToGcj02(latitude: point.latitude, longitude: point.longitude)
        XCTAssertEqual(wrapped, GeoPoint(latitude: scalar.latitude, longitude: scalar.longitude))
        let wrappedBack = CoordinateTransform.gcj02ToWgs84(wrapped)
        let scalarBack = CoordinateTransform.gcj02ToWgs84(latitude: scalar.latitude, longitude: scalar.longitude)
        XCTAssertEqual(wrappedBack, GeoPoint(latitude: scalarBack.latitude, longitude: scalarBack.longitude))
    }

    // MARK: GeoMath

    func testDistanceZeroForSamePoint() {
        let point = GeoPoint(latitude: 39.9042, longitude: 116.4074)
        XCTAssertEqual(GeoMath.distanceMeters(a: point, b: point), 0, accuracy: 1e-9)
    }

    func testDistanceOneDegreeLatitude() {
        // 纬度 1 度 ≈ 111.195 km（R=6371008.8）
        let distance = GeoMath.distanceMeters(aLat: 39.0, aLng: 116.0, bLat: 40.0, bLng: 116.0)
        XCTAssertEqual(distance, 111_194.9, accuracy: 100)
    }

    func testDistanceKnownShortDistance() {
        // 纬度方向约 1 km（0.009 度 ≈ 1000.8 米，同一经线）
        let distance = GeoMath.distanceMeters(aLat: 39.0, aLng: 116.0, bLat: 39.009, bLng: 116.0)
        XCTAssertEqual(distance, 1_000.8, accuracy: 5)
    }

    func testDistanceIsSymmetric() {
        let a = GeoPoint(latitude: 30.2741, longitude: 120.1551)
        let b = GeoPoint(latitude: 31.2304, longitude: 121.4737)
        XCTAssertEqual(GeoMath.distanceMeters(a: a, b: b), GeoMath.distanceMeters(a: b, b: a), accuracy: 1e-9)
    }
}
