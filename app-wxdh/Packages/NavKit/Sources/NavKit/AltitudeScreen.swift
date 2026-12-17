import CoreLocation
import SwiftUI

/// 海拔：对齐原型 alt-page-v14（R-028/029/030/031）
/// 结构：渐变 hero 区（eef8f1→e3f2e8 + 远山插画）+「当前位置海拔」+ 68pt 大数字 +
/// 状态注记 → alt-content：位置行（图标卡 + 地名 + 重新定位圆钮）→ 经纬度行
/// （上分隔线 + 复制按钮）→ 主按钮「记录这一刻」→ 次链接「我的海拔记录」。
struct AltitudeScreen: View {
    @ObservedObject var model: NavAppModel
    @State private var showRecordSheet = false
    @State private var showHistory = false
    @State private var note = ""
    @State private var copied = false
    /// 【Bug 行43】重新定位的可见反馈：旋转动画 + 完成闪绿
    @State private var locating = false
    @State private var refreshedFlash = false
    @State private var refreshSpin: Double = 360
    /// 未订阅时锁定数据展示（对齐原型 alt-page-v14 锁定态）：
    /// 大数字显示「——」占位，胶囊标签为固定 slogan，不暴露真实海拔/更新时间
    private var locked: Bool { !model.isUnlocked }
    // 【Bug 行39】记录刷新已改由 NavStores.altitudeRecords @Published + objectWillChange
    // 转发驱动，不再需要手动刷新令牌

    private var snapshot: LocationSnapshot? { model.location.snapshot }

    var body: some View {
        ZStack {
            // 原型 alt-page：#f6faf7 底色
            Color(hex: "F6FAF7").ignoresSafeArea()

            VStack(spacing: 0) {
                hero
                if locked {
                    // v0.36.2 原型 member-unlock-dock：固定在 tab 栏上方，不随页面滚动
                    Spacer(minLength: 0)
                    MemberUnlockDock(background: Color(hex: "F6FAF7")) { _ = model.requireMembership() }
                } else {
                    ScrollView {
                        content
                            .padding(.horizontal, 20)
                            .padding(.top, 20)
                            .padding(.bottom, 24)
                    }
                }
            }
        }
        .task {
            // 锁定态不请求定位（数据已锁，不浪费定位调用）；解锁进入后若无快照再定位
            if !locked, snapshot == nil { await model.locate() }
        }
        .sheet(isPresented: $showRecordSheet) { recordSheet }
        .sheet(isPresented: $showHistory) { historySheet }
        // 未解锁时连续停留 10 秒自动提醒（关闭订阅页后重新计时）
        .autoPaywallReminder(active: locked)
    }

    // MARK: - Hero 区（alt-hero：实景照片 + 大读数，对齐原型 alt-page-v14）

    private var hero: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, 20)
                .padding(.top, 8)

            Spacer(minLength: 10)

            // alt-reading-label
            Text("当前位置海拔")
                .font(.system(size: 17))
                .foregroundStyle(Color(hex: "38624F"))

            // alt-number：68pt 大数字 + 米（深绿 #164E38）。
            // 锁定态 = 原型 alt-number-empty：占位横线（23×3 圆角胶囊 #73998b）+「米」
            HStack(alignment: .center, spacing: 9) {
                if locked {
                    // alt-reading-placeholder：短横线占位，不暴露真实海拔
                    Capsule()
                        .fill(Color(hex: "73998B"))
                        .frame(width: 23, height: 3)
                } else {
                    Text(altitudeText)
                        .font(.system(size: 68, weight: .semibold, design: .default))
                        .monospacedDigit()
                        .foregroundStyle(Color(hex: "164E38"))
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                }
                Text("米")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(Color(hex: "164E38").opacity(0.85))
            }
            .padding(.top, 9)

            // 原型 alt-reading-lock：46×46 白底描边圆形徽章 + 金色挂锁（未订阅时显示）；
            // 【2026-12-17】徽章可点击：与底部解锁坞同通道 requireMembership 弹订阅页
            if locked {
                Button {
                    _ = model.requireMembership()
                } label: {
                    ZStack {
                        Circle()
                            .fill(Color.white.opacity(0.72))
                        Circle()
                            .strokeBorder(Color(hex: "DAE7DE"), lineWidth: 1)
                        // 原型 alt-reading-lock：lucide lock-keyhole 23pt stroke 1.8 #b38342
                        LockKeyholeIcon(color: Color(hex: "B38342"), strokeWidth: 1.8)
                            .frame(width: 23, height: 23)
                    }
                    .frame(width: 46, height: 46)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.top, 17)
                // 【2026-12-08 反馈】徽章整体下移，离数字读数远一些
                .offset(y: 22)
                .accessibilityLabel("海拔读数已锁定，点击解锁")
            } else {
                // alt-reading-note：胶囊标签「更新于 09月29日 14:32」
                Text(readingNote)
                    .font(.system(size: 14))
                    .foregroundStyle(Color(hex: "2F5B43"))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .background(Color(hex: "F6FAF7").opacity(0.85), in: Capsule())
                    .padding(.top, 6)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 330)
        .frame(maxWidth: .infinity, alignment: .top)
        .background(
            // alt-scene-photo：远山与云海实景，顶部对齐铺满 hero，底部渐隐进页面底色。
            // 【2026-12-08 反馈】背景偏实、下半白色渐变过重：照片降透明度 0.62 + blur 6 虚化，
            // 白色渐隐层收窄（0.72→0.60 起、峰值 0.55→0.35），露出更多照片纹理
            ZStack(alignment: .top) {
                if let ui = BundleImageLoader.uiImage(named: "assets/alt-hero-photo.jpg") {
                    Image(uiImage: ui)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .opacity(0.62)
                        .blur(radius: 6)
                        .padding(.horizontal, -12)   // blur 边缘发虚出血，避免两侧露底
                } else {
                    LinearGradient(colors: [Color(hex: "EEF8F1"), Color(hex: "DCEBE4")],
                                   startPoint: .top, endPoint: .bottom)
                }
                LinearGradient(stops: [
                    .init(color: Color(hex: "F6FAF7").opacity(0), location: 0),
                    .init(color: Color(hex: "F6FAF7").opacity(0), location: 0.60),
                    .init(color: Color(hex: "F6FAF7").opacity(0.35), location: 0.82),
                    .init(color: Color(hex: "F6FAF7"), location: 1),
                ], startPoint: .top, endPoint: .bottom)
            }
            .ignoresSafeArea(edges: .top)
            // 【修复·页面中部横线】竖版大图 .fill 按宽撑满后高度超出 hero 330pt 边界，
            // 未裁剪时图片下边缘在内容区中部露出一条 blur 接缝——裁回 hero 边界内
            .clipped()
        )
    }

    private var header: some View {
        HStack {
            Text("海拔")
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(Color(hex: "193E30"))
            Spacer()
            // 页头「我的 / 会员」白胶囊（与导航/天气页统一组件，原型 gentle-account）
            AccountMemberCapsule(model: model)
        }
    }

    private var altitudeText: String {
        // 解锁态才有数字；锁定态由 hero 的占位横线呈现（原型 alt-number-empty）
        guard !locked, let snapshot else { return "——" }
        let value = Int(snapshot.altitude.rounded())
        // 原型 toLocaleString('en-US')：千分位
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        return formatter.string(from: NSNumber(value: value)) ?? "\(value)"
    }

    private var readingNote: String {
        // 锁定态：固定 slogan（原型 alt-reading-note 锁定时文案）
        guard !locked else { return "每一段旅程，都值得记录" }
        guard let snapshot else { return "每一段旅程，都值得记录" }
        if model.location.authState.isUsable {
            return "更新于 \(NavFormat.clock(snapshot.timestamp))"
        }
        return "定位未更新 · 上次数据 \(NavFormat.clock(snapshot.timestamp))"
    }

    // MARK: - 内容区（alt-content）

    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            // 位置行（alt-position：图标卡 + 标题 + 重新定位圆钮）
            HStack(spacing: 10) {
                Image(systemName: "mappin.and.ellipse")
                    .font(.system(size: 20))
                    .foregroundStyle(Color(hex: "18704E"))
                    .frame(width: 42, height: 46)
                    .background(Color(hex: "E3F1E8"), in: RoundedRectangle(cornerRadius: 13, style: .continuous))

                VStack(alignment: .leading, spacing: 5) {
                    Text(placeText)
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(Color(hex: "193E30"))
                        .lineLimit(1)
                    // 【Bug 行43】副行显示位置概要（地名全称/精度），不再固定「当前位置」
                    Text(placeSummaryText)
                        .font(.system(size: 14))
                        .foregroundStyle(Color(hex: "536F60"))
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                // 【Bug 行43】重新定位按钮：加载旋转动画 + 完成反馈（此前点击无响应感）
                Button {
                    guard !locating else { return }
                    locating = true
                    Task {
                        await model.locate()
                        // 短暂保留旋转动画，让用户看到刷新完成的过渡
                        try? await Task.sleep(nanoseconds: 400_000_000)
                        locating = false
                        refreshedFlash = true
                        try? await Task.sleep(nanoseconds: 900_000_000)
                        refreshedFlash = false
                    }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 18))
                        .foregroundStyle(refreshedFlash ? Color(hex: "087F5B") : Color(hex: "236949"))
                        .frame(width: 44, height: 44)
                        .background(Color.white, in: Circle())
                        .overlay(Circle().strokeBorder(refreshedFlash ? Color(hex: "087F5B") : Color(hex: "DBE9DF"),
                                                        lineWidth: 1))
                        .rotationEffect(.degrees(locating ? refreshSpin : 0))
                        .animation(locating
                                   ? .linear(duration: 0.9).repeatForever(autoreverses: false)
                                   : .easeOut(duration: 0.25),
                                   value: locating)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(locating ? "正在重新定位" : "重新定位")
            }
            .padding(.bottom, 23)

            // 经纬度行（outdoor-coordinates：上分隔线 + 复制按钮）
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("经纬度")
                        .font(.system(size: 14))
                        .foregroundStyle(Color(hex: "506C5B"))
                    Text(coordinateText)
                        .font(.system(size: 16, weight: .medium, design: .monospaced))
                        .foregroundStyle(Color(hex: "224E38"))
                        .textSelection(.enabled)
                }
                Spacer(minLength: 8)
                Button {
                    copyCoordinates()
                } label: {
                    Text(copied ? "已复制" : "复制")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Color(hex: "076447"))
                        .frame(minWidth: 48)
                        .frame(height: 44)
                        .background(Color(hex: "E4F2E9"), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(snapshot == nil)
                .opacity(snapshot == nil ? 0.5 : 1)
            }
            .padding(.vertical, 13)
            .overlay(alignment: .top) {
                Rectangle().fill(Color(hex: "DCE9DF")).frame(height: 1)
            }
            .padding(.bottom, 18)

            // 主按钮「记录这一刻」（alt-record-button）
            Button {
                note = ""
                showRecordSheet = true
            } label: {
                Label("记录这一刻", systemImage: "square.and.pencil")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(snapshot == nil ? Color(hex: "687E70") : .white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 54)
                    .background(
                        RoundedRectangle(cornerRadius: 15, style: .continuous)
                            .fill(snapshot == nil ? Color(hex: "D9E5DD") : Color(hex: "087F5B"))
                    )
            }
            .buttonStyle(.plain)
            .disabled(snapshot == nil)
            .padding(.bottom, 6)

            // 次链接「我的海拔记录」（alt-record-link）
            Button {
                showHistory = true
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 17))
                    Text("我的海拔记录")
                        .font(.system(size: 17))
                    Spacer()
                    Text(recordCountText)
                        .font(.system(size: 14))
                        .foregroundStyle(Color(hex: "526F5D"))
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color(hex: "526F5D").opacity(0.7))
                }
                .foregroundStyle(Color(hex: "26553E"))
                .frame(height: 62)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(Color(hex: "DFEBE2")).frame(height: 1)
                }
            }
            .buttonStyle(.plain)

            Text("海拔为设备定位返回值，受遮挡与天气影响存在误差；本 App 不提供气压、含氧量等专业仪表数据。")
                .font(.system(size: 13))
                .foregroundStyle(Color(hex: "617569"))
                .multilineTextAlignment(.center)
                .lineSpacing(3)
                .frame(maxWidth: .infinity)
                .padding(.top, 14)
        }
    }

    private var recordCountText: String {
        model.stores.altitudeRecords.isEmpty ? "暂无记录" : "\(model.stores.altitudeRecords.count) 条"
    }

    private var placeText: String {
        guard let snapshot else { return "位置暂不可用" }
        return snapshot.place.name.isEmpty ? "当前位置" : snapshot.place.name
    }

    /// 【Bug 行43】位置概要：地名全称（市/区）或坐标（反编码缺失时）
    private var placeSummaryText: String {
        guard let snapshot else { return "等待定位…" }
        let place = snapshot.place
        if !place.city.isEmpty || !place.district.isEmpty {
            return [place.city, place.district].filter { !$0.isEmpty }.joined(separator: " · ")
        }
        if !place.address.isEmpty { return place.address }
        return NavFormat.coordinate(snapshot.latitude, snapshot.longitude)
    }

    private var coordinateText: String {
        guard let snapshot else { return "暂不可用" }
        return NavFormat.coordinate(snapshot.latitude, snapshot.longitude)
    }

    private func copyCoordinates() {
        guard let snapshot else { return }
        UIPasteboard.general.string = NavFormat.coordinate(snapshot.latitude, snapshot.longitude)
        copied = true
        Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            copied = false
        }
    }

    // MARK: - 记录 sheet

    private var recordSheet: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                if let snapshot {
                    // alt-record-preview：预览卡
                    HStack(spacing: 15) {
                        Image(systemName: "mountain.2.fill")
                            .font(.system(size: 22))
                            .foregroundStyle(Color(hex: "346547"))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(String(format: "%.0f 米", snapshot.altitude))
                                .font(.system(size: 28, weight: .semibold))
                                .foregroundStyle(Color(hex: "193E30"))
                            Text(NavFormat.clock(snapshot.timestamp))
                                .font(.system(size: 14))
                                .foregroundStyle(Color(hex: "486557"))
                        }
                        Spacer()
                    }
                    .padding(17)
                    .background(Color(hex: "E5F3EA"), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                Text("备注（选填，最多 80 字）")
                    .font(.system(size: 15))
                    .foregroundStyle(Color(hex: "526F5D"))
                TextField("给这次记录写一句话", text: $note, axis: .vertical)
                    .font(.system(size: 16))
                    .lineLimit(2...4)
                    .padding(12)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color(hex: "C9DFD1"), lineWidth: 1)
                    }
                    .onChange(of: note) { value in
                        if value.count > 80 { note = String(value.prefix(80)) }
                    }
                Text("自动保存时间、位置与坐标，仅存本机。")
                    .font(.system(size: 13))
                    .foregroundStyle(Color(hex: "526F5D"))
                Button {
                    saveRecord()
                } label: {
                    Label("保存记录", systemImage: "square.and.arrow.down")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                        .background(Color(hex: "087F5B"), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(snapshot == nil)
                Spacer()
            }
            .padding(22)
            .background(Color(hex: "F6FAF7"))
            .navigationTitle("记录这一刻")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { showRecordSheet = false }
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func saveRecord() {
        guard let snapshot else { return }
        let record = NavStores.AltitudeRecord(
            id: UUID().uuidString,
            altitude: snapshot.altitude,
            latitude: snapshot.latitude,
            longitude: snapshot.longitude,
            note: note.trimmingCharacters(in: .whitespacesAndNewlines),
            createdAt: Date())
        if model.stores.addAltitudeRecord(record) {
            // 【Bug 行39】@Published 变更经 objectWillChange 转发自动刷新 UI
            showRecordSheet = false
        }
    }

    // MARK: - 历史 sheet

    private var historySheet: some View {
        NavigationStack {
            Group {
                if model.stores.altitudeRecords.isEmpty {
                    VStack(spacing: 14) {
                        Image(systemName: "mountain.2")
                            .font(.system(size: 36))
                            .foregroundStyle(Color(hex: "47765C"))
                        Text("还没有海拔记录")
                            .font(.system(size: 19, weight: .semibold))
                            .foregroundStyle(Color(hex: "193E30"))
                        Text("在海拔页点击「记录这一刻」。")
                            .font(.system(size: 15))
                            .foregroundStyle(Color(hex: "526F5D"))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        VStack(spacing: 14) {
                            ForEach(model.stores.altitudeRecords) { record in
                                // alt-saved：白卡记录条目
                                VStack(alignment: .leading, spacing: 5) {
                                    HStack(alignment: .firstTextBaseline) {
                                        Text(String(format: "%.0f", record.altitude))
                                            .font(.system(size: 27, weight: .semibold))
                                            .foregroundStyle(Color(hex: "193E30"))
                                        Text("米")
                                            .font(.system(size: 16))
                                            .foregroundStyle(Color(hex: "526F5D"))
                                        Spacer()
                                        Text("记录")
                                            .font(.system(size: 13))
                                            .foregroundStyle(Color(hex: "526F5D"))
                                    }
                                    Text(NavFormat.coordinate(record.latitude, record.longitude))
                                        .font(.system(size: 14, design: .monospaced))
                                        .foregroundStyle(Color(hex: "496452"))
                                    // 【Bug 行21】固定带日期（原来今天显示 HH:mm，跨天回看分不清）
                                    Text("保存于 \(NavFormat.dateTime(record.createdAt))")
                                        .font(.system(size: 14))
                                        .foregroundStyle(Color(hex: "496452"))
                                    if !record.note.isEmpty {
                                        Text(record.note)
                                            .font(.system(size: 15))
                                            .foregroundStyle(Color(hex: "193E30").opacity(0.85))
                                    }
                                    HStack {
                                        Text("\(NavFormat.dateTime(record.createdAt)) 保存")
                                            .font(.system(size: 13))
                                            .foregroundStyle(Color(hex: "526F5D"))
                                        Spacer()
                                        Button {
                                            model.stores.deleteAltitudeRecord(id: record.id)
                                        } label: {
                                            Image(systemName: "trash")
                                                .font(.system(size: 15))
                                                .foregroundStyle(Color(hex: "526F5D"))
                                                // 【Bug 行39】扩大点击热区：15pt 图标太小，
                                                // 真机上经常点不中表现为"删除没反应"
                                                .frame(width: 36, height: 36)
                                                .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                    }
                                    .padding(.top, 7)
                                    .overlay(alignment: .top) {
                                        Rectangle().fill(Color(hex: "EDF3EE")).frame(height: 1)
                                    }
                                }
                                .padding(16)
                                .background(Color.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                                        .strokeBorder(Color(hex: "D7E6DC"), lineWidth: 1)
                                }
                            }
                        }
                        .padding(16)
                        .padding(.bottom, 20)
                    }
                }
            }
            .background(Color(hex: "F6FAF7"))
            .navigationTitle("我的海拔记录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { showHistory = false }
                }
            }
        }
    }
}

// MARK: - hero 实景图加载（主 bundle 相对路径；NavKit 无法访问 BaseComponents 的 internal AssetImage）

private enum BundleImageLoader {
    static func uiImage(named path: String) -> UIImage? {
        guard let url = Bundle.main.resourceURL?.appendingPathComponent(path) else { return nil }
        return UIImage(contentsOfFile: url.path)
    }
}

