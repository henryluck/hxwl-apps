import Foundation

/// 扫码弹层载荷（AppSheet.qrScan；onDecoded 返回 true = 已接受、呈现方关闭弹层，
/// false = 内容无效、扫码页提示；onManualInput = 回输入邀请码页）。
public struct JoinScanContext {
    public let onDecoded: (String) -> Bool
    public let onManualInput: () -> Void

    public init(onDecoded: @escaping (String) -> Bool, onManualInput: @escaping () -> Void) {
        self.onDecoded = onDecoded
        self.onManualInput = onManualInput
    }
}
