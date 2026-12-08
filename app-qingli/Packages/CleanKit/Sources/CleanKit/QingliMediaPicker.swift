import AVFoundation
import Photos
import SwiftUI
import UniformTypeIdentifiers

// MARK: - 自建相册多选面板（1207 替换系统 PHPicker）
//
// 为什么放弃 PHPickerViewController（两个硬伤）：
// 1. **iOS 26.1–26.3 系统级 bug**：preselectedAssetIdentifiers 传了不显示勾选
//    （Apple 开发者论坛 thread/807678 多人复现，ids 有效、旧版正常、26.3 未修，
//    SwiftUI PhotosPicker 正常）——「重新选择回显已选」在系统选择器上无法实现。
// 2. 首次添加路径不传 photoLibrary（limited 权限正确性需要，见 row65），
//    而系统文档明确「This configuration never returns asset identifiers」——
//    首次选中的全是 file:// 临时项，连回显的 id 都没有。
// 自建网格：勾选态/取消选中/顺序完全可控，limited 权限用 PHAsset.fetchCollection
// 的用户相册（只见授权内容，与 row65 的语义一致）。
//
// 交互与原型一致：导航栏「选择照片/视频」+ 完成(N) + 取消；网格 4 列，
// 右上角勾选圆点，点 cell 切换勾选（可取消选中）；预选 id 原样带勾选态回显。

/// 相册多选面板（自建，照片/视频按模式过滤）
struct QingliMediaPicker: View {
    let isVideo: Bool
    /// 回显的已选资产 id（重新选择时传入；首次添加为空）
    var preselectedIDs: [String] = []
    /// 完成回调：返回最终勾选的资产（按勾选顺序）
    let onPicked: ([CompressToolView.PickedItem]) -> Void
    let onCancel: () -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var assets: [PHAsset] = []
    /// 勾选集合 + 顺序（显示编号用）
    @State private var selected: [String] = []
    @State private var authorized = false
    @State private var loading = true

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 4)
    private let maxSelection = 30

    var body: some View {
        ZStack {
            CleanPalette.pageBackground.ignoresSafeArea()
            VStack(spacing: 0) {
                navBar
                if loading {
                    Spacer()
                    ProgressView()
                    Spacer()
                } else if !authorized {
                    permissionView
                } else if assets.isEmpty {
                    emptyView
                } else {
                    gridView
                }
            }
        }
        .task { prepare() }
    }

    // MARK: - 导航栏（原型：左取消 / 中标题 / 右完成(N)）

    private var navBar: some View {
        HStack {
            Button("取消") { finish(cancel: true) }
                .font(.system(size: 16))
                .foregroundStyle(Color(hex: "1A1A1A"))
                .frame(minWidth: 44, minHeight: 32)
                .accessibilityIdentifier("picker.cancel")
            Spacer()
            Text(isVideo ? "选择视频" : "选择照片")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Color(hex: "1A1A1A"))
            Spacer()
            Button {
                finish(cancel: false)
            } label: {
                Text(selected.isEmpty ? "完成" : "完成(\(selected.count))")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(selected.isEmpty ? Color(hex: "B9BDC4") : CleanPalette.green)
                    .frame(minWidth: 44, minHeight: 32)
            }
            .disabled(selected.isEmpty)
            .accessibilityIdentifier("picker.confirm")
        }
        .padding(.horizontal, 12)
        .frame(height: 48)
        .background(CleanPalette.navBarGreen)
    }

    // MARK: - 网格

    private var gridView: some View {
        ScrollView(showsIndicators: false) {
            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(assets, id: \.localIdentifier) { asset in
                    gridCell(asset)
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 8)
            .padding(.bottom, 20)
        }
    }

    private func gridCell(_ asset: PHAsset) -> some View {
        let id = asset.localIdentifier
        let isOn = selected.contains(id)
        let order = selected.firstIndex(of: id).map { $0 + 1 }
        return Button {
            toggle(id)
        } label: {
            ZStack(alignment: .topTrailing) {
                AssetThumb(assetID: id, isVideo: asset.mediaType == .video)
                    .frame(height: 84)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    // 已勾选描一圈主绿，未勾选压暗一档（与预选回显语义一致）
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(isOn ? CleanPalette.green : .clear, lineWidth: 2)
                    )
                    .opacity(isOn ? 1 : 0.85)
                SelectBadge(selected: isOn)
                    .frame(width: 20, height: 20)
                    .padding(5)
                    .overlay {
                        if let order {
                            Text("\(order)")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.white)
                        }
                    }
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("picker.asset.\(id)")
        .accessibilityAddTraits(isOn ? [.isSelected] : [])
    }

    private func toggle(_ id: String) {
        if let idx = selected.firstIndex(of: id) {
            selected.remove(at: idx)
        } else if selected.count < maxSelection {
            selected.append(id)
        }
    }

    // MARK: - 权限 / 空态

    private var permissionView: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: isVideo ? "film.stack" : "photo.on.rectangle")
                .font(.system(size: 44))
                .foregroundStyle(CleanPalette.green)
            Text("需要访问相册才能选择\(isVideo ? "视频" : "照片")")
                .font(.system(size: 14))
                .foregroundStyle(Color(hex: "6B7078"))
            Button("前往系统设置") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
            .font(.system(size: 14))
            .foregroundStyle(CleanPalette.green)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    private var emptyView: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: isVideo ? "film.stack" : "photo.on.rectangle")
                .font(.system(size: 42))
                .foregroundStyle(Color(hex: "C9CDD4"))
            Text("相册里没有可选择的\(isVideo ? "视频" : "照片")")
                .font(.system(size: 15))
                .foregroundStyle(Color(hex: "6B7078"))
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - 数据

    /// 授权判定与资源加载。后台线程查询（相册可能上万张），主线程只收结果。
    private func prepare() {
        // 回显：预选 id 直接进勾选序列（保留传入顺序）
        selected = preselectedIDs

        // UI 测试钩子：-uitest-photo-granted 视为已授权（xcodebuild test 重装重置
        // TCC + 模拟器权限面板自动化不可靠，见 CompressToolView.addCard 同名钩子注释）
        if ProcessInfo.processInfo.arguments.contains("-uitest-photo-granted") {
            authorized = true
            loadAssets()
            return
        }

        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        switch status {
        case .authorized, .limited:
            authorized = true
            loadAssets()
        case .notDetermined:
            PHPhotoLibrary.requestAuthorization(for: .readWrite) { newStatus in
                DispatchQueue.main.async {
                    authorized = newStatus == .authorized || newStatus == .limited
                    loading = false
                    if authorized { loadAssets() }
                }
            }
        default:
            authorized = false
            loading = false
        }
    }

    /// 取最近资产（按拍摄/创建时间倒序，限量 500 保滚动性能）。
    /// limited 权限下 fetchAssets 只返回用户授权的资产，语义与 row65 一致。
    private func loadAssets() {
        Task.detached(priority: .userInitiated) {
            let options = PHFetchOptions()
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            options.fetchLimit = 500
            let type: PHAssetMediaType = isVideo ? .video : .image
            let result = PHAsset.fetchAssets(with: type, options: options)
            var list: [PHAsset] = []
            result.enumerateObjects { asset, _, _ in list.append(asset) }
            await MainActor.run {
                assets = list
                loading = false
            }
        }
    }

    // MARK: - 收尾

    private func finish(cancel: Bool) {
        if cancel {
            onCancel()
            dismiss()
            return
        }
        // 按勾选顺序组装结果：bytes 后台线程取（fileSize 含信号量等待，勿堵主线程）
        let ids = selected
        Task.detached(priority: .userInitiated) {
            let fetch = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
            var byID: [String: PHAsset] = [:]
            fetch.enumerateObjects { a, _, _ in byID[a.localIdentifier] = a }
            var items: [CompressToolView.PickedItem] = []
            for id in ids {
                guard let asset = byID[id] else { continue }
                items.append(CompressToolView.PickedItem(id: asset.localIdentifier,
                                                         bytes: CleanScanner.fileSize(of: asset),
                                                         isVideo: asset.mediaType == .video))
            }
            await MainActor.run {
                onPicked(items)
                dismiss()
            }
        }
    }
}
