import Capabilities
import CoreKit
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
struct QingliCalendarItem: Identifiable, Equatable, Sendable {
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
    /// 数据：过期日程 / 过期提醒（全部由 QingliCalendarCleanService 在后台线程查好后回填）
    @State private var expiredEvents: [QingliCalendarItem] = []
    @State private var expiredReminders: [QingliCalendarItem] = []
    @State private var selectedIDs: Set<String> = []
    /// 首次加载（转圈）；回前台静默刷新时不动这个，避免列表「突然变空」
    @State private var isLoading = false
    /// 权限被拒（日历或提醒事项任一）
    @State private var authDenied = false
    /// 查询失败（保留旧数据，只给重试入口）
    @State private var loadFailed = false
    /// 防重入：`.task` 与回前台通知可能同时触发
    @State private var loadInFlight = false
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
                } else if authDenied {
                    deniedView
                } else if loadFailed && items.isEmpty {
                    failedView
                } else if items.isEmpty {
                    emptyView
                } else {
                    listView
                }
                deleteButton
                    .padding(.horizontal, 40)
                    // 1207：与同类页面对齐——按钮离底部留出与顶部等量的呼吸空间
                    //（此前 12pt 挨着屏幕底缘，视觉上挤在块区边缘）
                    .padding(.vertical, 12)
            }
        }
        .navigationTitle("日历日程清理")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(CleanPalette.navBarGreen, for: .navigationBar)
        .toolbarColorScheme(.light, for: .navigationBar)
        .task { await load(showSpinner: true) }
        // 回前台静默刷新：用户在系统日历/提醒事项里改过数据、或刚去设置开了权限，
        // 回来要能看到最新结果。关键点：
        // ①不显示转圈、不清空现有列表（以前回前台会把列表刷成空态）；
        // ②不再重新申请授权（已授权时重复申请会失败并把页面判成无权限）；
        // ③查询失败保留旧数据，只有真正查到结果才替换。
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            Task { await load(showSpinner: false) }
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

    /// 查询失败且无历史数据：给重试入口（有历史数据时不打扰，直接沿用旧列表）
    private var failedView: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 48))
                .foregroundStyle(Color(hex: "C9CDD4"))
            Text("读取失败")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Color(hex: "1A1A1A"))
            Text("暂时读不到日历数据，请稍后重试")
                .font(.system(size: 14))
                .foregroundStyle(Color(hex: "9AA09C"))
            Button {
                Task { await load(showSpinner: true) }
            } label: {
                Text("重试")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 36)
                    .padding(.vertical, 12)
                    .background(Capsule().fill(CleanPalette.green))
            }
            Spacer()
        }
        .accessibilityIdentifier("calendar.failed")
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

    /// 统一加载入口。
    /// - Parameter showSpinner: 首次进入 true（转圈）；回前台静默刷新 false
    ///   （不转圈、不清列表，避免「过期日程突然不见了」的观感）。
    ///
    /// EventKit 的活全在 QingliCalendarCleanService 的后台线程里做，主线程不阻塞：
    /// 之前在主线程查 3 年窗口，日历多的账号回前台时会被 watchdog 杀掉（闪退）。
    private func load(showSpinner: Bool) async {
        guard !loadInFlight else { return }
        loadInFlight = true
        if showSpinner { isLoading = true }
        defer {
            loadInFlight = false
            isLoading = false
        }

        // DEBUG 测试钩子：-uitest-seed-calendar 灌 4 条过期日程 + 2 条过期提醒，
        // 用于 UI 测试验证列表/全选/删除链路（真实 EventKit 空库也能测删除流）
        if ProcessInfo.processInfo.arguments.contains("-uitest-seed-calendar") {
            let fmt = DateFormatter()
            fmt.dateFormat = "yyyy.M.d"
            apply(events: [("开会", "2026.9.10"), ("出去玩", "2026.9.1"),
                           ("点喂猫", "2026.8.15"), ("明天点拿书", "2026.7.2")]
                    .map { QingliCalendarItem(id: "event:seed-\($0.0)", title: $0.0,
                                              dueDate: fmt.date(from: $0.1) ?? Date(), isReminder: false) },
                  reminders: [("交房租", "2026.6.1"), ("还书", "2026.5.20")]
                    .map { QingliCalendarItem(id: "reminder:seed-\($0.0)", title: $0.0,
                                              dueDate: fmt.date(from: $0.1) ?? Date(), isReminder: true) })
            return
        }

        let outcome = await QingliCalendarCleanService.load()
        switch outcome {
        case .ready(let events, let reminders):
            // 回前台首次查询可能拿到空（EventKit daemon 重连中）：
            // 之前有数据却查回 0 条时，隔 0.8s 重试一次，仍为空才接受
            // （用户确实清空了日历）。这是「切 App 回来日程不见了」的直接兜底。
            if events.isEmpty, reminders.isEmpty,
               !expiredEvents.isEmpty || !expiredReminders.isEmpty {
                try? await Task.sleep(nanoseconds: 800_000_000)
                if case .ready(let retryEvents, let retryReminders) = await QingliCalendarCleanService.load(),
                   !(retryEvents.isEmpty && retryReminders.isEmpty) {
                    apply(events: retryEvents, reminders: retryReminders)
                    return
                }
            }
            apply(events: events, reminders: reminders)

        case .denied:
            authDenied = true

        case .failed:
            // 关键：查询失败绝不清空已有列表，只标记失败态
            loadFailed = true
            NSLog("[CalendarClean] 刷新失败，保留已有数据（日程=%d 提醒=%d）",
                  expiredEvents.count, expiredReminders.count)
        }
    }

    /// 只有真正拿到结果才覆盖列表；顺手清掉已经不存在的选中项。
    private func apply(events: [QingliCalendarItem], reminders: [QingliCalendarItem]) {
        expiredEvents = events
        expiredReminders = reminders
        authDenied = false
        loadFailed = false
        let alive = Set(events.map(\.id)).union(reminders.map(\.id))
        selectedIDs.formIntersection(alive)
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
            let removed = await QingliCalendarCleanService.delete(ids)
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
