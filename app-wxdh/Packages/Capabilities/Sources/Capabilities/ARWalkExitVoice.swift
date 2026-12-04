import AVFoundation
import Foundation

// MARK: - AR 步行导航退出语音（1129 需求：退出 AR 导航加语音提醒）
//
// 百度离线语音组件（BNOpenTTComponentProtocol）只开放鉴权、不开放播报接口，诱导播报由
// WalkNavi 引擎内部驱动——自定文案只能走系统语音（AVSpeechSynthesizer），所以这里的
// 声音和诱导播报不是同一个。`WalkTTS.speak` 是空占位，不是播报出口。
//
// 放 Capabilities 而不是 BaiduMapKit 包：FactoryCoreTests 能直接测（BaiduMapKit 包不进
// 测试靶），且这里不碰任何 BMK 符号——退出方式按 rawValue 传进来。

/// 退出播报的文案与「哪些退出方式要播」
public enum ARWalkExitVoice {
    /// 播报文案（1129 对话定稿）
    public static let prompt = "已退出AR导航"

    /// 是否要播退出提示。`type` 是 BMKNaviExitType.rawValue：
    /// 0 手动退出、4 异常退出要播；2 到达自动退出不播——SDK 自己播到达；
    /// 8 轻导航退出本 App 不用。
    public static func announcesExit(type: Int) -> Bool {
        type == 0 || type == 4
    }
}

/// 系统语音出口。`AVSpeechSynthesizer` 直接遵从；单测传替身。
public protocol SpeechSynthesizing: AnyObject {
    var delegate: AVSpeechSynthesizerDelegate? { get set }
    func speak(_ utterance: AVSpeechUtterance)
    @discardableResult
    func stopSpeaking(at: AVSpeechBoundary) -> Bool
}

extension AVSpeechSynthesizer: SpeechSynthesizing {}

/// 一次性语音提示（系统语音合成）。主线程使用。
///
/// - 每条提示现建合成器、播完即弃，不留长期句柄（TrackRecorder 1109 崩溃排查的教训）。
/// - 播报期间音频会话切 `.playback + mixWithOthers`：静音键下也出声，与导航播报同口径；
///   播完或被停后去激活，把音量键交还铃声语义（同高德退出导航的收尾）。
/// - `deactivate` 对每条提示恰好一次：播完（`didFinish` / `didCancel`）或被 `stop()`，
///   谁先到谁收尾。
public final class VoicePrompt: NSObject {
    private let makeSynthesizer: () -> SpeechSynthesizing
    private let activate: () throws -> Void
    private let deactivate: () -> Void
    /// 在播的合成器。非空 = 有一条提示占着音频会话（播完或被停时清掉并去激活）。
    private var synthesizer: SpeechSynthesizing?

    public init(makeSynthesizer: @escaping () -> SpeechSynthesizing = { AVSpeechSynthesizer() },
                activate: @escaping () throws -> Void = VoicePrompt.activatePlaybackSession,
                deactivate: @escaping () -> Void = VoicePrompt.deactivateSession) {
        self.makeSynthesizer = makeSynthesizer
        self.activate = activate
        self.deactivate = deactivate
        super.init()
    }

    /// 播一条提示。上一条还在播的话先同步收掉。
    public func speak(_ text: String) {
        guard !text.isEmpty else { return }   // 空串会占着会话，而合成器未必回调播完
        stop()
        do {
            try activate()
        } catch {
            NSLog("[WalkVoice] 音频会话激活失败，提示不播：%@", error.localizedDescription)
            return
        }
        let synthesizer = makeSynthesizer()
        synthesizer.delegate = self
        self.synthesizer = synthesizer
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "zh-CN")
        NSLog("[WalkVoice] 播报「%@」", text)
        synthesizer.speak(utterance)
    }

    /// 停播。**同步**收尾：返回时会话已经去激活——`startNavigation()` 紧接着要让 SDK 为
    /// 起步播报激活会话，不能等 `didCancel` 回调再去激活（那时可能把 SDK 的会话关掉）。
    public func stop() {
        end { $0.stopSpeaking(at: .immediate) }
    }

    /// 收尾，每条提示恰好一次：清掉在播的合成器 → 摘委托 → `between`（停播 / 记日志）
    /// → 去激活会话。没有在播的提示就什么都不做。
    private func end(_ between: (SpeechSynthesizing) -> Void) {
        guard let playing = synthesizer else { return }
        synthesizer = nil
        playing.delegate = nil          // 先摘委托：stopSpeaking 引出的 didCancel 不再进来
        between(playing)
        deactivate()
    }

    public static func activatePlaybackSession() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, options: [.mixWithOthers])
        try session.setActive(true)
    }

    public static func deactivateSession() {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

extension VoicePrompt: AVSpeechSynthesizerDelegate {
    public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        finish()
    }

    public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        finish()
    }

    private func finish() {
        end { _ in NSLog("[WalkVoice] 播报结束") }   // 已收尾过的重复 / 迟到回调在 end 里被挡掉
    }
}
