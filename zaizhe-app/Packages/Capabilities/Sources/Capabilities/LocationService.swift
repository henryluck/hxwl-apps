import Combine
import CoreKit
import CoreLocation
import CoreMotion
import Foundation
import GuardianCore
import Network
import UIKit

// MARK: - 位置上报与围栏监控（Task 37；spec §5.6）
//
// 职责（契约 §4：LocationService 归 Capabilities，纯判定在 GuardianCore）：
//   - CLLocationManager：desiredAccuracy 10 米（kCLLocationAccuracyNearestTenMeters）、
//     distanceFilter 25、allowsBackgroundLocationUpdates（plist 声明 location 才开，缺声明 set 会抛
//     ObjC 异常——CLLocationManager.h 契约）、pausesLocationUpdatesAutomatically = false、
//     showsBackgroundLocationIndicator = true（后台定位指示条）；同时开重大位置变化监听
//     startMonitoringSignificantLocationChanges（被系统杀掉后可重新拉起）；
//   - WGS-84 → GCJ-02（CoordinateTransform）经 LocationCadence 裁决后入 PointQueue；
//   - 攒批上传 location/report（BatchPlanner 切 ≤500；失败回队尾，网络恢复补发）；
//   - 快照 places → CLCircularRegion（进出边界立即 reportFixNow，判定以服务端为准；
//     即时样本只过 isValidSample、不受节奏门槛约束，R-rt-13）；
//   - 心跳：Timer 每 5 分钟 stop→requestLocation 取一个静止样本（仍走完整节奏裁决）；
//     成功（handleLocations）与失败（didFailWithError）两条回调都恢复 startUpdatingLocation，
//     且恢复语句先于「样本是否入队」的分支（I-1：样本被裁决丢弃时也要恢复），回调先判
//     isRunning——服务在 requestLocation 在途期间被 stop() 不得复活采样（stop() 同时复位 pendingFix）；
//   - 被定位唤醒（didUpdateLocations 在后台）时用 UIApplication.beginBackgroundTask 包住上传。
// 线程约定：主线程创建与 start/stop（CLLocationManager 按创建线程回调）；上传在 Task 里跑。
@MainActor
public final class LocationService: NSObject, ObservableObject {

    /// 队列目录名（Application Support 下）
    public static let queueDirectoryName = "pending-points"

    @Published public private(set) var isRunning = false
    @Published public private(set) var authorizationStatus: LocationAuthStatus = .notDetermined
    @Published public private(set) var pendingPointCount = 0
    /// 最新一次有效定位（GCJ-02；Task 41 的 SOS `sosLocation` 闭包数据源）
    public private(set) var latestFix: (lat: Double, lng: Double, acc: Double, ts: Millis)?

    private let api: EncryptedAPIClient
    private let session: SessionStore
    private let manager = CLLocationManager()
    /// 运动证据（V4.12.3）：系统活动识别，给每个定位点贴 moving / quiet 标签
    private let motionManager = CMMotionActivityManager()
    /// 最近 60 秒的活动采样环（裁决时取离定位时刻最近且 ≥ medium 的一条）
    private var recentActivities: [MotionEvidence.ActivitySample] = []
    private let queue: PointQueue
    /// 网络恢复监听（自建实例，不复用 NetworkMonitor.shared.onPathSatisfied——单闭包槽位
    /// 已被 AppContainer.boot() 占用，裁定 ③）。NWPathMonitor cancel 后不可复用，stop() 时
    /// 停掉、startIfParent() 时新建（简报纪律：stop() 失效 Timer、结束监控、停 NWPathMonitor）。
    private var pathMonitor: NWPathMonitor?
    private var heartbeatTimer: Timer?
    /// 上个已入队的点（LocationCadence 的 previous）
    private var lastEnqueued: TrackPoint?
    /// requestLocation 在途标记（心跳与围栏即时样本共用一条通道；回调后恢复 startUpdatingLocation）。
    /// .heartbeat = 心跳 tick 的样本（仍走完整节奏裁决）；.fence = 围栏进出的即时样本
    /// （R-rt-13：只过 isValidSample，不受 25 米 / 5 分钟门槛约束）。
    private enum PendingFixKind { case heartbeat, fence }
    private var pendingFix: PendingFixKind?
    private var backgroundTaskID: UIBackgroundTaskIdentifier = .invalid
    private var isUploading = false
    /// 回前台补发监听（didBecomeActive；deinit 移除）
    private var foregroundObserver: NSObjectProtocol?
    /// --ui-test 下不启动采样（不触发系统授权框），其余照常（判据单一源：UITestMode，Task 44 6g-2）
    private let uiTestActive: Bool

    /// - Parameters:
    ///   - queueDirectory: 点位队列目录；默认 Application Support/pending-points。
    ///     宿主测试注入临时目录（M-9：不写真实 Application Support）。
    public init(api: EncryptedAPIClient, session: SessionStore, queueDirectory: URL? = nil) {
        self.api = api
        self.session = session
        self.uiTestActive = UITestMode.isActive
        let directory = queueDirectory
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent(Self.queueDirectoryName)
        var stored: PointQueue?
        do {
            stored = try PointQueue(directory: directory)
        } catch {
            Log.warn("[Location] 队列初始化失败（按内存空队列运行）: \(error.localizedDescription)")
        }
        // PointQueue 初始化失败极端路径：目录不可写时退化为可写临时目录（仍可上报，不持久化）
        let fallback = (try? PointQueue(directory: FileManager.default.temporaryDirectory
            .appendingPathComponent(Self.queueDirectoryName)))!
        self.queue = stored ?? fallback
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters   // 精度 10 米（spec §5.6）
        manager.distanceFilter = 25                                     // 距离过滤 25 米
        pendingPointCount = queue.count
        PointQueue.onCorruptedFile = { message in
            Log.warn("[Location] \(message)")
        }
        startPathMonitor()
        // 回前台补发积压（flushQueue 三处触发点之一：回前台 / 网络恢复 / 新点落队；
        // isUploading 重入闸保证并发安全）。挂 NotificationCenter 不依赖壳层接线。
        foregroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                // 回前台：系统设置里可能改了定位权限 → 重新读取并同步服务端开关状态
                self?.startIfParent()
                await self?.flushQueue()
            }
        }
        refreshAuthorizationStatus()
    }

    deinit {
        if let foregroundObserver {
            NotificationCenter.default.removeObserver(foregroundObserver)
        }
        pathMonitor?.cancel()
    }

    // MARK: 网络恢复补发（自建 NWPathMonitor；裁定 ③）

    /// 会话未决期间也保持监听（上一会话的积压点在网络恢复时即可补发）；
    /// stop() 停监听，startIfParent() 重建。NWPathMonitor 一次性，cancel 后不可复用。
    private func startPathMonitor() {
        guard pathMonitor == nil else { return }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            if path.status == .satisfied {
                Task { @MainActor in await self.flushQueue() }   // 网络恢复补发（spec §5.6）
            }
        }
        monitor.start(queue: DispatchQueue(label: "zaizhe.location.path"))
        pathMonitor = monitor
    }

    private func stopPathMonitor() {
        pathMonitor?.cancel()
        pathMonitor = nil
    }

    // MARK: 授权状态

    /// 读取并发布系统授权状态。同值不回写（@Published 同值赋值也发射——
    /// 编排器订阅回写的同步反馈环在源头断开；Task 37 第二轮小修的
    /// `.removeDuplicates()` 作为订阅侧第二道保险保留）。
    @discardableResult
    public func refreshAuthorizationStatus() -> LocationAuthStatus {
        let status: LocationAuthStatus
        switch manager.authorizationStatus {
        case .notDetermined: status = .notDetermined
        case .authorizedWhenInUse: status = .whenInUse
        case .authorizedAlways: status = .always
        case .denied: status = .denied
        case .restricted: status = .restricted
        @unknown default: status = .denied
        }
        guard authorizationStatus != status else { return status }
        authorizationStatus = status
        return status
    }

    private var isAuthorized: Bool {
        authorizationStatus == .whenInUse || authorizationStatus == .always
    }

    // MARK: 启停

    /// 父母身份 ∧ 已授权 → 开采样 + 围栏监控 + 心跳；否则停（session.state 变化时由 coordinator 调）。
    public func startIfParent() {
        refreshAuthorizationStatus()
        let role = FamilyRole(rawValue: session.snapshot?.family.myRole ?? "")
        guard role == .parent else {
            stop()
            return
        }
        // 表 row 60：定位权限关/开即时上报服务端——关闭后子女端 latest=nil，
        // 地图卡立刻变「暂时无法获取位置」提示（此前服务端仍返回旧位置，子女端无提醒）
        reportLocationStatus(enabled: isAuthorized)
        guard isAuthorized, !uiTestActive else {
            stop()
            return
        }
        guard !isRunning else { return }
        isRunning = true
        startPathMonitor()   // stop() 停掉的监听在这里重建（NWPathMonitor 一次性）
        // 允许后台更新：plist 声明 location 模式才 set（缺声明抛 ObjC 异常，防御口径同参考工程）
        let modes = Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String] ?? []
        if modes.contains("location") {
            manager.allowsBackgroundLocationUpdates = true
            manager.pausesLocationUpdatesAutomatically = false   // 不自动暂停（spec §5.6）
            manager.showsBackgroundLocationIndicator = true      // 后台定位指示条
        }
        manager.startUpdatingLocation()
        manager.startMonitoringSignificantLocationChanges()      // 被杀后重新拉起
        registerFenceRegions()
        startHeartbeat()
        startMotionActivity()
        // 启动即补发历史积压
        Task { await flushQueue() }
    }

    /// 最近一次已成功上报的定位开关（去重：只在值变化 / 首次时发请求）
    private var lastReportedEnabled: Bool?

    /// 上报系统定位开关（表 row 60）：只在值变化时发送；失败清去重标记，下次触发点重试。
    private func reportLocationStatus(enabled: Bool) {
        guard !uiTestActive else { return }
        guard lastReportedEnabled != enabled else { return }
        lastReportedEnabled = enabled
        Task { [weak self] in
            do {
                _ = try await self?.api.post(APIEndpoint.locationStatus,
                                             body: LocationStatusRequest(enabled: enabled),
                                             as: LocationStatusResult.self)
            } catch {
                // 失败：清去重标记，下次 startIfParent（回前台 / 授权变化 / 会话变化）重试
                await MainActor.run { self?.lastReportedEnabled = nil }
                Log.warn("[Location] 定位开关上报失败: \(error.localizedDescription)")
            }
        }
    }

    /// 停采样与围栏监控（登出/退家庭/非父母）。失效心跳 Timer、结束区域与重大位置变化
    /// 监控、停 NWPathMonitor、停活动识别；在途 requestLocation 的迟到回调先判 isRunning，不会复活采样。
    public func stop() {
        stopPathMonitor()
        guard isRunning else { return }
        isRunning = false
        pendingFix = nil   // 复位：stop 后迟到的 requestLocation 回调不算心跳/即时样本
        heartbeatTimer?.invalidate()
        heartbeatTimer = nil
        for region in manager.monitoredRegions {
            manager.stopMonitoring(for: region)
        }
        manager.stopMonitoringSignificantLocationChanges()
        manager.stopUpdatingLocation()
        stopMotionActivity()
    }

    // MARK: 运动证据（V4.12.3：CMMotionActivity 给定位点贴 moving / quiet）

    /// 启动系统活动识别。CMMotionActivityManager.isActivityAvailable 为 false（设备不支持 /
    /// 家长关了「运动与健身」权限）时静默跳过——此时只靠 CLLocation.speed 裁决，两路都没有
    /// 则该点 motion = nil（服务端按 unknown 断开，不补路线）。
    private func startMotionActivity() {
        guard CMMotionActivityManager.isActivityAvailable() else { return }
        recentActivities.removeAll()
        motionManager.startActivityUpdates(to: .main) { [weak self] activity in
            Task { @MainActor in
                guard let self, let activity else { return }
                // CMMotionActivity 用一组布尔字段表示活动类型；unknown 时全部为 false
                let isMoving = activity.walking || activity.running || activity.cycling || activity.automotive
                guard isMoving || activity.stationary else { return }   // 全 false = unknown，不采信
                let moving = isMoving
                let confidence: MotionEvidence.ActivitySample.Confidence
                switch activity.confidence {
                case .low: confidence = .low
                case .medium: confidence = .medium
                case .high: confidence = .high
                @unknown default: confidence = .low
                }
                self.recentActivities.append(.init(moving: moving, confidence: confidence,
                                                   at: Millis(activity.startDate.timeIntervalSince1970 * 1000)))
                // 只留最近 60 秒（裁决只看 30 秒内的，多留一倍做缓冲）
                let cutoff = Date().addingTimeInterval(-60).timeIntervalSince1970 * 1000
                self.recentActivities.removeAll { Double($0.at) < cutoff }
            }
        }
    }

    private func stopMotionActivity() {
        guard CMMotionActivityManager.isActivityAvailable() else { return }
        motionManager.stopActivityUpdates()
        recentActivities.removeAll()
    }

    /// 围栏进出回调：立即取一次位置上报（spec §5.6「进出边界时立即取一次位置上报」）。
    /// 即时样本只过 `isValidSample`、不受 25 米 / 5 分钟节奏门槛约束（R-rt-13：
    /// 原地抖动的 exit → enter、移动刚入队 5 分钟内的跨界都不能被丢）。
    public func reportFixNow() {
        guard isRunning else { return }
        manager.stopUpdatingLocation()
        pendingFix = .fence
        manager.requestLocation()
    }

    // MARK: 围栏监控（places → CLCircularRegion）

    /// 快照变化时重注册（coordinator 在 session.snapshot 变化后调；幂等）。
    public func registerFenceRegions() {
        guard isRunning, let snapshot = session.snapshot else { return }
        for region in manager.monitoredRegions {
            manager.stopMonitoring(for: region)
        }
        for place in snapshot.places {
            guard let lat = place.lat, let lng = place.lng else { continue }   // 「家」待设置不监控
            // 服务端坐标已是 GCJ-02；CLLocationManager 监控坐标系与系统定位一致（WGS-84），
            // 圆心用 WGS-84 逆变换（误差米级，围栏判定仍以服务端为准）
            let wgs = CoordinateTransform.gcj02ToWgs84(latitude: lat, longitude: lng)
            let region = CLCircularRegion(
                center: CLLocationCoordinate2D(latitude: wgs.latitude, longitude: wgs.longitude),
                radius: CLLocationDistance(place.radius),
                identifier: "place-\(place.id)")
            region.notifyOnEntry = true
            region.notifyOnExit = true
            manager.startMonitoring(for: region)
        }
    }

    // MARK: 心跳（静止时每 5 分钟一个点）

    private func startHeartbeat() {
        heartbeatTimer?.invalidate()
        let timer = Timer(timeInterval: TimeInterval(LocationCadence.heartbeatMillis / 1000),
                          repeats: true) { [weak self] _ in
            Task { @MainActor in self?.requestHeartbeatFix() }
        }
        RunLoop.main.add(timer, forMode: .common)
        heartbeatTimer = timer
    }

    /// 静止心跳样本：distanceFilter=25 静止时无回调，用 stop→requestLocation 取即时点。
    private func requestHeartbeatFix() {
        guard isRunning, pendingFix == nil else { return }
        manager.stopUpdatingLocation()
        pendingFix = .heartbeat
        manager.requestLocation()
    }

    // MARK: 采样 → 转换 → 裁决 → 入队

    /// CLLocationManager 回调入口（delegate 转发）。locations 已按时间升序。
    private func handleLocations(_ locations: [CLLocation]) {
        let wasFix = pendingFix
        pendingFix = nil
        var fresh: [TrackPoint] = []
        for location in locations {
            let acc = location.horizontalAccuracy
            let lat = location.coordinate.latitude
            let lng = location.coordinate.longitude
            guard LocationCadence.isValidSample(lat: lat, lng: lng, acc: acc) else { continue }
            let gcj = CoordinateTransform.wgs84ToGcj02(latitude: lat, longitude: lng)
            let ts = Millis((location.timestamp.timeIntervalSince1970 * 1000).rounded())
            // V4.12.3：给点贴运动证据（CMMotionActivity 优先，其次 CLLocation.speed；拿不到为 nil）
            let motion = MotionEvidence.resolve(speed: location.speed, timestamp: ts,
                                                recentActivities: recentActivities)
            let point = TrackPoint(ts: ts, lat: gcj.latitude, lng: gcj.longitude,
                                   acc: max(0, acc), motion: motion)
            latestFix = (point.lat, point.lng, point.acc, point.ts)
            // 围栏即时样本（.fence）只过有效性过滤、不受 25 米 / 5 分钟门槛约束（R-rt-13）；
            // 心跳（.heartbeat）仍走完整裁决。即时样本入队后同样成为 previous，
            // 避免紧随其后的常规点重复上报。
            guard LocationCadence.shouldEnqueue(sample: point, previous: lastEnqueued,
                                                isImmediate: wasFix == .fence) else { continue }
            lastEnqueued = point
            fresh.append(point)
        }
        // requestLocation（心跳与围栏即时样本共用）取完无条件恢复持续采样（isRunning 门保留）
        // ——必须排在「样本是否入队」的分支之前（I-1）：样本被节奏裁决丢弃时也要恢复，
        // 否则服务退化为「每 5 分钟一次 requestLocation、恢复移动的点全部丢失」的半停摆态，
        // 围栏 reportFixNow 的样本被丢同理。与 didFailWithError 的失败路径对称；
        // 服务在途期间被 stop() 时 isRunning=false，不复活采样。
        if wasFix != nil, isRunning {
            manager.startUpdatingLocation()
        }
        guard !fresh.isEmpty else { return }
        do {
            try queue.enqueue(fresh)
            pendingPointCount = queue.count
        } catch {
            Log.warn("[Location] 队列写入失败: \(error.localizedDescription)")
        }
        scheduleUploadInForeground()
    }

    /// 有新点 → 前台直接补发；后台用 background task 包住上传（spec §5.6「被定位唤醒时用后台任务包住上传」）。
    private func scheduleUploadInForeground() {
        let inBackground = UIApplication.shared.applicationState == .background
        if inBackground {
            beginBackgroundWork()
        }
        Task { [weak self] in
            await self?.flushQueue()
            if inBackground { await MainActor.run { self?.endBackgroundWork() } }
        }
    }

    private func beginBackgroundWork() {
        guard backgroundTaskID == .invalid else { return }
        backgroundTaskID = UIApplication.shared.beginBackgroundTask(withName: "location-report") { [weak self] in
            self?.endBackgroundWork()
        }
    }

    private func endBackgroundWork() {
        guard backgroundTaskID != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTaskID)
        backgroundTaskID = .invalid
    }

    // MARK: 攒批上传

    /// 补发队列（回前台 / 网络恢复 / 后台任务 / 启动）。串行防重入。
    public func flushQueue() async {
        guard !isUploading, session.hasToken else { return }
        isUploading = true
        defer { isUploading = false }
        while queue.count > 0 {
            let batch: [TrackPoint]
            do {
                batch = try queue.dequeue(maxCount: BatchPlanner.maxPointsPerBatch)
            } catch {
                Log.warn("[Location] 队列读取失败: \(error.localizedDescription)")
                return
            }
            guard !batch.isEmpty else { return }
            do {
                // 服务端只认「北京时间今天 ∧ 不晚于服务器 +5 分钟」的点（丢弃不报错）；
                // accepted < count = 单日 2000 点上限触发，正常现象不重试
                _ = try await api.post(APIEndpoint.locationReport,
                                       body: LocationReportRequest(points: batch.map {
                                           ReportPoint(lat: $0.lat, lng: $0.lng, acc: $0.acc, ts: $0.ts,
                                                       motion: $0.motion?.rawValue)
                                       }),
                                       as: LocationReportResult.self)
            } catch let error as APIError where error.isUnauthenticated {
                try? queue.enqueue(batch)   // 会话失效：点回队尾（signOut 由 SessionStore 统一处理）
                return
            } catch {
                try? queue.enqueue(batch)   // 失败留队（spec §5.6），下个触发点再试
                pendingPointCount = queue.count
                return
            }
            pendingPointCount = queue.count
        }
    }
}

// MARK: - CLLocationManagerDelegate（薄转发；回调可能在不同线程，主线程处理）

extension LocationService: CLLocationManagerDelegate {

    public nonisolated func locationManager(_ manager: CLLocationManager,
                                            didUpdateLocations locations: [CLLocation]) {
        Task { @MainActor in
            self.handleLocations(locations)
        }
    }

    public nonisolated func locationManager(_ manager: CLLocationManager,
                                            didEnterRegion region: CLRegion) {
        Task { @MainActor in
            Log.info("[Location] 进入围栏（服务端裁决为准）")
            self.reportFixNow()
        }
    }

    public nonisolated func locationManager(_ manager: CLLocationManager,
                                            didExitRegion region: CLRegion) {
        Task { @MainActor in
            Log.info("[Location] 离开围栏（服务端裁决为准）")
            self.reportFixNow()
        }
    }

    public nonisolated func locationManager(_ manager: CLLocationManager,
                                            didFailWithError error: Error) {
        Task { @MainActor in
            // requestLocation（心跳与围栏即时样本共用）可能走失败回调（超时/定位瞬断/无权限）
            // ——与成功路径（handleLocations）对称地恢复持续采样，否则服务停在
            // 「只剩每 5 分钟一次 requestLocation、持续采样已停」的半停摆态。
            // 服务在此期间被 stop() 时不得复活采样：先判 isRunning。
            let wasFix = self.pendingFix
            self.pendingFix = nil
            if wasFix != nil, self.isRunning {
                self.manager.startUpdatingLocation()
            }
            if let cle = error as? CLError, cle.code == .denied {
                self.refreshAuthorizationStatus()
            }
        }
    }

    public nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            self.refreshAuthorizationStatus()
            self.startIfParent()   // 授权落定（用户在系统框点了允许）→ 按新状态启停
        }
    }
}
