import Capabilities
import CoreKit
import EventKit
import SwiftUI

// MARK: - 日历日程清理（1205 需求3，原型「日历日程清理页面/*.svg」）
//
// 功能：把系统日历/提醒事项里**已经过期**（结束时间早于今天 0 点）的日程
// 和过期未完成的提醒事项列出来，支持勾选 + 全选/取消全选 + 批量删除。
// 页面结构（原型）：
//   顶部「过期日程 / 过期提醒事项」分段（绿色选中态）
//   → 全选/取消全选（右上角文字按钮，全选态显示绿色圆点）
//   → 列表行：勾选圆（灰=未选 / 浅绿=已选）+ 标题 + 过期日期
//   → 底部圆角「删除」按钮（浅绿 #8DE3AC；选中任一项变主绿并可用）
//   → 空态：居中图标 +「暂无」+「暂无待清理项」

/// 日历清理数据模型：一条过期项（日程或提醒事项）
struct QingliCalendarItem: Identifiable, Equatable {
    /// 统一标识："event:<EKidentifier>" / "reminder:<EKidentifier>"
    let id: String
    let title: String
    /// 过期日期（日程取结束时间，提醒取到期时间，均早于今天）
    let dueDate: Date
    /// 来源：日程 / 提醒事项
    let isReminder: Bool

    var displayDate: String {
        QingliCalendarCleanFormatter.shared.string(from: dueDate)
    }
}

/// 日期格式化（原型日期样式 2026.9.10）
final class QingliCalendarCleanFormatter {
    static let shared = QingliCalendarCleanFormatter()
    private let formatter: DateFormatter
    private init() {
        formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy.M.d"
    }
    func string(from date: Date) -> String { formatter.string(from: date) }
}

/// 日历清理页（二级页，从百宝箱进入）
public struct CalendarCleanView: View {
    /// 订阅门：删除前校验（与其他核心功能一致）
    var pay: (any QingliPayService)? = nil

    public init(pay: (any QingliPayService)? = nil) {
        self.pay = pay
    }

    public var body: some View {
        QingliCalendarCleanBody(pay: pay)
    }
}

// MARK: - 主体视图

struct QingliCalendarCleanBody: View {
    var pay: (any QingliPayService)? = nil

    /// 分段：0=过期日程 1=过期提醒事项（原型两个绿底/白底分段按钮）
    @State private var segment: QingliCalendarSegment = .events
    /// 三类数据：授权状态、过期日程、过期提醒
    @State private var authStatus: EKAuthorizationStatus?
    @State private var expiredEvents: [QingliCalendarItem] = []
    @State private var expiredReminders: [QingliCalendarItem] = []
    @State private var selectedIDs: Set<String> = []
    @State private var isLoading = false
    @State private var deleting = false
    @State private var showAuthDeniedTip = false
    @State private var toast: String?
    @Environment(\.dismiss) private var dismiss

    private var items: [QingliCalendarItem] {
        segment == .events ? expiredEvents : expiredReminders
    }

    private var allSelected: Bool {
        !items.isEmpty && items.allSatisfy { selectedIDs.contains($0.id) }
    }

    var body: some View {
        ZStack {
            CleanPalette.pageBackground.ignoresSafeArea()
            VStack(spacing: 0) {
                segmentSwitcher
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                if isLoading {
                    Spacer()
                    ProgressView()
                    Spacer()
                } else if authStatus == .denied || authStatus == .restricted {
                    deniedView
                } else if items.isEmpty {
                    emptyView
                } else {
                    listView
                }
                deleteButton
                    .padding(.horizontal, 40)
                    .padding(.bottom, 12)
            }
        }
        .navigationTitle("日历日程清理")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(CleanPalette.navBarGreen, for: .navigationBar)
        .toolbarColorScheme(.light, for: .navigationBar)
        .task { await load() }
        // 权限弹窗期间 App 仍在加载态（弹窗挂起授权回调）；用户点「允许」回前台后
        // 重查一次——否则首次进入授权后页面停留在加载转圈/空态，需退出重进。
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            // 已有数据说明授权后已完成加载，不重复查
            guard !isLoading, expiredEvents.isEmpty, expiredReminders.isEmpty else { return }
            guard authStatus != .denied && authStatus != .restricted else { return }
            Task { await load() }
        }
        .overlay(alignment: .top) {
            if let toast {
                Text(toast)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 11)
                    .background(Capsule().fill(Color.black.opacity(0.75)))
                    .padding(.top, 64)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .alert("日历权限未开启", isPresented: $showAuthDeniedTip) {
            Button("去设置") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("请在系统设置中允许访问日历与提醒事项，以便清理过期内容。")
        }
    }

    // MARK: - 分段切换（1205 二版样式：选中绿底白字，未选白底灰字）

    private var segmentSwitcher: some View {
        HStack(spacing: 0) {
            segmentButton(.events, title: "过期日程")
            segmentButton(.reminders, title: "过期提醒事项")
        }
        .frame(height: 53)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.white)
        )
        .accessibilityElement(children: .contain)
    }

    private func segmentButton(_ s: QingliCalendarSegment, title: String) -> some View {
        let selected = (segment == s)
        let corners: UIRectCorner = s == .events ? [.topLeft, .bottomLeft] : [.topRight, .bottomRight]
        return Button {
            withAnimation(.easeInOut(duration: 0.2)) { segment = s }
        } label: {
            Text(title)
                .font(.system(size: 16, weight: .medium))
                // 选中：主绿底 + 白字；未选：白底灰字
                .foregroundStyle(selected ? Color.white : Color(hex: "6B7078"))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(
                    RoundedCornerShape(radius: 10, corners: corners)
                        .fill(selected ? CleanPalette.green : Color.white)
                        .overlay(
                            RoundedCornerShape(radius: 10, corners: corners)
                                .stroke(selected ? CleanPalette.green : Color(hex: "F2F2F2"), lineWidth: 1)
                        )
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("calendar.segment.\(title)")
    }

    // MARK: - 列表

    private var listView: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 0) {
                // 全选行（原型右上角「全选/取消全选」+ 绿点）
                HStack {
                    Text(segment == .events
                         ? "共\(expiredEvents.count)条过期日程"
                         : "共\(expiredReminders.count)条过期提醒")
                        .font(.system(size: 13))
                        .foregroundStyle(Color(hex: "6B7078"))
                    Spacer()
                    Button {
                        toggleSelectAll()
                    } label: {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(allSelected ? CleanPalette.green : Color(hex: "D9D9D9"))
                                .frame(width: 12, height: 12)
                            Text(allSelected ? "取消全选" : "全选")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(allSelected ? CleanPalette.green : Color(hex: "1A1A1A"))
                        }
                    }
                    .accessibilityIdentifier("calendar.selectAll")
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 10)

                VStack(spacing: 10) {
                    ForEach(items) { item in
                        itemRow(item)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .padding(.bottom, 20)
        }
    }

    /// 列表行（原型：灰/绿勾选圆 + 标题 + 日期）
    private func itemRow(_ item: QingliCalendarItem) -> some View {
        let selected = selectedIDs.contains(item.id)
        return Button {
            if selected {
                selectedIDs.remove(item.id)
            } else {
                selectedIDs.insert(item.id)
            }
        } label: {
            HStack(spacing: 14) {
                ZStack {
                    Circle()
                        .fill(selected ? CleanPalette.greenLight : Color(hex: "D9D9D9"))
                        .frame(width: 23, height: 23)
                    if selected {
                        Image(systemName: "checkmark")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color(hex: "2E7D43"))
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text(item.title.isEmpty ? "（无标题）" : item.title)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(Color(hex: "1A1A1A"))
                        .lineLimit(1)
                    Text(item.displayDate)
                        .font(.system(size: 13))
                        .foregroundStyle(Color(hex: "9AA09C"))
                }
                Spacer()
            }
            .padding(.horizontal, 16)
            .frame(height: 61)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.white)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("calendar.item.\(item.id)")
    }

    // MARK: - 空态（原型：图标 +「暂无」+「暂无待清理项」）

    private var emptyView: some View {
        VStack(spacing: 12) {
            Spacer()
            if let img = ProtoToolAsset.image("ql-tool-calendar.png") {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 79, height: 79)
                    .opacity(0.6)
            } else {
                Image(systemName: "calendar.badge.checkmark")
                    .font(.system(size: 56))
                    .foregroundStyle(Color(hex: "C9CDD4"))
            }
            Text("暂无")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Color(hex: "1A1A1A"))
            Text("暂无待清理项")
                .font(.system(size: 14))
                .foregroundStyle(Color(hex: "9AA09C"))
            Spacer()
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("calendar.empty")
    }

    /// 权限被拒：引导去设置
    private var deniedView: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "calendar.badge.exclamationmark")
                .font(.system(size: 52))
                .foregroundStyle(Color(hex: "C9CDD4"))
            Text("无法访问日历")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Color(hex: "1A1A1A"))
            Text("请在 系统设置 → 隐私与安全性 → 日历/提醒事项 中开启权限")
                .font(.system(size: 14))
                .foregroundStyle(Color(hex: "9AA09C"))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)
            Button {
                showAuthDeniedTip = true
            } label: {
                Text("去设置")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 36)
                    .padding(.vertical, 12)
                    .background(Capsule().fill(CleanPalette.green))
            }
            Spacer()
        }
    }

    // MARK: - 底部删除按钮（原型：圆角大按钮；无选中项时 CleanPrimaryButton 置灰不可点）

    private var deleteButton: some View {
        let enabled = deleting == false && items.contains { selectedIDs.contains($0.id) }
        return CleanPrimaryButton(deleting ? "正在删除…" : "删除", enabled: enabled) {
            deleteSelected()
        }
        .accessibilityIdentifier("calendar.delete")
    }

    // MARK: - 数据加载

    private func load() async {
        isLoading = true
        defer { isLoading = false }

        // DEBUG 测试钩子：-uitest-seed-calendar 灌 4 条过期日程 + 2 条过期提醒，
        // 用于 UI 测试验证列表/全选/删除链路（真实 EventKit 空库也能测删除流）
        if ProcessInfo.processInfo.arguments.contains("-uitest-seed-calendar") {
            let fmt = DateFormatter()
            fmt.dateFormat = "yyyy.M.d"
            expiredEvents = [("开会", "2026.9.10"), ("出去玩", "2026.9.1"),
                             ("点喂猫", "2026.8.15"), ("明天点拿书", "2026.7.2")]
                .map { QingliCalendarItem(id: "event:seed-\($0.0)", title: $0.0,
                                          dueDate: fmt.date(from: $0.1) ?? Date(), isReminder: false) }
            expiredReminders = [("交房租", "2026.6.1"), ("还书", "2026.5.20")]
                .map { QingliCalendarItem(id: "reminder:seed-\($0.0)", title: $0.0,
                                          dueDate: fmt.date(from: $0.1) ?? Date(), isReminder: true) }
            authStatus = .authorized
            return
        }

        let store = EKEventStore()

        // iOS 14+ 分权限申请：日历与提醒事项分开授权
        if #available(iOS 17.0, *) {
            guard await requestStoreAccess(store, type: .event) else { return }
            guard await requestStoreAccess(store, type: .reminder) else { return }
        } else {
            guard await requestLegacyAccess(store, entityType: .event) else { return }
            guard await requestLegacyAccess(store, entityType: .reminder) else { return }
        }

        // 授权都拿到后再读状态（任意一个被拒时给出对应视图提示）
        let calStatus = EKEventStore.authorizationStatus(for: .event)
        let remStatus = EKEventStore.authorizationStatus(for: .reminder)
        if calStatus == .denied || calStatus == .restricted
            || remStatus == .denied || remStatus == .restricted {
            authStatus = .denied
            return
        }
        authStatus = calStatus

        expiredEvents = await fetchExpiredEvents(store: store)
        expiredReminders = await fetchExpiredReminders(store: store)
        NSLog("[CalendarClean] 加载完成: 过期日程=%d 过期提醒=%d",
              expiredEvents.count, expiredReminders.count)
        // 默认全不选（原型默认态）
        selectedIDs = []
    }

    @available(iOS 17.0, *)
    private func requestStoreAccess(_ store: EKEventStore, type: EKEntityType) async -> Bool {
        do {
            switch type {
            case .event:
                return try await store.requestFullAccessToEvents()
            case .reminder:
                return try await store.requestFullAccessToReminders()
            @unknown default:
                return false
            }
        } catch {
            NSLog("[CalendarClean] 权限申请失败(\(type.rawValue)): \(error.localizedDescription)")
            return false
        }
    }

    private func requestLegacyAccess(_ store: EKEventStore, entityType: EKEntityType) async -> Bool {
        await withCheckedContinuation { cont in
            store.requestAccess(to: entityType) { granted, _ in
                cont.resume(returning: granted)
            }
        }
    }

    /// 过期日程：结束时间早于今天 0 点（用户视角"已经过去的日子"）。
    /// 实测：查询窗口起点用「3 年前」而非 distantPast——EventKit 对超大窗口
    /// （distantPast→now 跨数百年）会内部截断导致查询空结果。
    private func fetchExpiredEvents(store: EKEventStore) async -> [QingliCalendarItem] {
        let windowStart = Calendar.current.date(byAdding: .year, value: -3, to: Date()) ?? .distantPast
        let predicate = store.predicateForEvents(withStart: windowStart,
                                                 end: startOfToday(),
                                                 calendars: nil)
        let events = store.events(matching: predicate)
        // 按结束时间倒序（最近过期在前）
        let items = events
            .filter { $0.endDate < startOfToday() }
            .sorted { $0.endDate > $1.endDate }
            .map { QingliCalendarItem(id: "event:\($0.eventIdentifier)",
                                      title: $0.title ?? "",
                                      dueDate: $0.endDate,
                                      isReminder: false) }
        // 日程可能很多（几年积累数千条），原型展示风格是平铺列表，限量 200 条保性能
        return Array(items.prefix(200))
    }

    /// 过期提醒事项：已设置到期时间、到期早于今天 0 点、且未完成。
    private func fetchExpiredReminders(store: EKEventStore) async -> [QingliCalendarItem] {
        let calendars = store.calendars(for: .reminder)
        guard !calendars.isEmpty else { return [] }
        let predicate = store.predicateForReminders(in: calendars)
        let reminders: [EKReminder] = await withCheckedContinuation { cont in
            store.fetchReminders(matching: predicate) { list in
                cont.resume(returning: list ?? [])
            }
        }
        let cutoff = startOfToday()
        return reminders
            .filter { !$0.isCompleted }
            .filter { ($0.dueDateComponents?.date ?? nil).map { $0 < cutoff } ?? false }
            .sorted { ($0.dueDateComponents?.date ?? .distantPast) > ($1.dueDateComponents?.date ?? .distantPast) }
            .prefix(200)
            .map { r in
                let date = r.dueDateComponents?.date ?? Date()
                return QingliCalendarItem(id: "reminder:\(r.calendarItemIdentifier)",
                                          title: r.title ?? "",
                                          dueDate: date,
                                          isReminder: true)
            }
    }

    private func startOfToday() -> Date {
        Calendar.current.startOfDay(for: Date())
    }

    // MARK: - 选择与删除

    private func toggleSelectAll() {
        if allSelected {
            selectedIDs.removeAll()
        } else {
            selectedIDs.formUnion(items.map { $0.id })
        }
    }

    private func deleteSelected() {
        // 订阅门：与其他核心执行按钮一致（未订阅 → 拉订阅页）
        guard !CoreFeatureGate.gate(pay) else { return }
        guard !deleting else { return }
        let ids = items.filter { selectedIDs.contains($0.id) }
        guard !ids.isEmpty else { return }
        deleting = true
        Task {
            let store = EKEventStore()
            var removed = 0
            for item in ids {
                let ok = await deleteOne(item, store: store)
                if ok { removed += 1 }
            }
            await MainActor.run {
                deleting = false
                if removed > 0 {
                    // 从内存列表移除已删项，清空选择
                    expiredEvents.removeAll { selectedIDs.contains($0.id) }
                    expiredReminders.removeAll { selectedIDs.contains($0.id) }
                    selectedIDs.removeAll()
                    showToast("已删除\(removed)条")
                } else {
                    showToast("删除失败，请重试")
                }
            }
        }
    }

    /// 单条删除：日程走 eventIdentifier 查回再删；提醒走 calendarItem 查回再删。
    /// DEBUG 种子数据（-uitest-seed-calendar 的 seed- 前缀 id）直接返回成功，
    /// 让 UI 测试能验证「列表→全选→删除→空态」完整链路。
    private func deleteOne(_ item: QingliCalendarItem, store: EKEventStore) async -> Bool {
        if item.id.contains("seed-") { return true }
        if item.isReminder {
            let calendars = store.calendars(for: .reminder)
            let predicate = store.predicateForReminders(in: calendars)
            let reminders: [EKReminder] = await withCheckedContinuation { cont in
                store.fetchReminders(matching: predicate) { list in
                    cont.resume(returning: (list ?? []).filter { $0.calendarItemIdentifier == item.rawID })
                }
            }
            guard let reminder = reminders.first else { return false }
            do {
                try store.remove(reminder, commit: true)
                return true
            } catch {
                NSLog("[CalendarClean] 删除提醒失败: \(error.localizedDescription)")
                return false
            }
        } else {
            guard let event = store.event(withIdentifier: item.rawID) else { return false }
            do {
                try store.remove(event, span: .thisEvent, commit: true)
                return true
            } catch {
                NSLog("[CalendarClean] 删除日程失败: \(error.localizedDescription)")
                return false
            }
        }
    }

    private func showToast(_ text: String) {
        withAnimation { toast = text }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
            withAnimation { toast = nil }
        }
    }
}

extension QingliCalendarItem {
    /// id 前缀后的原始 EK 标识
    var rawID: String {
        id.split(separator: ":", maxSplits: 1).last.map(String.init) ?? id
    }
}

enum QingliCalendarSegment {
    case events
    case reminders
}

/// 指定角圆角形状（分段按钮左右半边用）
struct RoundedCornerShape: Shape {
    var radius: CGFloat
    var corners: UIRectCorner

    func path(in rect: CGRect) -> Path {
        let path = UIBezierPath(roundedRect: rect,
                                byRoundingCorners: corners,
                                cornerRadii: CGSize(width: radius, height: radius))
        return Path(path.cgPath)
    }
}
