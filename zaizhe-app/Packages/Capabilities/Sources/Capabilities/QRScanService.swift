import AVFoundation
import CoreKit
import SwiftUI
import UIKit

// MARK: - 相机扫码能力（Task 33；spec §5.8 扫码页；相机权限在首用时请求）
// 实时取景 = AVCaptureVideoPreviewLayer；解码 = AVMetadataOutput(.qr)（系统识别，不引第三方）。

/// 相机扫码协议（实现：AVQRScanService；UI 测试与无相机环境：NullQRScanService）。
@MainActor
public protocol QRScanService: AnyObject {
    /// 相机可用（Null 恒 false）
    var isAvailable: Bool { get }
    /// 请求相机权限（首次使用时弹系统框）；已授权直接 true；被拒 false（页面提示手动输入）
    func requestAccess() async -> Bool
    /// 实时取景 + 元数据扫描视图：解码回调原始字符串（同一内容 1.5 秒去抖）；onHint 更新页内提示
    func makeScannerView(onDecoded: @escaping (String) -> Void,
                         onHint: @escaping (String) -> Void) -> AnyView
    /// 启动/重启取景（Task 33 修复轮：授权成功后由扫码页显式调用，不依赖重渲染副作用；
    /// 重复调用安全）
    func start()
    /// 停止会话（弹层关闭时调；重复调安全）
    func stop()
}

// MARK: AVFoundation 实现

public final class AVQRScanService: NSObject, QRScanService, AVCaptureMetadataOutputObjectsDelegate {
    // M-8 + 第二轮修复 Important-1（跨线程状态收敛口径，按变量如实标注读写线程）：
    //   - `session`/`output`/`isConfigured`/`onDecoded`/`lastDecoded`/`lastDecodedAt`：
    //     全部只在会话队列 `queue` 上读写——配置、启动、停止、去抖清码、解码回调、
    //     解码回调的赋值（makeScannerView 经 queue.async 写入，FIFO 保证先赋值后配置）
    //     都在队列内，串行性由 DispatchQueue 保证。
    //   - `isRunning`：仅主线程读写（start/stop/startRunning 的同步守卫），队列闭包
    //     只看 `session.isRunning`。
    //   解码内容经 `DispatchQueue.main.async` 转发回主线程；`nonisolated(unsafe)` 只是对
    //   「队列收敛、非主线程隔离」事实的标注（Swift 5 模式下不产生隔离告警）。
    private nonisolated(unsafe) let session = AVCaptureSession()
    private nonisolated(unsafe) let output = AVCaptureMetadataOutput()
    private let queue = DispatchQueue(label: "com.hxwl.zaizem.qrscan")
    private nonisolated(unsafe) var isConfigured = false
    private var isRunning = false
    private nonisolated(unsafe) var onDecoded: ((String) -> Void)?
    private nonisolated(unsafe) var lastDecoded: String?
    private nonisolated(unsafe) var lastDecodedAt: TimeInterval = 0

    public override init() {
        super.init()
    }

    public var isAvailable: Bool {
        AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) != nil
    }

    public func requestAccess() async -> Bool {
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        switch status {
        case .authorized:
            return true
        case .notDetermined:
            return await AVCaptureDevice.requestAccess(for: .video)
        default:
            return false
        }
    }

    public func makeScannerView(onDecoded: @escaping (String) -> Void,
                                onHint: @escaping (String) -> Void) -> AnyView {
        // 第二轮修复 Important-1：onDecoded 的赋值挪上会话队列（它只在队列上被读取），
        // 且排在配置之前——队列 FIFO 保证先赋值后配置，之后的解码回调必读到新值
        // （解码只可能发生在会话启动之后，启动又排在配置之后）。
        queue.async { [weak self] in self?.onDecoded = onDecoded }
        configureSessionIfNeeded()
        return AnyView(ScannerLayerView(session: session,
                                        onStart: { [weak self] in self?.startRunning() }))
    }

    /// 启动取景（Task 33 修复轮：授权成功后由扫码页显式调用——首用授权弹窗期间
    /// makeScannerView 触发的配置/启动会失败，不能依赖重渲染副作用重启；两个动作各自幂等）
    public func start() {
        configureSessionIfNeeded()
        startRunning()
    }

    public func stop() {
        guard isRunning else { return }
        isRunning = false
        // M-8：lastDecoded 的读写与清除都收敛在会话队列（解码回调也在该队列执行），
        // 主线程只写运行开关；清码与 stopRunning 同块顺序执行。
        queue.async { [weak self, session] in
            if session.isRunning { session.stopRunning() }
            self?.lastDecoded = nil
        }
    }

    /// 输入/输出只挂一次；失败静默（页面经 requestAccess/isAvailable 提示）
    private func configureSessionIfNeeded() {
        queue.async { [weak self] in
            guard let self, !self.isConfigured else { return }
            guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
                  let input = try? AVCaptureDeviceInput(device: device),
                  self.session.canAddInput(input), self.session.canAddOutput(self.output) else {
                return
            }
            self.session.addInput(input)
            self.session.addOutput(self.output)
            self.output.setMetadataObjectsDelegate(self, queue: self.queue)
            self.output.metadataObjectTypes = [.qr]
            self.isConfigured = true
        }
    }

    private func startRunning() {
        guard !isRunning else { return }
        isRunning = true
        queue.async { [session] in
            if !session.isRunning { session.startRunning() }
        }
    }

    /// AVCaptureMetadataOutputObjectsDelegate（session queue 线程回调）
    public func metadataOutput(_ output: AVCaptureMetadataOutput,
                               didOutput metadataObjects: [AVMetadataObject],
                               from connection: AVCaptureConnection) {
        guard let object = metadataObjects.compactMap({ $0 as? AVMetadataMachineReadableCodeObject })
            .first(where: { $0.type == .qr && $0.stringValue != nil }),
            let raw = object.stringValue else { return }
        let now = Date().timeIntervalSince1970
        if raw == lastDecoded, now - lastDecodedAt < 1.5 { return }
        lastDecoded = raw
        lastDecodedAt = now
        DispatchQueue.main.async { [onDecoded] in
            onDecoded?(raw)
        }
    }
}

// MARK: 取景视图

/// 取景视图（previewLayer 宿主；appear 经 onStart 启动会话）
struct ScannerLayerView: UIViewRepresentable {
    let session: AVCaptureSession
    let onStart: () -> Void

    func makeUIView(context: Context) -> ScannerPreviewUIView {
        let view = ScannerPreviewUIView()
        view.session = session
        DispatchQueue.main.async { onStart() }
        return view
    }

    func updateUIView(_ uiView: ScannerPreviewUIView, context: Context) {}
}

/// previewLayer 宿主（layerClass = AVCaptureVideoPreviewLayer）
final class ScannerPreviewUIView: UIView {
    var session: AVCaptureSession?

    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }

    var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }

    override func layoutSubviews() {
        super.layoutSubviews()
        if let session, previewLayer.session !== session {
            previewLayer.session = session
        }
        previewLayer.videoGravity = .resizeAspectFill
    }
}

// MARK: Null 兜底（--ui-test 与无相机环境；契约 §3「Null 实现」口径）

public final class NullQRScanService: QRScanService {
    public init() {}

    public var isAvailable: Bool { false }

    public func requestAccess() async -> Bool { false }

    public func makeScannerView(onDecoded: @escaping (String) -> Void,
                                onHint: @escaping (String) -> Void) -> AnyView {
        AnyView(ScannerUnavailableView().onAppear {
            // M-3：拒绝态兜底文案是对原型「摄像头未开启，可选择二维码图片或手动输入。」
            // 的有意调整（产品不做从图片识别，删去图片选项）——登记为有意调整的文案。
            onHint("摄像头未开启，可手动输入邀请码。")
        })
    }

    public func start() {}

    public func stop() {}
}

/// 无相机占位（灰底圆角 + 文案；色值直书 hex——Capabilities 不依赖 GuardianKit）
public struct ScannerUnavailableView: View {
    public init() {}

    public var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(hex: "F2EEF9"))
            Text("摄像头未开启，可手动输入邀请码。")
                .font(.system(size: 14))
                .foregroundColor(Color(hex: "585268"))
                .multilineTextAlignment(.center)
                .padding()
        }
    }
}
