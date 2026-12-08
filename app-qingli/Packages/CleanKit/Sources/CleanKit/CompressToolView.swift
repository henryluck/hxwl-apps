import AVFoundation
import AVKit
import Capabilities
import CoreKit
import Photos
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// 压缩工具：照片压缩 / 视频压缩。
/// 流程：选强度（轻/中/深）→ 相册选片 → 展示原图/预计压缩/预计节省 → 执行 → 完成页（存新图 + 隐原片）。
public struct CompressToolView: View {
    public enum Mode: String {
        case photo = "照片压缩"
        case video = "视频压缩"
    }

    /// 订阅门：未订阅点「开始压缩」→ 弹订阅页
    var pay: (any QingliPayService)? = nil
    /// 1205 需求1：inline=true 时作为压缩一级 Tab 主体嵌入（无 navigationTitle，
    /// 顶部由宿主 QingliCompressHomeView 自绘「压缩」标题 + 分段按钮）。
    /// 默认 false 保持百宝箱二级页行为不变。
    var inline: Bool = false

    /// 1205 需求1：inline=true 时由宿主注入的顶部内容（照片/视频分段切换器）
    var header: AnyView? = nil
    /// 1207 修复「开始压缩按钮被一级 Tab 的 ProtoTabBar 盖住」：inline=true 时宿主传
    /// TabBar 占位高度（56pt 条 + 10pt 上padding + 34pt 底部安全区 = 100），
    /// 底部按钮与滚动内容相应上抬/预留；二级页传 0（默认）行为不变。
    var bottomBarInset: CGFloat = 0

    enum Strength: String, CaseIterable {
        case light = "轻度压缩"
        case medium = "中度压缩"
        case deep = "深度压缩"

        var quality: Double {
            switch self {
            case .light: return 0.82
            case .medium: return 0.6
            case .deep: return 0.4
            }
        }
        var percent: Double {
            switch self {
            case .light: return 0.25
            case .medium: return 0.45
            case .deep: return 0.62
            }
        }
    }

    let mode: Mode

    @State private var strength: Strength = .light
    // row48 二次修复：改 item-based sheet。上一版 isPresented 布尔在 iOS 26 上
    // 二次呈现偶发失效（视频模式测一次就过，照片模式反复进出选择器后
    // 「重新选择」点了没反应）——isPresented 已复位但 UIKit presentation 层
    // 不同步，SwiftUI 拒绝再次呈现。item-based 每次 new token 强制重新呈现。
    @State private var pickerToken: PickerToken?
    /// 1207 四修：上一个选择器 sheet 关闭完成的时刻——presentPicker 用它做
    /// 呈现冷却（dismiss 动画未走完时新呈现请求会被 UIKit 静默丢弃）
    @State private var lastPickerCloseAt: Date?
    @State private var picked: [PickedItem] = []
    @State private var pickedPageID: String?   // 多选轮播当前页（资产 id；scrollPosition 用）
    @State private var working = false
    @State private var progressValue: Double = 0
    @State private var done: DoneState?
    // 需求2：完成页展示压缩后资产的缩略图（PHAsset localIdentifier）
    @State private var resultAssetIDs: [String] = []
    // 11-26：视频完成页预览用——压缩产物临时 mp4 的 URL。
    // 不再依赖相册写回后的 PHAsset（placeholder id 失效/索引延迟 → 一直转圈）；
    // 直接播放临时文件，100% 可靠。
    @State private var previewVideoURL: URL?
    // 需求2：完成页「保留/删除原始照片」二选一（原型232：主按钮保留，次按钮删除）
    @State private var deleteOriginalsOnDone = true
    // 需求3：未开启相册权限点「添加照片/视频」→ 权限提示弹窗（去设置/取消）
    @State private var showAuthAlert = false
    // 需求2：压缩进度动画 Timer（匀速爬升，完成回调后推到 100% 再切完成页）
    @State private var progressTimer: Timer?
    // 需求3：保存成功 toast（「成功：已保存到相册」）
    @State private var toastText: String?
    @Environment(\.dismiss) private var dismiss

    struct DoneState: Equatable {
        let count: Int
        let saved: Int64
    }

    struct PickedItem: Identifiable, Hashable {
        let id: String
        let bytes: Int64
        let isVideo: Bool
    }

    /// row48：picker sheet 的呈现令牌（id 变化即强制重新呈现）
    struct PickerToken: Identifiable, Equatable {
        let id = UUID()
        let isVideo: Bool
        /// 1207：重新选择时回显的已选资产 id（相册内勾选态）。
        /// 只带相册资产（file:// 临时项无法在相册网格回显，忽略）。
        var preselectedIDs: [String] = []
    }

    public init(mode: Mode, pay: (any QingliPayService)? = nil,
                inline: Bool = false, header: AnyView? = nil,
                bottomBarInset: CGFloat = 0) {
        self.mode = mode
        self.pay = pay
        self.inline = inline
        self.header = header
        self.bottomBarInset = bottomBarInset
    }

    public var body: some View {
        ZStack {
            CleanPalette.pageBackground.ignoresSafeArea()
            ScrollView(showsIndicators: false) {
                VStack(spacing: 12) {
                    // 1205 需求1：一级 Tab 嵌入时把「照片压缩/视频压缩」分段器插在内容顶部
                    //（原型：分段器在页面最上，其下才是强度卡）。放在 ScrollView 内可随页面滚动。
                    if inline {
                        header.map { $0 }
                    }
                    strengthCard
                    if picked.isEmpty {
                        // 1207：空态白框加高填充页面，提示内容框内居中（见 addCard）。
                        addCard
                    } else {
                        estimateCard
                        pickedList
                        // 1207：开始压缩按钮移入滚动内容，跟随页面滚动（位于已选预览下方）；
                        // 空态（未选媒体）不显示按钮；完成页有独立 overlay。
                        if working {
                            progressCard
                        }
                        if done == nil {
                            CleanPrimaryButton(workButtonTitle, enabled: canStart) { start() }
                                .padding(.top, 4)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                // 底部留白：一级 Tab 时给 ProtoTabBar（overlay 不进 safe area，需手动避让）
                .padding(.bottom, 24 + bottomBarInset)
            }
        }
        .navigationTitle(mode.rawValue)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(CleanPalette.navBarGreen, for: .navigationBar)
        .toolbarColorScheme(.light, for: .navigationBar)
        // 1205 需求1：一级 Tab 嵌入时隐藏系统导航栏（宿主自绘标题）
        .navigationBarHidden(inline)
        // 1207：开始压缩按钮已移入滚动内容（已选预览下方、随页滚动），
        // 且未选媒体时不显示——safeAreaInset 固定底栏方案废弃，避免按钮被
        // 一级 Tab 的 ProtoTabBar 盖住（TabBar overlay 高度不进 safe area）。
        .sheet(item: $pickerToken) { token in
            // 1207：自建相册选择器替换系统 PHPicker——iOS 26.1+ 系统预选勾选
            // 不显示（论坛 thread/807678 系统级 bug）+ 不传 photoLibrary 时
            // 系统不给 assetIdentifier（首次选中全是临时项无法回显），回显需求
            // 在系统选择器上无法实现。自建网格回显/取消选中完全可控。
            QingliMediaPicker(isVideo: token.isVideo,
                              preselectedIDs: token.preselectedIDs) { items in
                // 确认：以勾选结果替换已选。空结果 + 带回显进入 = 用户取消全部
                // 勾选，语义是「清空已选」，允许；空结果 + 无回显 = 没选东西，
                // 保持现状（row48）。
                if !items.isEmpty || !token.preselectedIDs.isEmpty {
                    picked = items
                    pickedPageID = items.first?.id   // 重置轮播到第一张
                }
            } onCancel: {
                // 取消：不动已选（row48 语义）
            }
            // sheet 完全关闭（动画走完）时记录时刻，供下次呈现做冷却
            // （item-based sheet 的 onDismiss 在 dismissal 完成后调用）
        }
        .onChange(of: pickerToken) { token in
            if token == nil { lastPickerCloseAt = Date() }
        }
        .onChange(of: done) { d in
            if d != nil { working = false }
        }
        // 需求3：未开启相册权限 → 提示弹窗（文案按要求）
        .alert("需要访问照片权限", isPresented: $showAuthAlert) {
            Button("去设置") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text(mode == .video
                 ? "请允许访问照片库，以便选择或保存视频。"
                 : "请允许访问照片库，以便选择或保存图片。")
        }
        .overlay {
            if let d = done {
                doneView(d)
            }
        }
        // 需求3：保存成功 toast（顶部滑入，2.5s 自动消失）
        .overlay(alignment: .top) {
            if let toastText {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(CleanPalette.green)
                    Text(toastText)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.white)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 11)
                .background(Capsule().fill(Color.black.opacity(0.75)))
                .padding(.top, 64)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .onChange(of: toastText) { t in
            if t != nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                    withAnimation(.easeOut(duration: 0.3)) { toastText = nil }
                }
            }
        }
    }

    private var workButtonTitle: String {
        if working { return "正在压缩…" }
        if done != nil { return "完成" }
        return "开始压缩"
    }

    private var canStart: Bool { !working && (done != nil || !picked.isEmpty) }

    // MARK: - 强度卡

    private var strengthCard: some View {
        CleanCard {
            VStack(alignment: .leading, spacing: 14) {
                Text("压缩强度")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Color(hex: "1A1A1A"))
                HStack(spacing: 8) {
                    // 需求4：三个强度选项居中且左右等距贴近边框
                    ForEach(Strength.allCases, id: \.rawValue) { s in
                        Button {
                            strength = s
                        } label: {
                            Text(s.rawValue)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(strength == s ? CleanPalette.green : Color(hex: "9AA09C"))
                                .frame(maxWidth: .infinity, minHeight: 32)
                                .background(
                                    Capsule().fill(strength == s ? CleanPalette.greenPale : Color(hex: "F2F3F5"))
                                )
                        }
                        .accessibilityIdentifier("compress.strength.\(s.rawValue)")
                    }
                }
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color(hex: "EEF0F2")).frame(height: 4)
                        Capsule().fill(CleanPalette.green)
                            .frame(width: geo.size.width * strengthPercent, height: 4)
                        Circle().fill(CleanPalette.green)
                            .frame(width: 10, height: 10)
                            .offset(x: geo.size.width * strengthPercent - 5)
                    }
                }
                .frame(height: 10)
            }
            .padding(16)
        }
    }

    private var strengthPercent: Double {
        switch strength {
        case .light: return 0.08
        case .medium: return 0.5
        case .deep: return 0.92
        }
    }

    // MARK: - 添加卡

    /// 每次呈现用全新 PickerToken（id 唯一），保证 item-based sheet 必定重建。
    /// 「取消一张后再次重新选择点不动」的真凶不是 sheet 呈现竞态，而是单选态
    /// 预览 AssetThumb（GeometryReader）溢出预览框盖住了「重新选择」按钮——
    /// 已在 previewThumb 里定高 + clipped + allowsHitTesting(false) 修掉。
    /// 这里的短冷却仅作防御：连续快速点「完成」→「重新选择」时，避开
    /// UIKit 尚未释放上一次 dismissal 事务的窗口。
    private func presentPicker() {
        // 重新选择时把已选资产 id 带给选择器做回显（勾选态）。
        // file:// 临时项（limited 权限兜底产物）在相册网格中无对应资产，跳过。
        let preselected = picked.map { $0.id }.filter { !$0.hasPrefix("file://") }
        let makeToken = { PickerToken(isVideo: self.mode == .video, preselectedIDs: preselected) }
        if pickerToken != nil {
            // 上一个 sheet 还在屏幕上——先收起再延时补呈
            pickerToken = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                self.pickerToken = makeToken()
            }
            return
        }
        // 上一个 sheet 刚关闭不久（dismiss 动画未走完）：延时到动画结束后再呈现
        if let closedAt = lastPickerCloseAt, Date().timeIntervalSince(closedAt) < 0.5 {
            let remain = 0.5 - Date().timeIntervalSince(closedAt)
            DispatchQueue.main.asyncAfter(deadline: .now() + remain + 0.1) {
                self.pickerToken = makeToken()
            }
            return
        }
        pickerToken = makeToken()
    }

    /// 1207 二版对齐原型：白卡片内**垂直居中**，从上到下：
    /// 图标 → 提示语 → 绿底白字「+添加视频/照片」按钮；卡片拉高。
    /// 1207 三版：白框最小高度 = 屏高 − 分段器 − 强度卡 − 留白（addCardMinHeight），
    /// 撑满首屏剩余空间，提示内容在白框内垂直居中（Spacer 吸收富余高度）。
    private var addCard: some View {
        Button {
            // UI 测试钩子：-uitest-photo-granted 直接放行（xcodebuild test 每次重装
            // App 都会重置 TCC 授权，模拟器系统权限面板的自动化点击不可靠——
            // 面板点完后 TCC 落库了但 App 回调时序仍收不到 authorized，反复弹
            // 权限 alert 导致用例失败。与 -uitest-skip-onboarding 等钩子同口径。）
            if ProcessInfo.processInfo.arguments.contains("-uitest-photo-granted") {
                presentPicker()
                return
            }
            // 需求3：权限分流——notDetermined（首次使用）直接请求系统授权弹窗，
            // denied/restricted 才提示去设置；authorized/limited 直接进选择器。
            // 1208 修正：此前 notDetermined 也弹「去设置」alert，首次使用者会被
            // 误导跳系统设置（那里根本没有本 App 的权限开关可开）。
            let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
            if status == .authorized || status == .limited {
                presentPicker()
                return
            }
            if status == .notDetermined {
                PHPhotoLibrary.requestAuthorization(for: .readWrite) { newStatus in
                    DispatchQueue.main.async {
                        if newStatus == .authorized || newStatus == .limited {
                            presentPicker()
                        } else {
                            showAuthAlert = true
                        }
                    }
                }
                return
            }
            showAuthAlert = true
        } label: {
            CleanCard {
                VStack(spacing: 18) {
                    Spacer(minLength: 0)
                    addRegionIcon
                    Text(mode == .video
                         ? "请先选择视频后进行压缩，节省更多手机空间"
                         : "请先选择照片后进行压缩，节省更多手机空间")
                        .font(.system(size: 13))
                        .foregroundStyle(Color(hex: "666666"))
                        .multilineTextAlignment(.center)
                    // 绿底白字按钮（原型同款：全宽胶囊，高约52pt）
                    Text("+\(mode == .video ? "添加视频" : "添加照片")")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Color.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                        .background(
                            Capsule().fill(CleanPalette.green)
                        )
                        .padding(.horizontal, 24)
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity)
                .frame(minHeight: addCardMinHeight)
                .padding(.horizontal, 18)
            }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(mode == .video ? "compress.addVideo" : "compress.addPhoto")
    }

    /// 空态白框最小高度：视口高 − 分段器(53+上边距) − 强度卡(约150) − 页面留白，
    /// 让白框填满首屏剩余空间；小屏也不会低于内容自身高度（Spacer 弹性吸收）。
    private var addCardMinHeight: CGFloat {
        UIScreen.main.bounds.height - 53 - 24 - 150 - 40
    }

    /// 添加区中央图标：视频模式灰色圆角矩形 + 播放三角（原型灰块）；照片模式灰色照片块
    private var addRegionIcon: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(hex: "C0C0C0"))
            if mode == .video {
                Image(systemName: "play.fill")
                    .font(.system(size: 24))
                    .foregroundStyle(Color.white)
            } else {
                Image(systemName: "photo")
                    .font(.system(size: 26))
                    .foregroundStyle(Color.white)
            }
        }
        .frame(width: 88, height: 72)
    }

    // MARK: - 预估卡

    private var totalBytes: Int64 { picked.reduce(0) { $0 + $1.bytes } }

    private var estimateCard: some View {
        CleanCard {
            HStack {
                statCol("原\(mode == .video ? "视频" : "照片")", ByteFormatter.split(totalBytes))
                statCol("预计压缩", ByteFormatter.split(Int64(Double(totalBytes) * (1 - strength.percent))))
                statCol("预计节省", "\(Int(strength.percent * 100))%", bigUnit: "%")
            }
            .padding(.vertical, 16)
        }
    }

    private func statCol(_ label: String, _ value: (String, String)) -> some View {
        VStack(spacing: 4) {
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(Color(hex: "9AA09C"))
            HStack(alignment: .firstTextBaseline, spacing: 1) {
                Text(value.0)
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(Color(hex: "1A1A1A"))
                Text(value.1)
                    .font(.system(size: 11))
                    .foregroundStyle(Color(hex: "1A1A1A"))
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func statCol(_ label: String, _ text: String, bigUnit: String) -> some View {
        VStack(spacing: 4) {
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(Color(hex: "9AA09C"))
            HStack(alignment: .firstTextBaseline, spacing: 1) {
                Text(text)
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(Color(hex: "1A1A1A"))
                Text(bigUnit)
                    .font(.system(size: 11))
                    .foregroundStyle(Color(hex: "1A1A1A"))
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var pickedList: some View {
        CleanCard {
            VStack(spacing: 10) {
                HStack {
                    Text("已选 \(picked.count) 项")
                        .font(.system(size: 13))
                        .foregroundStyle(Color(hex: "6B7078"))
                    Spacer()
                    // 需求1：修复「重新选择」交互时而失效——
                    // 原 Button 默认样式在 TabView 手势区内偶发吞点；改 plain 样式 +
                    // 固定 frame 扩大点击热区（内容尺寸不再影响命中区域）。
                    // row48：改走 presentPicker()，处理上个 sheet 未完全关闭的呈现冲突
                    Button("重新选择") { presentPicker() }
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(CleanPalette.green)
                        .buttonStyle(.plain)
                        .frame(minWidth: 64, minHeight: 32)
                        .contentShape(Rectangle())
                        .accessibilityIdentifier("compress.repick")
                }
                // Bug表r32：已选内容大图居中展示——单张大图（宽撑满），
                // 多张横向滑动逐张查看。
                // 1207 三修：移除 TabView(.page)——它的分页手势会波及同一
                // ScrollView 里的其他按钮（强度选项点不动、「重新选择」偶发失灵，
                // row48/需求1 两次吞点修复的真正根因）。
                // 1208 六修：多选显示错乱的根因 = 多选 cell 用 maxWidth: .infinity，
                // 在横向 ScrollView 里宽度无约束，AssetThumb 内部 GeometryReader
                // 塌缩、cell 相互挤压（一屏挤成碎条）。恢复旧版大图轮播的视觉：
                // 每页一张**定宽**大图 + .paging 整页吸附翻页 + 右下角页码；
                // 不用 TabView，避开它的手势域问题。单张大图仍宽撑满。
                if picked.count == 1, let only = picked.first {
                    previewThumb(only)
                } else if #available(iOS 17.0, *) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 0) {
                            ForEach(picked) { item in
                                previewThumb(item)
                            }
                        }
                        .scrollTargetLayout()
                    }
                    .scrollTargetBehavior(.paging)
                    .scrollPosition(id: $pickedPageID)
                    .frame(height: previewHeight)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    // 角标放在 clipShape 之后：不被圆角裁切
                    .overlay(alignment: .bottomTrailing) { pageBadge }
                } else {
                    // iOS 16 退化：定宽 cell 自由横向滑动（至少版式正确）
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 0) {
                            ForEach(picked) { item in
                                previewThumb(item)
                            }
                        }
                    }
                    .frame(height: previewHeight)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(alignment: .bottomTrailing) { pageBadge }
                }
            }
            .padding(14)
        }
    }

    private var progressCard: some View {
        // 需求：进度条样式与照片修复页一致（ToolProgress：白底胶囊 + 绿色进度 + 滑动圆点 + 状态文案）
        ToolProgress(value: progressValue, label: "正在压缩…")
    }

    /// 1207：已选媒体预览高度。320 → 200，让「开始压缩」按钮在选中媒体后
    /// 无需滚动即可见（强度卡 + 预估卡 + 200pt 预览 + 按钮合计在首屏内）。
    private var previewHeight: CGFloat { 200 }

    /// 1208 六修：多选轮播的定宽 cell。**不能用 maxWidth: .infinity**——
    /// 在横向 ScrollView 里宽度无约束时 GeometryReader 塌缩、cell 相互挤压，
    /// 这是「多选显示效果不对」的直接根因。定宽 = 视口宽 − 页面水平留白，
    /// 与卡片内容区对齐，每页恰好一张大图。
    private var previewCellWidth: CGFloat {
        max(0, UIScreen.main.bounds.width - 16 * 2 - 14 * 2)
    }

    private func previewThumb(_ item: PickedItem) -> some View {
        AssetThumb(assetID: item.id, isVideo: item.isVideo)
            .frame(height: previewHeight)
            .frame(width: picked.count > 1 ? previewCellWidth : nil)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .clipped()
            .allowsHitTesting(false)
    }

    /// 多选轮播页码角标（右下角「2/5」），半透明黑底白字，无网络请求无状态。
    private var pageBadge: some View {
        Text("\(pageIndex + 1)/\(picked.count)")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Capsule().fill(.black.opacity(0.45)))
            .padding(8)
    }

    /// 当前页索引（pickedPageID 找不到时按 0 处理，只影响角标数字）。
    private var pageIndex: Int {
        picked.firstIndex { $0.id == pickedPageID } ?? 0
    }

    // MARK: - 执行

    private func start() {
        if done != nil { dismiss(); return }
        // 订阅门：未订阅拉起订阅页，不放行压缩
        guard !CoreFeatureGate.gate(pay) else { return }
        guard !picked.isEmpty, !working else { return }
        working = true
        // 需求2：进度条动画平滑加载——起步 5% 后 Timer 匀速爬升到 90% 封顶；
        // 真实压缩完成回调后先推到 100% 再切完成页（不再 5%→直接完成页跳变）
        progressValue = 0.05
        progressTimer?.invalidate()
        progressTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { t in
            Task { @MainActor in
                if progressValue < 0.9 {
                    progressValue = min(0.9, progressValue + 0.02)
                } else {
                    t.invalidate()
                }
            }
        }
        deleteOriginalsOnDone = true
        Compressor.compress(items: picked, quality: strength.quality) { doneCount, saved, outputIDs, previewURL in
            progressTimer?.invalidate()
            progressTimer = nil
            // 需求2：动画走到 100% 后再进完成页（最短补足 0.6s，肉眼可见走完）
            let remain = max(0.6, (1.0 - progressValue) * 1.2)
            withAnimation(.easeInOut(duration: remain)) {
                progressValue = 1
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + remain + 0.15) {
                resultAssetIDs = outputIDs
                // 视频预览用压缩产物的临时文件 URL（不依赖相册 fetch）
                previewVideoURL = mode == .video ? previewURL : nil
                done = DoneState(count: doneCount, saved: saved)
                // 需求3：保存成功 toast（完成页顶部滑入）
                toastText = "成功：已保存到相册"
            }
        }
    }

    // MARK: - 完成页（需求2：原型232 全屏完成页——对勾 + 压缩完成 + 节省百分比 + 压缩图 2×2 + 保留/删除原始照片）

    /// 副标题：照片「照片已导出，本次压缩节省43%空间」；视频改「视频已导出…」
    private var doneSubtitle: String {
        let noun = mode == .video ? "视频" : "照片"
        return "\(noun)已导出，本次压缩节省\(Int(strength.percent * 100))%空间"
    }

    private func doneView(_ d: DoneState) -> some View {
        VStack(spacing: 0) {
            Spacer()
            // 顶部：绿色对勾徽章 + 标题 + 副标题
            VStack(spacing: 14) {
                ZStack {
                    Circle()
                        .fill(CleanPalette.greenPale)
                        .frame(width: 96, height: 96)
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 56))
                        .foregroundStyle(Color(hex: "51CE52"))
                }
                Text("压缩完成")
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(Color(hex: "1A1A1A"))
                Text(doneSubtitle)
                    .font(.system(size: 14))
                    .foregroundStyle(Color(hex: "6B7078"))
            }
            // 中部：压缩结果预览——照片 2×2 缩略图网格；视频播放器（循环播放压缩后视频）
            if mode == .video {
                VideoPreviewPlayer(assetIDs: resultAssetIDs, previewURL: previewVideoURL)
                    .padding(.top, 22)
            } else {
                thumbGrid
                    .padding(.top, 22)
            }
            Spacer()
            // 底部：主按钮「保留原始照片/视频」+ 次按钮「删除原始照片/视频」。
            // 1207：视频模式补回「删除原始视频」次按钮（用户要求样式与照片压缩一致）；
            // 此前 row70 曾移除（删除是异步系统确认流程，删除后原视频短暂仍可见属正常现象）。
            VStack(spacing: 14) {
                CleanPrimaryButton(mode == .video ? "保留原始视频" : "保留原始照片") {
                    finishDone(deleteOriginals: false)
                }
                Button {
                    finishDone(deleteOriginals: true)
                } label: {
                    Text(mode == .video ? "删除原始视频" : "删除原始照片")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(Color(hex: "1A1A1A"))
                        .padding(.vertical, 12)
                }
            }
            .padding(.horizontal, 40)
            // 1207：一级 Tab（inline）时外层 ProtoTabBar 是宿主 overlay（不进 safe area，
            // 高 56+10+34），会盖住本 overlay 里的按钮——底部留白加上 bottomBarInset 避让；
            // 二级页（inline=false）无 TabBar，保持 24。
            .padding(.bottom, 24 + (inline ? bottomBarInset : 0))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(CleanPalette.pageBackground.ignoresSafeArea())
        .transition(.opacity)
    }

    /// 压缩结果缩略图 2×2（最多 4 张；原型 232 布局）
    private var thumbGrid: some View {
        let ids = Array(resultAssetIDs.prefix(4))
        return VStack(spacing: 2) {
            let rows = stride(from: 0, to: max(ids.count, 1), by: 2).map { Array(ids[$0..<min($0 + 2, ids.count)]) }
            ForEach(rows.indices, id: \.self) { r in
                HStack(spacing: 2) {
                    ForEach(rows[r], id: \.self) { id in
                        AssetThumb(assetID: id)
                            .frame(width: 148, height: 148)
                            .clipped()
                    }
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .padding(.horizontal, 40)
    }
}

/// 视频压缩完成页预览：循环播放压缩后的视频；点按可暂停/继续。
/// 视频源优先用**压缩产物的临时 mp4**（previewURL，100% 可读），
/// 仅当临时文件不可用时才回退到相册 PHAsset fetch。
/// 11-26 根治「一直加载显示不出来」：原实现只依赖相册写回后的 placeholder
/// localIdentifier，该 id 失效/索引延迟时 5 次重试后封面也没有 → 永久转圈。
struct VideoPreviewPlayer: View {
    let assetIDs: [String]
    var previewURL: URL? = nil

    @State private var player: AVPlayer?
    @State private var playing = false
    @State private var cover: UIImage?
    @State private var endObserver: NSObjectProtocol?
    @State private var retryCount = 0
    // 11-26 真机修复：所有源都拿不到时给出明确占位，不再无限转圈
    @State private var failed = false

    private var primaryID: String? { assetIDs.first }

    var body: some View {
        ZStack {
            if let player {
                // 播放器就绪：直接渲染（VideoPlayer 自带黑底与控件）
                VideoPlayer(player: player)
            } else {
                // 加载中：显示封面帧（快速返回，避免纯黑等待）
                ZStack {
                    Rectangle().fill(Color.black)
                    if let cover {
                        Image(uiImage: cover)
                            .resizable()
                            .scaledToFill()
                    } else if failed {
                        VStack(spacing: 8) {
                            Image(systemName: "video.slash")
                                .font(.system(size: 30))
                                .foregroundStyle(.white.opacity(0.75))
                            Text("预览暂不可用")
                                .font(.system(size: 13))
                                .foregroundStyle(.white.opacity(0.75))
                        }
                    } else {
                        ProgressView().tint(.white)
                    }
                }
            }
        }
        .frame(width: 320, height: 180)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(alignment: .bottomTrailing) {
            if player != nil {
                Button {
                    togglePlay()
                } label: {
                    Image(systemName: playing ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 34))
                        .foregroundStyle(.white.opacity(0.9))
                        .shadow(radius: 4)
                }
                .padding(10)
            }
        }
        .overlay(alignment: .topLeading) {
            if assetIDs.count > 1 {
                Text("共\(assetIDs.count)个视频")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(.black.opacity(0.5)))
                    .padding(8)
            }
        }
        .onAppear(perform: setupPlayer)
        .onDisappear(perform: teardown)
    }

    private func setupPlayer() {
        guard player == nil else { return }
        // 优先：压缩产物直接播放（不经过照片库，最可靠）
        if let url = previewURL, FileManager.default.fileExists(atPath: url.path) {
            Log.info("[VideoPreview] 用压缩产物播放: \(url.lastPathComponent)")
            buildPlayer(asset: AVURLAsset(url: url))
            generateCoverFrom(fileURL: url)
            return
        }
        // 回退：相册 PHAsset（压缩产物被清理 / 老版本没有该字段时）
        guard let id = primaryID else {
            markFailed("无视频源")
            return
        }
        let fetch = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil)
        guard let asset = fetch.firstObject else {
            retryCount += 1
            if retryCount <= 5 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [self] in
                    setupPlayer()
                }
            } else {
                markFailed("相册资产未就绪")
            }
            return
        }
        let imgOpts = PHImageRequestOptions()
        imgOpts.isNetworkAccessAllowed = true
        imgOpts.version = .current
        imgOpts.deliveryMode = .fastFormat
        PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: 640, height: 360),
                                              contentMode: .aspectFill, options: imgOpts) { img, _ in
            if let img { DispatchQueue.main.async { self.cover = img } }
        }
        let opts = PHVideoRequestOptions()
        opts.isNetworkAccessAllowed = true
        opts.version = .current
        PHImageManager.default().requestAVAsset(forVideo: asset, options: opts) { avAsset, _, info in
            guard let avAsset else {
                DispatchQueue.main.async {
                    self.markFailed("AVAsset 获取失败: \(String(describing: info))")
                }
                return
            }
            DispatchQueue.main.async { self.buildPlayer(asset: avAsset) }
        }
    }

    /// 所有候选源都失败时收敛到静态占位（真机 iCloud / 权限受限时不会再永久转圈）
    private func markFailed(_ reason: String) {
        guard player == nil else { return }
        Log.warn("[VideoPreview] \(reason), previewURL=\(previewURL?.path ?? "nil"), ids=\(assetIDs.count)")
        failed = true
    }

    /// 从临时 mp4 生成首帧封面（AVAssetImageGenerator，异步）
    private func generateCoverFrom(fileURL: URL) {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: fileURL))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 640, height: 360)
        generator.generateCGImagesAsynchronously(forTimes: [NSValue(time: .zero)]) { _, cgImage, _, _, _ in
            if let cgImage {
                let img = UIImage(cgImage: cgImage)
                DispatchQueue.main.async { self.cover = img }
            }
        }
    }

    /// 用 AVAsset 建播放器，播到结尾自动重播（循环展示压缩效果）
    private func buildPlayer(asset: AVAsset) {
        let item = AVPlayerItem(asset: asset)
        let p = AVPlayer(playerItem: item)
        p.isMuted = true
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { _ in
            p.seek(to: .zero)
            p.play()
        }
        player = p
        p.play()
        playing = true
    }

    private func togglePlay() {
        guard let player else { return }
        if playing {
            player.pause()
        } else {
            player.play()
        }
        playing.toggle()
    }

    private func teardown() {
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
        player?.pause()
        player = nil
        playing = false
    }
}

/// 完成页收尾（CompressToolView 扩展）：按用户选择保留或删除原始资产
extension CompressToolView {
    fileprivate func finishDone(deleteOriginals: Bool) {
        // 「保留」= 什么都不做；「删除」= 真删除原图（系统确认弹窗在完成态出现，不遮进度条）
        if deleteOriginals {
            Compressor.deleteOriginals(ids: picked.map { $0.id })
        }
        let pickedIDs = picked.map { $0.id }
        self.done = nil
        picked = []
        resultAssetIDs = []
        // 11-26：压缩产物已写回相册，清掉预览 mp4 与 picker 临时文件
        Compressor.cleanupTempFiles(itemIDs: pickedIDs, previewURL: previewVideoURL)
        previewVideoURL = nil
        dismiss()
    }
}

/// 压缩执行：
///   照片 → 读原图 → JPEG 重编码 → 存新资产；
///   视频 → 按媒体源转码（AVAssetExportSession 降码率 H.264）→ 存新视频资产。
/// Bug修复：此前视频也走 requestImage+jpegData，压出来的是视频当前帧的静态图片。
/// 压缩过程不动原图（删除由完成页按钮决定，避免系统确认弹窗盖进度条）。
enum Compressor {
    static func compress(items: [CompressToolView.PickedItem], quality: Double,
                         completed: @escaping @MainActor (Int, Int64, [String], URL?) -> Void) {
        // 11-26 真机修复：limited 权限下 PHPicker 不给 assetIdentifier，
        // MediaPickerSheet 走 itemProvider 兜底时 id 是 file:// 临时文件。
        // 这类 id 用 fetchAssets 永远查不到 → 什么都没压、完成页无源可播 → 永久转圈。
        let assetIDs = items.map { $0.id }.filter { !isFileBackedID($0) }
        let fileItems = items.filter { isFileBackedID($0.id) }
        let fetch = PHAsset.fetchAssets(withLocalIdentifiers: assetIDs, options: nil)
        var objects: [PHAsset] = []
        fetch.enumerateObjects { a, _, _ in objects.append(a) }
        Log.info("[Compressor] 输入 \(items.count) 项: 相册 \(objects.count), 临时文件 \(fileItems.count)")

        Task.detached(priority: .userInitiated) {
            var savedBytes: Int64 = 0
            var count = 0
            let manager = PHImageManager.default()

            // ---- 照片支路：读原始数据 → JPEG 重编码 ----
            // Bug教训：requestImage + PHImageManagerMaximumSize + .aspectFit 在 iOS 26
            // 返回屏幕点数大小的图（压缩输出跟着缩水）。改 requestImageDataAndOrientation
            // 拿原始文件数据再重编码，分辨率与压缩比都真实。
            let photoAssets = objects.filter { $0.mediaType == .image }
            var photoOutputs: [UIImage] = []
            for asset in photoAssets {
                let opts = PHImageRequestOptions()
                opts.isNetworkAccessAllowed = true
                opts.version = .current
                opts.deliveryMode = .highQualityFormat
                let img: UIImage? = await withCheckedContinuation { (cont: CheckedContinuation<UIImage?, Never>) in
                    manager.requestImageDataAndOrientation(
                        for: asset, options: opts) { data, _, orientation, _ in
                        // requestImageDataAndOrientation 返回已应用 EXIF 方向的原始数据
                        guard let data else { cont.resume(returning: nil); return }
                        cont.resume(returning: UIImage(data: data))
                    }
                }
                guard let img else { continue }
                if let data = img.jpegData(compressionQuality: quality),
                   let reencoded = UIImage(data: data) {
                    photoOutputs.append(reencoded)
                    let origin = items.first { $0.id == asset.localIdentifier }?.bytes ?? 0
                    savedBytes += max(0, origin - Int64(data.count))
                    count += 1
                }
            }
            // limited 权限兜底：picker 给的临时图片文件，直接读盘重编码
            for item in fileItems where !item.isVideo {
                guard let url = URL(string: item.id),
                      let data = try? Data(contentsOf: url),
                      let img = UIImage(data: data),
                      let encoded = img.jpegData(compressionQuality: quality),
                      let reencoded = UIImage(data: encoded) else { continue }
                photoOutputs.append(reencoded)
                savedBytes += max(0, item.bytes - Int64(encoded.count))
                count += 1
            }

            // ---- 视频支路：转码降码率 ----
            var videoURLs: [URL] = []
            for asset in objects.filter({ $0.mediaType == .video }) {
                // iCloud / 慢动作视频 requestAVAsset 返回 AVComposition，
                // 只取 (avAsset as? AVURLAsset)?.url 会拿到 nil → 转码直接失败。
                // 现在把 AVAsset 整体交给 ExportSession（它原生支持 composition）。
                let avAsset: AVAsset? = await withCheckedContinuation { cont in
                    let opts = PHVideoRequestOptions()
                    opts.isNetworkAccessAllowed = true
                    opts.deliveryMode = .automatic
                    opts.version = .current
                    PHImageManager.default().requestAVAsset(forVideo: asset, options: opts) { a, _, info in
                        if a == nil { Log.warn("[Compressor] requestAVAsset 失败: \(String(describing: info))") }
                        cont.resume(returning: a)
                    }
                }
                guard let avAsset else { continue }
                if let (url, size) = await transcodeVideo(avAsset, quality: quality) {
                    videoURLs.append(url)
                    let origin = items.first { $0.id == asset.localIdentifier }?.bytes ?? 0
                    savedBytes += max(0, origin - size)
                    count += 1
                }
            }
            // limited 权限兜底：picker 给的临时视频文件
            for item in fileItems where item.isVideo {
                guard let url = URL(string: item.id) else { continue }
                if let (outURL, size) = await transcodeVideo(AVURLAsset(url: url), quality: quality) {
                    videoURLs.append(outURL)
                    savedBytes += max(0, item.bytes - size)
                    count += 1
                }
            }
            Log.info("[Compressor] 转码结果: 照片 \(photoOutputs.count), 视频 \(videoURLs.count)")

            // ---- 写回相册（照片+视频一次事务）----
            var outputIDs: [String] = []
            if photoOutputs.isEmpty && videoURLs.isEmpty {
                Log.warn("[Compressor] 没有任何压缩产物，跳过写回")
            } else {
            do {
                // 用 placeholder 占位符直接拿到新资产的 localIdentifier（比事后按时间倒查可靠：
                // 模拟器/iCloud 环境下 creationDate 索引延迟会让「最近创建」查询漏掉刚写的资产）
                var newIDs: [String] = []
                try await PHPhotoLibrary.shared().performChanges {
                    for img in photoOutputs {
                        let req: PHAssetChangeRequest = .creationRequestForAsset(from: img)
                        if let placeholder = req.placeholderForCreatedAsset {
                            newIDs.append(placeholder.localIdentifier)
                        }
                    }
                    for url in videoURLs {
                        if let req: PHAssetChangeRequest = .creationRequestForAssetFromVideo(atFileURL: url),
                           let placeholder = req.placeholderForCreatedAsset {
                            newIDs.append(placeholder.localIdentifier)
                        }
                    }
                }
                outputIDs = newIDs
                Log.info("[Compressor] 写回成功: \(outputIDs.count) 个资产")
            } catch {
                Log.error("[Compressor] 写回失败: \(error.localizedDescription)")
            }
            }
            // 11-26：把第一个视频的产物 mp4 URL 传出去供完成页直接播放。
            // 即使写回相册失败也保留，完成页仍有源可播。
            let previewURL = videoURLs.first
            Log.info("[Compressor] 回调完成页: previewURL=\(previewURL?.lastPathComponent ?? "nil")")
            await MainActor.run { completed(count, savedBytes, outputIDs, previewURL) }
        }
    }

    /// id 是否来自 picker 的 itemProvider 兜底（limited 权限下的 file:// 临时文件）
    private static func isFileBackedID(_ id: String) -> Bool { id.hasPrefix("file://") }

    /// 压缩产物放 Application Support 而非 temporaryDirectory。
    /// 真机上临时目录在切后台 / 低存储时会被系统回收，完成页预览就永远加载不出来。
    private static func previewOutputURL() -> URL? {
        let fm = FileManager.default
        guard let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        let dir = base.appendingPathComponent("CompressPreviews", isDirectory: true)
        if !fm.fileExists(atPath: dir.path) {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir.appendingPathComponent(UUID().uuidString).appendingPathExtension("mp4")
    }

    /// 完成页退出时清理压缩预览产物 + picker 临时文件
    static func cleanupTempFiles(itemIDs: [String], previewURL: URL?) {
        let fm = FileManager.default
        for id in itemIDs where isFileBackedID(id) {
            if let url = URL(string: id) { try? fm.removeItem(at: url) }
        }
        if let previewURL { try? fm.removeItem(at: previewURL) }
        if let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            let dir = base.appendingPathComponent("CompressPreviews", isDirectory: true)
            if let contents = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
                for url in contents { try? fm.removeItem(at: url) }
            }
        }
    }

    /// 视频转码：接收任意 AVAsset（AVURLAsset / AVComposition 均可），
    /// 经 AVAssetExportSession 导出 H.264 mp4 到 Application Support，
    /// 返回 (产物 URL, 压缩后字节数)。
    private static func transcodeVideo(_ asset: AVAsset, quality: Double) async -> (URL, Int64)? {
        // 按压缩强度选导出预设（轻度≈720p / 中度≈540p / 深度≈480p）
        let preferred: String
        switch quality {
        case ..<0.5: preferred = AVAssetExportPreset960x540
        case ..<0.62: preferred = AVAssetExportPreset640x480
        default: preferred = AVAssetExportPreset1280x720
        }
        // iCloud / 慢动作生成的 AVComposition 可能不支持首选 preset，失败降级重试一次
        for (attempt, preset) in [preferred, AVAssetExportPresetMediumQuality].enumerated() {
            guard let outURL = previewOutputURL() else { return nil }
            guard let session = AVAssetExportSession(asset: asset, presetName: preset) else {
                Log.warn("[Compressor] preset 不可用: \(preset)")
                continue
            }
            session.outputURL = outURL
            session.outputFileType = .mp4
            session.shouldOptimizeForNetworkUse = true
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                session.exportAsynchronously { cont.resume() }
            }
            if session.status == .completed,
               FileManager.default.fileExists(atPath: outURL.path),
               let attrs = try? FileManager.default.attributesOfItem(atPath: outURL.path),
               let size = attrs[.size] as? Int64, size > 0 {
                return (outURL, size)
            }
            Log.warn("[Compressor] 转码失败(preset=\(preset), 第\(attempt + 1)次): \(session.error?.localizedDescription ?? "unknown")")
            try? FileManager.default.removeItem(at: outURL)
        }
        return nil
    }

    /// 完成页「删除原始照片/视频」回调：把原资产真正从相册删除。
    /// 系统会弹「允许…删除这些照片？」确认框（在完成页点击，不会遮住压缩进度条）；
    /// 用户确认后原图进入「最近删除」相簿，不再是「已隐藏」。
    static func deleteOriginals(ids: [String]) {
        let fetch = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
        guard fetch.count > 0 else { return }
        PHPhotoLibrary.requestAuthorization(for: .readWrite) { _ in
            Task.detached(priority: .userInitiated) {
                do {
                    try await PHPhotoLibrary.shared().performChanges {
                        PHAssetChangeRequest.deleteAssets(fetch)
                    }
                } catch {
                    Log.error("[Compressor] 删除原图失败: \(error.localizedDescription)")
                }
            }
        }
    }

    /// 查回最近创建的 n 个资产 id（完成页缩略图用；照片/视频都查）
    private static func fetchRecentIDs(count: Int) async -> [String] {
        guard count > 0 else { return [] }
        var ids: [String] = []
        // 分别查照片与视频各取一半配额，再按时间合并（fetchAssets 无「全部类型」重载）
        let opts = PHFetchOptions()
        opts.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        opts.fetchLimit = count
        let photos = PHAsset.fetchAssets(with: .image, options: opts)
        photos.enumerateObjects { a, _, _ in ids.append(a.localIdentifier) }
        let videos = PHAsset.fetchAssets(with: .video, options: opts)
        videos.enumerateObjects { a, _, _ in ids.append(a.localIdentifier) }
        // 去重后截取（两种类型各自倒序，合并结果近似最近创建）
        return Array(NSOrderedSet(array: ids).array.compactMap { $0 as? String }.prefix(count))
    }
}

