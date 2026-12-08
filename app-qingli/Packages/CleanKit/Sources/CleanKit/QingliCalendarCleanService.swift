import EventKit
import Foundation

// MARK: - 日历清理数据层（1207）
//
// 为什么单独抽出来、并且全部跑在后台线程：
// 1. EKEventStore 不是线程安全的，必须在同一线程创建与使用。以前在 View 里
//    （MainActor）直接 `store.events(matching:)` 查 3 年窗口，iCloud 日历多、
//    重复日程多的账号一次要几百 ms 到数秒——回前台时又叠加其它刷新，
//    主线程被阻塞会被系统 watchdog 直接 SIGKILL（用户看到的「闪退」，
//    且不会留下崩溃堆栈）。
// 2. 回前台时 EventKit daemon 正在重连，第一次查询可能返回空。以前空结果
//    会直接覆盖已有列表 → 用户看到「过期日程突然不见了」。现在由上层
//    保留旧数据并在空结果时重试一次（见 QingliCalendarCleanBody.load）。
// 3. 授权只在 `.notDetermined` 时申请。以前每次加载都调
//    `requestFullAccessToEvents()`，App 刚从后台激活、弹窗上下文不稳时
//    返回 false，页面就被判成「暂无」。

/// 加载结果（值类型，可安全跨线程传回主线程）
enum QingliCalendarLoadOutcome: Sendable {
    /// 查询成功（events/reminders 可能为空——真的没有过期项）
    case ready(events: [QingliCalendarItem], reminders: [QingliCalendarItem])
    /// 日历或提醒事项权限被拒
    case denied
    /// 查询异常（此时上层必须保留旧数据，不能清空列表）
    case failed
}

enum QingliCalendarCleanService {

    // MARK: 读取

    /// 读取过期日程 + 过期提醒事项。
    /// 权限判定在主线程（可能在主线程弹系统授权框），查询在后台线程，主线程零阻塞。
    nonisolated static func load() async -> QingliCalendarLoadOutcome {
        guard await ensureAccess() else { return .denied }
        return await Task.detached(priority: .userInitiated) { () -> QingliCalendarLoadOutcome in
            let store = EKEventStore()
            let events = fetchExpiredEvents(store: store)
            let reminders = await fetchExpiredReminders(store: store)
            NSLog("[CalendarClean] 加载完成: 过期日程=%d 过期提醒=%d", events.count, reminders.count)
            return .ready(events: events, reminders: reminders)
        }.value
    }

    // MARK: 删除

    /// 批量删除，返回成功条数。同样在后台线程执行（删除同样会触发 EventKit IO）。
    ///
    /// 1207 修「提示删除失败」：
    /// 1. 后台线程新建的 EKEventStore 未完成与 eventkitd 的会话握手时，
    ///    立刻 remove 会抛 "Client attempted to commit a transaction while
    ///    a session was not available"。删除前先 await 一次授权检查
    ///    （已授权时立即返回），给 store 完成 handshake 的时间；
    /// 2. 日程删除失败自动降级重试一次（span 用 .thisEvent，事务提交
    ///    失败常见于 daemon 刚重连，重试即恢复）。
    nonisolated static func delete(_ items: [QingliCalendarItem]) async -> Int {
        // 已授权时此调用立即返回，同时确保新建 store 的 XPC 会话已建立
        _ = await ensureAccess()
        return await Task.detached(priority: .userInitiated) { () -> Int in
            let store = EKEventStore()
            var removed = 0
            for item in items {
                // DEBUG 种子数据（-uitest-seed-calendar 的 seed- 前缀 id）直接算成功，
                // 让 UI 测试能验证「列表→全选→删除→空态」完整链路。
                if item.id.contains("seed-") { removed += 1; continue }
                if item.isReminder {
                    guard let reminder = await findReminder(store: store, id: item.rawID) else { continue }
                    do {
                        try store.remove(reminder, commit: true)
                        removed += 1
                    } catch {
                        NSLog("[CalendarClean] 删除提醒失败: \(error.localizedDescription)")
                    }
                } else {
                    guard let event = store.event(withIdentifier: item.rawID) else {
                        NSLog("[CalendarClean] 删除日程失败: 查不回事件 \(item.rawID)")
                        continue
                    }
                    do {
                        try store.remove(event, span: .thisEvent, commit: true)
                        removed += 1
                    } catch {
                        // daemon 刚重连时首条事务偶发失败，重试一次
                        NSLog("[CalendarClean] 删除日程首次失败，重试: \(error.localizedDescription)")
                        do {
                            try? await Task.sleep(nanoseconds: 200_000_000)
                            if let retry = store.event(withIdentifier: item.rawID) {
                                try store.remove(retry, span: .thisEvent, commit: true)
                                removed += 1
                            }
                        } catch {
                            NSLog("[CalendarClean] 删除日程重试仍失败: \(error.localizedDescription)")
                        }
                    }
                }
            }
            return removed
        }.value
    }

    // MARK: - 权限

    /// 只在「尚未决定」时申请授权；已授权/已拒绝直接读状态返回。
    /// 这样回前台刷新时不会再弹系统权限框，也不会因为重复申请失败把页面判成无权限。
    @MainActor
    private static func ensureAccess() async -> Bool {
        let store = EKEventStore()
        var calStatus = EKEventStore.authorizationStatus(for: .event)
        var remStatus = EKEventStore.authorizationStatus(for: .reminder)

        if #available(iOS 17.0, *) {
            if calStatus == .notDetermined {
                _ = try? await store.requestFullAccessToEvents()
                calStatus = EKEventStore.authorizationStatus(for: .event)
            }
            if remStatus == .notDetermined {
                _ = try? await store.requestFullAccessToReminders()
                remStatus = EKEventStore.authorizationStatus(for: .reminder)
            }
        } else {
            if calStatus == .notDetermined {
                await requestLegacyAccess(store, entityType: .event)
                calStatus = EKEventStore.authorizationStatus(for: .event)
            }
            if remStatus == .notDetermined {
                await requestLegacyAccess(store, entityType: .reminder)
                remStatus = EKEventStore.authorizationStatus(for: .reminder)
            }
        }

        guard isGranted(calStatus), isGranted(remStatus) else { return false }
        return true
    }

    private static func isGranted(_ status: EKAuthorizationStatus) -> Bool {
        if #available(iOS 17.0, *) {
            if status == .fullAccess { return true }
        }
        return status == .authorized
    }

    @MainActor
    private static func requestLegacyAccess(_ store: EKEventStore, entityType: EKEntityType) async {
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            store.requestAccess(to: entityType) { _, _ in cont.resume() }
        }
    }

    // MARK: - 查询

    /// 过期日程：结束时间早于今天 0 点（用户视角"已经过去的日子"）。
    /// 查询窗口起点用「3 年前」而非 distantPast——EventKit 对超大窗口
    /// （distantPast→now 跨数百年）会内部截断导致查询空结果。
    /// 1207：排除系统默认的节假日/节气日历（如「中国节假日」「US Holidays」
    /// 订阅日历）——订阅内容删除无意义且会被系统重新同步回来。
    /// 判定：日历不可本地修改（订阅类）或标题含节假/节气关键词，双保险。
    private static func fetchExpiredEvents(store: EKEventStore) -> [QingliCalendarItem] {
        let cutoff = startOfToday()
        let windowStart = Calendar.current.date(byAdding: .year, value: -3, to: Date()) ?? cutoff
        let predicate = store.predicateForEvents(withStart: windowStart,
                                                 end: cutoff,
                                                 calendars: nil)
        let events = store.events(matching: predicate)
        let holidayCalendars = Set(store.calendars(for: .event)
            .filter(isSystemHolidayCalendar)
            .map { $0.calendarIdentifier })
        let items = events
            .filter { $0.endDate < cutoff }
            .filter { event in
                guard let cal = event.calendar else { return true }
                let id = cal.calendarIdentifier
                // 快路径：整本日历已判定为节假日源；慢路径：日历共享/合并来源兜底
                return !holidayCalendars.contains(id) && !isSystemHolidayCalendar(cal)
            }
            .sorted { $0.endDate > $1.endDate }
            .map { event in
                QingliCalendarItem(id: "event:\(event.eventIdentifier ?? "")",
                                   title: event.title ?? "",
                                   dueDate: event.endDate,
                                   isReminder: false)
            }
        // 日程可能很多（几年积累数千条），原型展示风格是平铺列表，限量 200 条保性能
        return Array(items.prefix(200))
    }

    /// 判定系统默认的节假日/节气日历（1207）：
    /// 1. 订阅类日历且不可本地修改（「中国节假日」「US Holidays」等典型形态）；
    /// 2. 标题含节假日/节气关键词（覆盖本地手动创建的同义日历）。
    /// 注意：EKCalendar.type 在 iOS 上常返回 .calDAV／.local，靠 type==.subscription
    /// 单判会漏，所以「不可本地修改」也纳入判定。
    static func isSystemHolidayCalendar(_ calendar: EKCalendar) -> Bool {
        if !calendar.allowsContentModifications {
            return true
        }
        let title = calendar.title.lowercased()
        let keywords = ["节假日", "假日", "节日", "节气", "假期", "holiday", "festival"]
        return keywords.contains { title.contains($0) }
    }

    /// 过期提醒事项：已设置到期时间、到期早于今天 0 点、且未完成。
    private static func fetchExpiredReminders(store: EKEventStore) async -> [QingliCalendarItem] {
        let calendars = store.calendars(for: .reminder)
        guard !calendars.isEmpty else { return [] }
        let predicate = store.predicateForReminders(in: calendars)
        let reminders = await fetchReminders(store: store, predicate: predicate)
        let cutoff = startOfToday()
        return reminders
            .filter { !$0.isCompleted }
            .filter { ($0.dueDateComponents?.date).map { $0 < cutoff } ?? false }
            .sorted { ($0.dueDateComponents?.date ?? .distantPast) > ($1.dueDateComponents?.date ?? .distantPast) }
            .prefix(200)
            .map { reminder in
                let date = reminder.dueDateComponents?.date ?? Date()
                return QingliCalendarItem(id: "reminder:\(reminder.calendarItemIdentifier)",
                                          title: reminder.title ?? "",
                                          dueDate: date,
                                          isReminder: true)
            }
    }

    private static func findReminder(store: EKEventStore, id: String) async -> EKReminder? {
        let calendars = store.calendars(for: .reminder)
        guard !calendars.isEmpty else { return nil }
        let predicate = store.predicateForReminders(in: calendars)
        let list = await fetchReminders(store: store, predicate: predicate)
        return list.first { $0.calendarItemIdentifier == id }
    }

    // MARK: - fetchReminders 一次性包装

    /// `fetchReminders` 的回调理论上只来一次，但 EventKit 在 App 前后台切换、
    /// daemon 重连时偶发重复回调；`withCheckedContinuation` 重复 resume 会
    /// 直接 crash（"SWIFT TASK CONTINUATION MISUSE"）。用一次性闸门兜住。
    private static func fetchReminders(store: EKEventStore,
                                       predicate: NSPredicate) async -> [EKReminder] {
        await withCheckedContinuation { (cont: CheckedContinuation<[EKReminder], Never>) in
            let gate = QingliOnceGate()
            store.fetchReminders(matching: predicate) { list in
                guard gate.pass() else { return }
                cont.resume(returning: list ?? [])
            }
        }
    }

    private static func startOfToday() -> Date {
        Calendar.current.startOfDay(for: Date())
    }
}

/// 一次性闸门（跨线程安全）：只允许第一次调用通过。
private final class QingliOnceGate: @unchecked Sendable {
    private let lock = NSLock()
    private var fired = false

    func pass() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if fired { return false }
        fired = true
        return true
    }
}
