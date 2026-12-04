import SwiftUI
import CoreLocation
import Capabilities
import Network

/// AR 导航目的地检索页（1128 需求：搜索栏搜地点 → 开启 AR 导航）。
/// 复用导航 Tab 同一条检索通道（SearchService.search，MapKit 中国区数据，输出已 GCJ-02）——
/// 选中后直接喂百度步行引擎（1118 全局 GCJ02 口径，免转换——二次转换会偏移）。

/// 检索候选（源 App 的 PoiSuggestion 等价物；字段取自 NavKit.Place）
struct ARWalkPoi: Identifiable, Equatable {
    let id: String
    let name: String
    let address: String
    let latitude: Double
    let longitude: Double
}
struct ARWalkSearchSheet: View {
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool

    let onPick: (WalkDestination) -> Void
    /// 检索服务与定位（宿主注入：SearchService 为 MapKit 通道，LocationService 供「附近」偏置）
    let searchService: SearchService
    let location: LocationService

    @State private var query = ""
    @State private var results: [ARWalkPoi] = []
    @State private var searching = false
    @State private var searchFailed = false
    /// 离线引导态（0922 反馈口径：无网时显示「无网络」引导，而不是误导性的「没有找到」）
    @State private var offline = false
    @State private var searchTask: Task<Void, Never>?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(arwalkTheme.ink1)
                        .frame(width: 36, height: 36)
                        .background(Circle().fill(arwalkTheme.surface))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭")
                .accessibilityIdentifier("arwalk-search-close")

                TextField("搜索目的地", text: $query)
                    .font(.system(size: 15))
                    .foregroundColor(arwalkTheme.ink1)
                    .padding(.horizontal, 14)
                    .frame(height: 40)
                    .background(Capsule().fill(arwalkTheme.surface))
                    .submitLabel(.search)
                    .focused($focused)
                    .onSubmit { searchNow(promptIfOffline: true) }
                    .onChange(of: query) { _ in debounceSearch() }
                    .accessibilityIdentifier("arwalk-search-field")
            }
            .padding(EdgeInsets(top: 12, leading: 16, bottom: 10, trailing: 16))

            if searching {
                Spacer()
                ProgressView("搜索中…")
                Spacer()
            } else if offline {
                Spacer()
                offlineHint
                Spacer()
            } else if searchFailed {
                Spacer()
                Text("搜索失败，请稍后重试")
                    .font(.system(size: 13))
                    .foregroundStyle(arwalkTheme.ink2)
                Spacer()
            } else if results.isEmpty {
                Spacer()
                Text(query.isEmpty ? "输入地名，开启AR导航" : "没有找到相关地点")
                    .font(.system(size: 13))
                    .foregroundStyle(arwalkTheme.ink2)
                Spacer()
            } else {
                // 不用 List：行背景吃不到主题色（1128 模拟器走查实测列表区是白的），
                // 且 plain 按钮在 List 里只有标签内容可点——行内空白点了没反应。
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(results) { poi in
                            Button {
                                // 检索源已是 GCJ-02（SearchService 中国区口径），直接喂引擎
                                onPick(WalkDestination(name: poi.name,
                                                       coordinate: .init(latitude: poi.latitude, longitude: poi.longitude)))
                                dismiss()
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(poi.name)
                                        .font(.system(size: 15, weight: .medium))
                                        .foregroundStyle(arwalkTheme.ink1)
                                    if !poi.address.isEmpty {
                                        Text(poi.address)
                                            .font(.system(size: 12))
                                            .foregroundStyle(arwalkTheme.ink2)
                                            .lineLimit(1)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)   // 整行可点
                                .contentShape(Rectangle())
                                .padding(.horizontal, 16)
                                .padding(.vertical, 12)
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("arwalk-result-\(poi.name)")
                            Divider()
                                .overlay(arwalkTheme.line)
                                .padding(.leading, 16)
                        }
                    }
                }
            }
        }
        .background(arwalkTheme.bg.ignoresSafeArea())
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .onAppear { focused = true }
        .onDisappear { searchTask?.cancel() }
    }

    /// 离线引导：点「去设置」走壳层唯一出口（NetworkMonitor.needsNetworkSettings）
    private var offlineHint: some View {
        VStack(spacing: 10) {
            Text("无网络，无法搜索目的地")
                .font(.system(size: 13))
                .foregroundStyle(arwalkTheme.ink2)
            Button("去设置") {
                // 源 App 走壳层网络弹窗出口；本宿主无此设施，直接跳系统设置
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
            .font(.system(size: 14, weight: .semibold))
            .buttonStyle(.plain)
            .foregroundStyle(arwalkTheme.accent)
        }
    }

    /// 网络连通性一次性探测（源 App ensureNetworkAvailable 的简化等价物；
    /// NWPath satisfied 即放行——真不通 MapKit 也会立刻失败走 searchFailed 分支）
    private static func isNetworkUp() async -> Bool {
        await withCheckedContinuation { cont in
            let monitor = NWPathMonitor()
            monitor.pathUpdateHandler = { path in
                monitor.cancel()
                cont.resume(returning: path.status == .satisfied)
            }
            monitor.start(queue: DispatchQueue(label: "arwalk.netprobe"))
        }
    }

    /// 输入防抖（350ms）；防抖触发不发「去设置」弹窗，只置本地离线引导态
    private func debounceSearch() {
        searchTask?.cancel()
        let q = query.trimmingCharacters(in: .whitespaces)
        guard q.count >= 2 else {
            results = []
            searching = false
            return
        }
        searchTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled else { return }
            searchNow(promptIfOffline: false)
        }
    }

    private func searchNow(promptIfOffline: Bool) {
        searchTask?.cancel()
        let keyword = query.trimmingCharacters(in: .whitespaces)
        guard keyword.count >= 2 else { return }
        searchTask = Task { @MainActor in
            // 0922 反馈口径（与导航 Tab 检索一致）：无网时不发注定失败的请求——
            // 显式提交走壳层唯一出口弹「去设置」；防抖触发只置本地离线引导态
            guard await Self.isNetworkUp() else {
                results = []
                offline = true
                searching = false
                searchFailed = false
                return
            }
            searching = true
            offline = false
            // MapKit 检索（与导航 Tab 同通道）：有定位做周边偏置，无定位全国检索
            let near = location.snapshot.map {
                CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude)
            }
            let outcome = await searchService.search(query: keyword,
                                                     scope: near == nil ? .manual : .device,
                                                     center: near)
            guard !Task.isCancelled else { return }
            if outcome.failure == nil {
                results = outcome.results.map {
                    ARWalkPoi(id: $0.id, name: $0.name, address: $0.address,
                              latitude: $0.latitude, longitude: $0.longitude)
                }
                searchFailed = false
            } else {
                results = []
                searchFailed = true
            }
            searching = false
        }
    }
}
