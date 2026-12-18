import CoreLocation
import CoreKit
import SwiftUI

/// 罗盘：对齐原型 classic-compass-view（R-024/025/026/027）
/// 结构：页头（罗盘 + 我的/会员）→ 视角切换 → 「手机当前朝向」→ 大号读数 →
/// 传统罗盘盘面（白面虚线内圈 40 刻度菱形双色指针）→ 地点/坐标 → 真北磁北 →
/// 提示文案 → 「方位设置与校准」按钮（弹校准面板）。
struct CompassScreen: View {
    @ObservedObject var model: NavAppModel
    /// 【修复·表盘不转】heading 挂在 LocationService（嵌套 ObservableObject）上，
    /// SwiftUI 不传播嵌套对象的 objectWillChange——只监听 model 时 heading 变化
    /// 到不了视图，表盘/读数永远静止。单独监听 location 服务。
    @ObservedObject private var location: LocationService
    @State private var style: Style = .classic
    @State private var showCalibration = false
    @State private var showHelp = false

    init(model: NavAppModel) {
        self.model = model
        self.location = model.location
        #if DEBUG
        // 联调/截图：COMPASS_DEBUG_HELP=1 直接展开使用说明弹窗
        if ProcessInfo.processInfo.environment["COMPASS_DEBUG_HELP"] == "1" {
            _showHelp = State(initialValue: true)
        }
        // 联调/截图：COMPASS_DEBUG_STYLE=fun 直达趣味主题分段
        // （沙盒 shell 下 env 注入不稳定时可用 UserDefaults(debug.compassStyle=fun) 等效）
        let styleRaw = ProcessInfo.processInfo.environment["COMPASS_DEBUG_STYLE"]
            ?? UserDefaults.standard.string(forKey: "debug.compassStyle")
        if let styleRaw, let s = Style(rawValue: styleRaw) {
            _style = State(initialValue: s)
        }
        #endif
    }

    enum Style: String, CaseIterable {
        case classic, fun
        /// 【R-079-01】文案统一：默认视图按钮与顶部标题、底部 Tab 一致显示「指南针」
        var title: String { self == .classic ? "指南针" : "趣味主题" }
    }

    private var heading: Double? { location.heading }
    private var snapshot: LocationSnapshot? { location.snapshot }

    /// heading 有效性：nil 或精度 <0 一律视为待校准（原型 valid:!y）
    private var headingValid: Bool {
        location.magneticHeading != nil || heading != nil
    }

    var body: some View {
        ZStack {
            // 原型 daily-compass：#f4f8f0 浅绿纸感底
            Color(hex: "F4F8F0").ignoresSafeArea()

            if !model.isUnlocked {
                // 锁定态 = 原型 compass-locked-view / fun-locked-view：
                // 保留页头 + 视角切换；classic 视图 = 表盘（中心径向柔光锁）+ 位置预览卡；
                // fun 视图 = 【R-079-02】1:1 对齐已解锁民俗日历骨架的三张可点锁定卡；
                // 无白卡、无按钮（按钮在底部 dock）
                VStack(spacing: 0) {
                    ScrollView {
                        VStack(spacing: 0) {
                            titleBar
                            stylePicker
                            if style == .classic {
                                lockedState
                            } else {
                                funLockedView
                            }
                        }
                        .padding(.horizontal, 20)
                    }
                    // v0.36.2 原型 member-unlock-dock：固定在 tab 栏上方，不随页面滚动
                    MemberUnlockDock(background: Color(hex: "F4F8F0")) { _ = model.requireMembership() }
                }
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        titleBar
                        stylePicker
                            .padding(.top, 6)
                        if style == .classic {
                            classicView
                        } else {
                            funView
                        }
                        helpButton
                            .padding(.top, 10)
                            .padding(.bottom, 18)
                    }
                    .padding(.horizontal, 20)
                }
            }
        }
        .onAppear {
            #if DEBUG
            // 联调/截图：debug.compassNoLocation=1 时不触发权限请求与 heading 更新
            //（模拟器 TCC grant 对新装包不生效，权限弹窗会盖住表盘无法截图验证布局）
            if UserDefaults.standard.bool(forKey: "debug.compassNoLocation") { return }
            #endif
            // 罗盘 heading 依赖 WhenInUse 权限：notDetermined 时先触发系统弹窗，
            // 否则 startUpdatingHeading 永远不回调（"原地转圈方向不动"的根因之一）
            if location.authState == .notDetermined {
                location.requestAuthorization()
            }
            location.startHeading()
        }
        .onDisappear { location.stopHeading() }
        // 未解锁时连续停留 10 秒自动提醒（关闭订阅页后重新计时）
        .autoPaywallReminder(active: !model.isUnlocked)
        .sheet(isPresented: $showCalibration) { calibrationSheet }
        // 使用说明：原型 help-dialog 自定义弹窗（白底圆角卡 + 左上标题/右上关闭叉 +
        // 三段正文 + 绿色「知道了」大按钮），非系统 alert
        .overlay { helpDialogOverlay }
    }

    // MARK: - 页头标题栏（罗盘 + 我的/会员白胶囊，与导航/海拔/天气统一）

    private var titleBar: some View {
        HStack {
            Text("指南针")
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(Color(hex: "193E30"))
            Spacer()
            AccountMemberCapsule(model: model)
        }
        .padding(.top, 6)
    }

    // MARK: - 使用说明弹窗（help-dialog）

    /// 遮罩 + 弹窗卡；点击遮罩也可关闭
    @ViewBuilder
    private var helpDialogOverlay: some View {
        if showHelp {
            ZStack {
                Color.black.opacity(0.42)
                    .ignoresSafeArea()
                    .onTapGesture { withAnimation(.easeOut(duration: 0.18)) { showHelp = false } }

                VStack(spacing: 0) {
                    // 头部：左上「使用说明」+ 右上关闭叉
                    HStack {
                        Text("使用说明")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(Color(hex: "1E3A2E"))
                        Spacer()
                        Button {
                            withAnimation(.easeOut(duration: 0.18)) { showHelp = false }
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(Color(hex: "6B7E74"))
                                .frame(width: 30, height: 30)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("关闭使用说明")
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 16)

                    // 头部与正文分隔线
                    Rectangle()
                        .fill(Color(hex: "EEF2EC"))
                        .frame(height: 1)

                    // 正文三段（原型 help-body：首段大字深色，后两段小字灰色）
                    VStack(alignment: .leading, spacing: 14) {
                        Text("传统指南针用于辨认手机朝向。趣味主题展示民俗日历中的方位，两者含义不同。")
                            .font(.system(size: 17, weight: .medium))
                            .foregroundStyle(Color(hex: "22392E"))
                            .lineSpacing(6)
                        Text("民俗文化，仅供娱乐；无科学预测依据，不代表吉凶，不作为出行决策依据。")
                            .font(.system(size: 14))
                            .foregroundStyle(Color(hex: "7A877D"))
                            .lineSpacing(4)
                        Text("水平持握设备，远离金属或磁性物品。")
                            .font(.system(size: 14))
                            .foregroundStyle(Color(hex: "7A877D"))
                            .lineSpacing(4)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 18)

                    // 「知道了」绿色大按钮
                    Button {
                        withAnimation(.easeOut(duration: 0.18)) { showHelp = false }
                    } label: {
                        Text("知道了")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 50)
                            .background(Color(hex: "1D6C4F"), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 18)
                }
                .background(Color.white, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .padding(.horizontal, 26)
            }
            .transition(.opacity)
        }
    }

    // MARK: - 视角切换（compass-view-switch）

    private var stylePicker: some View {
        HStack(spacing: 0) {
            ForEach(Style.allCases, id: \.self) { item in
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { style = item }
                } label: {
                    HStack(spacing: 6) {
                        if item == .fun {
                            Image(systemName: "sparkles")
                                .font(.system(size: 13))
                        }
                        Text(item.title)
                            .font(.system(size: 16, weight: style == item ? .semibold : .regular))
                    }
                    .foregroundStyle(style == item ? Color(hex: "247255") : Color(hex: "5A705A"))
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                    .background(
                        // 原型：选中白底圆角 13 + 轻投影
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .fill(style == item ? Color.white : .clear)
                            .shadow(color: style == item ? Color(hex: "375138").opacity(0.06) : .clear,
                                    radius: 4, y: 2)
                    )
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(style == item ? [.isSelected] : [])
            }
        }
        .padding(4)
        .background(Color(hex: "E6EFE5"), in: RoundedRectangle(cornerRadius: 17, style: .continuous))
        .padding(.top, 4)
        .padding(.bottom, 20)
    }

    // MARK: - 传统罗盘视图（classic-compass-view）

    private var classicView: some View {
        VStack(spacing: 0) {
            Text("手机当前朝向")
                .font(.system(size: 16))
                .foregroundStyle(Color(hex: "627862"))

            // 大号读数：方向名 30pt semibold + 度数 25pt（原型 h2 + span）
            HStack(alignment: .firstTextBaseline, spacing: 13) {
                Text(headingValid ? cardinalName(heading) : "请先校准")
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(Color(hex: "193E30"))
                Text(headingValid ? String(format: "%.0f°", heading ?? 0) : "")
                    .font(.system(size: 25, weight: .regular))
                    .foregroundStyle(Color(hex: "497D5E"))
            }
            .padding(.vertical, 9)

            TraditionalCompassDial(heading: heading, valid: headingValid)
                .frame(width: 300, height: 300)
                .padding(.vertical, 12)

            // 地点 + 坐标（outdoor-compass-place / coordinates）
            HStack(spacing: 6) {
                Image(systemName: "mappin.and.ellipse")
                    .font(.system(size: 14))
                Text(placeText)
                    .font(.system(size: 16))
                    .lineLimit(1)
            }
            .foregroundStyle(Color(hex: "3E6550"))
            .padding(.vertical, 5)

            Text(coordinateText)
                .font(.system(size: 14, weight: .medium, design: .monospaced))
                .foregroundStyle(Color(hex: "6B826D"))
                .padding(.top, 2)

            // 真北/磁北基线（classic-compass-baseline）
            Text(baselineText)
                .font(.system(size: 14))
                .foregroundStyle(Color(hex: "6B826D"))
                .padding(.top, 12)

            // 提示（classic-compass-tip）
            Text(tipText)
                .font(.system(size: 16))
                .foregroundStyle(Color(hex: "54705B"))
                .multilineTextAlignment(.center)
                .lineSpacing(4)
                .padding(.vertical, 18)

            // 方位设置与校准（daily-settings）
            Button {
                showCalibration = true
            } label: {
                Label("方位设置与校准", systemImage: "gearshape")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Color(hex: "41634F"))
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(Color(hex: "D5E4D3"), lineWidth: 1)
                    )
            }
            .buttonStyle(.plain)
            .padding(.top, 6)
        }
    }

    // MARK: - 趣味主题视图（fun-content-view）

    private var funView: some View {
        VStack(spacing: 14) {
            // 民俗日历头（fun-data-date + fun-lunar-date）
            HStack {
                Text(DateFormatter.dateString(Date()))
                    .font(.system(size: 19, weight: .medium))
                Spacer()
                Text("民俗日历")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color(hex: "856628"))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color(hex: "F6EFD8"), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
            Text(lunarSummary)
                .font(.system(size: 16))
                .foregroundStyle(Color(hex: "688064"))
                .frame(maxWidth: .infinity, alignment: .leading)

            // 主方位卡（fun-direction-feature：米黄底大字 + 右下山形曲线装饰）
            // 文字与装饰左右分列（HStack），修复原 ZStack 叠放时免责小字压在山形图上的重叠
            HStack(alignment: .bottom, spacing: 12) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 9) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 18))
                        Text("今日吉方")
                            .font(.system(size: 19, weight: .medium))
                    }
                    .foregroundStyle(Color(hex: "557848"))
                    Text(shanName(heading) + "方")
                        .font(.system(size: 44, weight: .semibold))
                        .foregroundStyle(Color(hex: "346547"))
                        .padding(.top, 14)
                    Text("依据传统二十四山方位划分；民俗文化内容，仅供娱乐，不作为出行决策依据。")
                        .font(.system(size: 13))
                        .foregroundStyle(Color(hex: "6B7965").opacity(0.85))
                        .padding(.top, 12)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                FunMountainArt()
                    .frame(width: 118, height: 92)
                    .padding(.bottom, 2)
            }
            .frame(maxWidth: .infinity, minHeight: 186, alignment: .bottomLeading)
            .padding(24)
            .background(Color(hex: "F9F9E9"), in: RoundedRectangle(cornerRadius: 25, style: .continuous))
            // 次方位对（fun-direction-pair：两白卡）
            HStack(spacing: 13) {
                funPairCard(title: "当前朝向", value: cardinalName(heading))
                funPairCard(title: "对向方位", value: oppositeCardinal(heading))
            }
        }
    }

    private func funPairCard(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.system(size: 16))
                .foregroundStyle(Color(hex: "6B7965"))
            Text(value)
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(Color(hex: "346547"))
                .padding(.top, 13)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(21)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    /// 山形曲线装饰（原型 svg path 1:1）
    private struct FunMountainArt: View {
        var body: some View {
            GeometryReader { geo in
                let w = geo.size.width, h = geo.size.height
                Path { p in
                    // M10 93Q49 13 74 48t58-27M-12 107Q36 52 63 73t65-3（viewBox 130x110）
                    p.move(to: CGPoint(x: w * 10 / 130, y: h * 93 / 110))
                    p.addQuadCurve(to: CGPoint(x: w * 74 / 130, y: h * 48 / 110),
                                   control: CGPoint(x: w * 49 / 130, y: h * 13 / 110))
                    p.addQuadCurve(to: CGPoint(x: w * 132 / 130, y: h * 21 / 110),
                                   control: CGPoint(x: w * 103 / 130, y: h * 41 / 110))
                    p.move(to: CGPoint(x: -w * 12 / 130, y: h * 107 / 110))
                    p.addQuadCurve(to: CGPoint(x: w * 63 / 130, y: h * 73 / 110),
                                   control: CGPoint(x: w * 36 / 130, y: h * 52 / 110))
                    p.addQuadCurve(to: CGPoint(x: w * 128 / 130, y: h * 70 / 110),
                                   control: CGPoint(x: w * 90 / 130, y: h * 86 / 110))
                }
                .stroke(Color(hex: "C5DCAF"), lineWidth: 16)
                Circle()
                    .fill(Color(hex: "EEC975"))
                    .frame(width: 26, height: 26)
                    .position(x: w * 91 / 130, y: h * 27 / 110)
            }
            .allowsHitTesting(false)
        }
    }

    // MARK: - 锁定态 classic 视图（原型 compass-locked-view：读数— + 表盘中央柔光锁 + 位置预览卡）
    /// 【R-079-02】表盘尺寸/位置与已解锁态完全一致（300×300，同垂直排布），消除切换跳动；
    /// 中心锁背景改为「中心向边缘渐淡至完全透明」的径向柔光（66% 宽，无实心圆边）；
    /// 🔒 下方显示「解锁实时朝向」；底部「当前位置」预览条右侧加轻量 🔒+箭头，整卡可点。

    private var lockedState: some View {
        // 原型 .compass-locked-view{display:block;text-align:center}
        VStack(spacing: 0) {
            // compass-reading：小字「手机当前朝向」+ 31pt 大读数「—」（h2 700 #164e38）
            VStack(spacing: 3) {
                Text("手机当前朝向")
                    .font(.system(size: 15))
                    .foregroundStyle(Color(hex: "63816D"))
                Text("—")
                    .font(.system(size: 31, weight: .bold))
                    .foregroundStyle(Color(hex: "164E38"))
            }
            .padding(.top, 10)
            .padding(.bottom, 3)

            // compass-dial-frame + compass-dial-lock：表盘上覆盖径向柔光 + 金锁 + 引导文案。
            // 【2026-12-17 R-079-02】柔光：198pt（66%）径向渐变 中心0.9→38% 0.72→70% 0.28→边缘全透明；
            // 锁 36pt（stroke 1.75）+ 13pt「解锁实时朝向」#536f5f；整圆热区可点弹订阅页
            ZStack {
                TraditionalCompassDial(heading: nil, valid: false, hideStatusText: true)
                    .frame(width: 300, height: 300)
                CompassDialLock { _ = model.requireMembership() }
            }
            .padding(.vertical, 12)

            // compass-location-card compass-location-preview：当前位置（整卡按钮 + 尾部锁/箭头）
            Button {
                _ = model.requireMembership()
            } label: {
                HStack(spacing: 11) {
                    Image(systemName: "mappin.and.ellipse")
                        .font(.system(size: 19))
                        .foregroundStyle(Color(hex: "688777"))
                    Text("当前位置")
                        .font(.system(size: 14.5, weight: .medium))
                        .foregroundStyle(Color(hex: "466655"))
                    Spacer()
                    // compass-preview-tail：金色小锁 14pt + 青灰箭头 16pt
                    HStack(spacing: 5) {
                        LockKeyholeIcon(color: Color(hex: "B38342"), strokeWidth: 1.8)
                            .frame(width: 14, height: 14)
                        LucideChevronRight()
                            .stroke(Color(hex: "89A395"),
                                    style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                            .frame(width: 16, height: 16)
                    }
                }
                .padding(.horizontal, 17)
                .padding(.vertical, 10)
                .frame(minHeight: 54)
                .background(Color(hex: "FAFCF8"), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color(hex: "DBE9DE"), lineWidth: 1))
                .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("解锁当前位置")
            .padding(.top, 5)
            .padding(.bottom, 14)
        }
        .frame(maxWidth: .infinity)
    }

    /// 原型 compass-dial-lock：径向柔光圆（198pt = 表盘 66%，中心 #edf5f0 0.9 渐淡至边缘
    /// 全透明、无硬边界）+ 金色挂锁 36pt +「解锁实时朝向」13pt。
    /// 【R-079-02】替换旧版 64% 实心浅圆样式；点击弹订阅页（整圆热区）
    private struct CompassDialLock: View {
        /// 点击动作（页面统一传 model.requireMembership）
        let action: () -> Void

        var body: some View {
            Button(action: action) {
                VStack(spacing: 6) {
                    LockKeyholeIcon(color: Color(hex: "B38342"), strokeWidth: 1.75)
                        .frame(width: 36, height: 36)
                    Text("解锁实时朝向")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Color(hex: "536F5F"))
                }
                .frame(width: 198, height: 198)
                .background(
                    // 由中心向边缘渐淡至完全透明的径向柔光（原型 ::before radial-gradient）
                    RadialGradient(stops: [
                        .init(color: Color(hex: "EDF5F0").opacity(0.9), location: 0),
                        .init(color: Color(hex: "F1F8F3").opacity(0.72), location: 0.38),
                        .init(color: Color(hex: "F5FAF6").opacity(0.28), location: 0.70),
                        .init(color: Color(hex: "F5FAF6").opacity(0), location: 1),
                    ], center: .center, startRadius: 0, endRadius: 99)
                )
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("解锁实时朝向")
        }
    }

    // MARK: - 锁定态趣味主题视图（原型 fun-locked-view：1:1 对齐已解锁民俗日历骨架）
    /// 【R-079-02】不再使用指南针表盘；顶部日期+「民俗日历」标、副行「民俗方位 · 每日更新」、
    /// 可点「喜神方位」主卡（山水太阳插画 + 🔒「解锁今日方位」CTA）、
    /// 可点「福神方位」「财神方位」双列锁定卡（含占位条 mask）+ 底部民俗免责声明。

    private var funLockedView: some View {
        VStack(spacing: 0) {
            // fun-data-date：日期 + 「民俗日历」米黄标（与已解锁态同款）
            HStack {
                Text(DateFormatter.dateString(Date()))
                    .font(.system(size: 19, weight: .medium))
                Spacer()
                Text("民俗日历")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color(hex: "856628"))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color(hex: "F6EFD8"), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
            // fun-lunar-date 副行（锁定态固定「民俗方位 · 每日更新」）
            Text("民俗方位 · 每日更新")
                .font(.system(size: 16))
                .foregroundStyle(Color(hex: "688064"))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 10)
                .padding(.bottom, 20)

            // 喜神方位主卡（fun-direction-feature fun-locked-feature）
            Button {
                _ = model.requireMembership()
            } label: {
                ZStack(alignment: .bottomTrailing) {
                    VStack(alignment: .leading, spacing: 0) {
                        // fun-locked-feature-head
                        HStack(spacing: 9) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 18))
                            Text("喜神方位")
                                .font(.system(size: 19))
                        }
                        .foregroundStyle(Color(hex: "557848"))
                        // fun-locked-hero-cta：白底胶囊 CTA（金渐变圆锁 + 文案）
                        HStack(spacing: 10) {
                            // fun-lock-icon：36pt 金渐变圆底 + 19pt 锁
                            ZStack {
                                Circle()
                                    .fill(LinearGradient(colors: [Color(hex: "FFF8E8"), Color(hex: "F7E4BC")],
                                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                                Circle()
                                    .strokeBorder(Color(hex: "EDD3A1"), lineWidth: 1)
                                LockKeyholeIcon(color: Color(hex: "A76F28"), strokeWidth: 1.85)
                                    .frame(width: 19, height: 19)
                            }
                            .frame(width: 36, height: 36)
                            Text("解锁今日方位")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(Color(hex: "2C5940"))
                        }
                        .padding(.leading, 10)
                        .padding(.trailing, 16)
                        .padding(.vertical, 9)
                        .background(
                            LinearGradient(colors: [Color.white.opacity(0.92), Color(hex: "FCFCF4").opacity(0.86)],
                                           startPoint: .top, endPoint: .bottom),
                            in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(Color(hex: "E6E4CB"), lineWidth: 1))
                        .shadow(color: Color(hex: "2D543A").opacity(0.06), radius: 18, x: 0, y: 6)
                        .padding(.top, 24)
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    FunMountainArt()
                        .frame(width: 130, height: 110)
                }
                .frame(maxWidth: .infinity, minHeight: 186, alignment: .topLeading)
                .padding(24)
                .background(Color(hex: "F9F9E9"), in: RoundedRectangle(cornerRadius: 25, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 25, style: .continuous)
                    .strokeBorder(Color(hex: "ECECD5"), lineWidth: 1))
                .shadow(color: Color(hex: "2D543A").opacity(0.045), radius: 16, x: 0, y: 4)
                .contentShape(RoundedRectangle(cornerRadius: 25, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("解锁今日喜神方位")

            // 福神/财神双列锁定卡（fun-direction-pair fun-locked-pair-card）
            HStack(spacing: 13) {
                funLockedPairCard(title: "福神方位", a11y: "解锁今日福神方位")
                funLockedPairCard(title: "财神方位", a11y: "解锁今日财神方位")
            }
            .padding(.top, 14)

            // 民俗免责声明（daily-disclaimer）
            Text("民俗文化，仅供娱乐；无科学预测依据，不代表吉凶，不作为出行决策依据。")
                .font(.system(size: 14))
                .foregroundStyle(Color(hex: "606D56"))
                .lineSpacing(5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 2)
                .padding(.top, 14)
                .padding(.bottom, 18)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// 福神/财神锁定卡：白底 22 圆角 + 标题行（字 + 28pt 米黄圆锁徽章）+ 底部占位条
    private func funLockedPairCard(title: String, a11y: String) -> some View {
        Button {
            _ = model.requireMembership()
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(title)
                        .font(.system(size: 16))
                        .foregroundStyle(Color(hex: "6B7965"))
                    Spacer(minLength: 6)
                    // fun-pair-lock-badge：28pt 米黄圆底 + 14pt 金锁
                    ZStack {
                        Circle()
                            .fill(Color(hex: "FDF6E6"))
                        Circle()
                            .strokeBorder(Color(hex: "EFDCB6"), lineWidth: 1)
                        LockKeyholeIcon(color: Color(hex: "B38342"), strokeWidth: 1.85)
                            .frame(width: 14, height: 14)
                    }
                    .frame(width: 28, height: 28)
                }
                // fun-pair-mask：占位渐变条（隐藏方位值）
                Capsule()
                    .fill(LinearGradient(colors: [Color(hex: "DDECE1"), Color(hex: "EEF5EF")],
                                         startPoint: .leading, endPoint: .trailing))
                    .frame(width: 58, height: 12)
                    .padding(.top, 22)
                Spacer(minLength: 0)
            }
            .padding(.leading, 18)
            .padding(.trailing, 18)
            .padding(.top, 20)
            .padding(.bottom, 21)
            .frame(maxWidth: .infinity, minHeight: 118, alignment: .topLeading)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Color(hex: "DFECE3"), lineWidth: 1))
            .shadow(color: Color(hex: "164E38").opacity(0.04), radius: 12, x: 0, y: 3)
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(a11y)
    }

    // MARK: - 校准面板（方位设置与校准）

    private var calibrationSheet: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("校准指南针")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(Color(hex: "193E30"))
                    Text("将设备画「8」字缓慢转动 3-5 圈，远离磁铁、金属与电子设备，然后回到指南针查看方位。")
                        .font(.system(size: 15))
                        .foregroundStyle(Color(hex: "54705B"))
                        .lineSpacing(4)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(hex: "FFF8E8"), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color(hex: "E8D5A8"), lineWidth: 1)
                }

                VStack(alignment: .leading, spacing: 8) {
                    calibrateRow("真北（GPS 航向）",
                                 heading.map { String(format: "%.1f°", $0) } ?? "—")
                    calibrateRow("磁北（磁力计）",
                                 location.magneticHeading.map { String(format: "%.1f°", $0) } ?? "—")
                    calibrateRow("北向基准", baselineText)
                }
                .padding(16)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                Button {
                    location.startHeading()
                } label: {
                    Label("重新获取方位", systemImage: "arrow.triangle.2.circlepath")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 54)
                        .background(Color(hex: "087F5B"), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                }
                .buttonStyle(.plain)

                Text("水平持握设备，远离金属或磁性物品；真北需要定位服务返回航向，室内或信号弱时以磁北为准。")
                    .font(.system(size: 13))
                    .foregroundStyle(Color(hex: "69785E"))
                    .lineSpacing(3)
                Spacer()
            }
            .padding(20)
            .background(Color(hex: "F4F8F0").ignoresSafeArea())
            .navigationTitle("方位设置与校准")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { showCalibration = false }
                }
            }
        }
    }

    private func calibrateRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 15))
                .foregroundStyle(Color(hex: "54705B"))
            Spacer()
            Text(value)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color(hex: "193E30"))
        }
    }

    // MARK: - 派生文案

    /// 使用说明入口（daily-help）
    private var helpButton: some View {
        Button {
            showHelp = true
        } label: {
            Text("使用说明与趣味主题说明")
                .font(.system(size: 14))
                .foregroundStyle(Color(hex: "69785E"))
        }
        .buttonStyle(.plain)
    }

    private var placeText: String {
        guard let snapshot else { return "当前位置暂不可用" }
        return snapshot.place.name.isEmpty ? "当前位置" : snapshot.place.name
    }

    private var coordinateText: String {
        guard let snapshot else { return "经纬度暂不可用" }
        return NavFormat.coordinate(snapshot.latitude, snapshot.longitude)
    }

    /// 真北判据：GPS 航向（heading）可用时显示真北，否则磁北（原型 x 判据的简化口径）
    private var baselineText: String {
        heading != nil ? "真北" : "磁北"
    }

    private var tipText: String {
        if !headingValid {
            return "水平持握手机，按提示进行校准。"
        }
        return "水平持握手机，轻松辨认方向。"
    }

    /// 八方位名（traditional 视角读数）
    private func cardinalName(_ value: Double?) -> String {
        guard let value else { return "待获取" }
        let names = ["北", "东北", "东", "东南", "南", "西南", "西", "西北"]
        let index = Int(((value + 22.5) / 45).rounded()) % 8
        return names[index]
    }

    private func oppositeCardinal(_ value: Double?) -> String {
        guard let value else { return "待获取" }
        let names = ["北", "东北", "东", "东南", "南", "西南", "西", "西北"]
        let index = Int(((value + 22.5) / 45).rounded()) % 8
        return names[(index + 4) % 8]
    }

    /// 二十四山（真实几何划分，非虚构数据）
    private func shanName(_ value: Double?) -> String {
        guard let value else { return "待获取" }
        let names = ["子", "癸", "丑", "艮", "寅", "甲", "卯", "乙",
                     "辰", "巽", "巳", "丙", "午", "丁", "未", "坤",
                     "申", "庚", "酉", "辛", "戌", "乾", "亥", "壬"]
        let index = Int(((value + 7.5) / 15).rounded()) % 24
        return names[index]
    }

    private var lunarSummary: String {
        let shan = shanName(heading)
        return "今日二十四山当值「\(shan)」，方位以指南针实时读数为参照。"
    }
}

// MARK: - 传统罗盘盘面（原型 Sn 组件 1:1 还原 + 真实罗盘旋转交互）
///
/// viewBox 300×300：白底大圆(r121) + 虚线内圈(r100) + 40 根刻度（每 5 根长刻度，
/// 正北刻度橙色）+ 四正方位字 + 十字细线 + 双色菱形指针 + 白芯圆心。
///
/// 【旋转交互】手机转动时**表盘整体旋转**（marine 罗盘口径）：盘面按 -heading 反向旋转，
/// 让盘面「北」字/橙色北刻度始终指向真实世界的北；中央菱形指针固定朝上，作为朝向基准
/// （lubber line）。此前只转指针、表盘固定，观感不像真罗盘。
/// 角度用连续累加值（最短路径差分），避免 359°↔1° 跳变时表盘倒转一大圈。
struct TraditionalCompassDial: View {
    let heading: Double?
    let valid: Bool
    /// 【R-079-02】锁定态传 true：中心不渲染「等待校准」文字（原 locked 分支无指针无文字，
    /// 中心由柔光+金锁覆盖层呈现，避免文字从柔光下缘露出）
    var hideStatusText: Bool = false

    /// 表盘连续旋转角（已处理跨零跳变；正=顺时针）
    @State private var dialAngle: Double = 0

    /// heading → 表盘目标角的最短路径差分累加：
    /// 目标 = -heading（盘面北对准真实北）；每次取与当前角的带符号最短差值叠加，
    /// 保证 355° → 5° 只转 10° 而不是倒转 350°。
    private func updateContinuousAngle(_ newHeading: Double?) {
        guard let newHeading else { return }
        let target = -newHeading
        var delta = (target - dialAngle).truncatingRemainder(dividingBy: 360)
        if delta > 180 { delta -= 360 }
        if delta < -180 { delta += 360 }
        dialAngle += delta
    }

    var body: some View {
        ZStack {
            // 白底大圆 + 描边：原型 r121（直径 242），只包住刻度环（刻度外缘 r116），
            // 东南西北四字（r137）落在圆外——2026-12-18 用户反馈：圆盘不要包住四个字
            Circle()
                .fill(Color.white)
                .overlay(Circle().stroke(Color(hex: "E0EADF"), lineWidth: 1))
                .frame(width: 242, height: 242)   // r121

            // 内虚线圈 r92（刻度环内侧留白用）
            Circle()
                .stroke(Color(hex: "E6EEE2"), style: StrokeStyle(lineWidth: 1, dash: [2, 7]))
                .frame(width: 184, height: 184)

            // 【旋转层】刻度 + 四正方位字 + 十字线随 heading 反向旋转
            Group {
                // 40 刻度：rotate(t*9)，收进内圈 r100-116（长 16 / 短 7），
                // 与文字环（r≥127）间隙 ≥11pt，刻度不再贴字；0 号刻度橙色（北）
                ForEach(0..<40, id: \.self) { tick in
                    Capsule()
                        .fill(tick == 0 ? Color(hex: "D48E32") : Color(hex: "8CA893"))
                        .frame(width: tick % 5 == 0 ? 2 : 1,
                               height: tick % 5 == 0 ? 16 : 7)
                        .offset(y: tick % 5 == 0 ? -108 : -112.5)
                        .rotationEffect(.degrees(Double(tick) * 9))
                }

                // 四正方位字：北上 东右 南下 西左（17pt，北橙其余青灰）。
                // 【2026-12-07 用户反馈】字头恒正：字随盘公转到位后反向自转
                // （offset 先公转定位，rotationEffect(-dialAngle) 绕字心抵消盘角），
                // 盘面怎么转「东南西北」四个字都是立正的
                Group {
                    compassLabel("北", offset: CGSize(width: 0, height: -137), color: Color(hex: "A96320"))
                    compassLabel("东", offset: CGSize(width: 137, height: 0), color: Color(hex: "597461"))
                    compassLabel("南", offset: CGSize(width: 0, height: 137), color: Color(hex: "597461"))
                    compassLabel("西", offset: CGSize(width: -137, height: 0), color: Color(hex: "597461"))
                }

                // 十字细线（缩到 r88：完全在刻度环内侧）
                Path { p in
                    p.move(to: CGPoint(x: 62, y: 150))
                    p.addLine(to: CGPoint(x: 238, y: 150))
                    p.move(to: CGPoint(x: 150, y: 62))
                    p.addLine(to: CGPoint(x: 150, y: 238))
                }
                .stroke(Color(hex: "E0ECE3"), lineWidth: 1)
                .frame(width: 300, height: 300)
            }
            .rotationEffect(.degrees(dialAngle))
            // 弹簧跟随：无 duration 阻尼自动适配，快速转动手腕跟得上，
            // 缓慢转动也不会逐帧抖动（比固定 0.2s easeOut 平滑且实时）
            .animation(.interactiveSpring(response: 0.28, dampingFraction: 0.85), value: dialAngle)
            .onAppear { dialAngle = -(heading ?? 0) }   // 首帧直接落位，不做大角度扫动
            .onChange(of: heading) { newHeading in
                updateContinuousAngle(newHeading)
            }

            if valid {
                // 【固定层】双色菱形指针固定朝上：深绿半朝向屏幕顶 = 手机当前朝向
                //（marine 罗盘 lubber line 口径；北在哪看盘面橙色刻度/「北」字）
                VStack(spacing: 0) {
                    // 北半：m150 61 17 89-17-9-17 9Z（尖朝上、深绿）
                    DiamondHalf()
                        .fill(Color(hex: "298267"))
                        .frame(width: 34, height: 89)
                    Color.clear
                        .frame(height: 0)
                    // 南半：m150 239 17-89-17 9-17-9Z（尖朝下、浅绿）
                    DiamondHalf()
                        .fill(Color(hex: "CEDFD4"))
                        .frame(width: 34, height: 89)
                        .rotationEffect(.degrees(180))
                }
                .frame(width: 34, height: 178)
                .overlay(
                    Circle()
                        .fill(Color.white)
                        .overlay(Circle().stroke(Color(hex: "32795E"), lineWidth: 2))
                        .frame(width: 14, height: 14)
                )
            } else if hideStatusText {
                // 锁定态：中心区域完全交给柔光锁覆盖层（原型 locked 分支不渲染任何中心内容）
                Color.clear
            } else {
                Text("等待校准")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(Color(hex: "9D702E"))
            }
        }
        .frame(width: 300, height: 300)
        .accessibilityLabel(valid ? "指南针，当前朝向\(Int(heading ?? 0))度" : "指南针，等待校准")
    }

    /// 方位字：offset 公转定位 + 绕自身反向自转 = 字头恒正（盘转字不歪）。
    /// 修饰顺序即几何顺序：offset 先把字移到方位点，rotationEffect 默认绕字心旋转，
    /// -dialAngle 精确抵消外层 Group 的盘面角。
    private func compassLabel(_ text: String, offset: CGSize, color: Color) -> some View {
        Text(text)
            .font(.system(size: 17, weight: .medium))
            .foregroundStyle(color)
            .offset(offset)
            .rotationEffect(.degrees(-dialAngle))
    }
}

/// 菱形半边：底边在底部、尖端朝上（原型 path 的几何）
struct DiamondHalf: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        // 尖端：底边中点上方（对应 m150 61 → 尖 y=61，两腰到 y=150，中心内凹 -9）
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY - 9))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

extension DateFormatter {
    /// 2026.11.13 样式（fun-data-date b）
    static func dateString(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy.MM.dd"
        return f.string(from: date)
    }
}
