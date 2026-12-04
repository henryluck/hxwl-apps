import AVFoundation
import XCTest
@testable import Capabilities

/// 1129 需求「退出 AR 导航加语音提醒」：哪些退出方式要播 + 系统语音一次性播报器。
/// 播报出口（合成器、音频会话）换成替身，断言的是 `VoicePrompt` 在这两个边界上的动作与顺序。
final class ARWalkExitVoiceTests: XCTestCase {

    // 手动退出、异常退出要播；到达自动退出不播（SDK 自己播到达）；轻导航本 App 不用
    func testAnnouncesManualAndAbnormalExitOnly() {
        XCTAssertTrue(ARWalkExitVoice.announcesExit(type: 0), "手动退出要播")
        XCTAssertTrue(ARWalkExitVoice.announcesExit(type: 4), "异常退出要播")
        XCTAssertFalse(ARWalkExitVoice.announcesExit(type: 2), "到达自动退出不播")
        XCTAssertFalse(ARWalkExitVoice.announcesExit(type: 8), "轻导航退出不播")
    }

    // 先激活会话再播；文案逐字、中文语音
    func testSpeakActivatesSessionThenSpeaksChinesePrompt() throws {
        let h = Harness()
        h.prompt.speak(ARWalkExitVoice.prompt)
        XCTAssertEqual(h.events, ["activate", "speak"])
        let speaking = try XCTUnwrap(h.synthesizers.first)
        XCTAssertTrue(speaking.delegate === h.prompt, "不挂委托就收不到播完回调，音频会话会一直占着")
        let spoken = speaking.utterances
        XCTAssertEqual(spoken.map(\.speechString), ["已退出AR导航"])
        XCTAssertEqual(spoken.first?.voice?.language, "zh-CN")
    }

    // 没播过提示时 stop() 不能动音频会话——startNavigation 每次开始导航都会先调它
    func testStopWithoutPromptLeavesAudioSessionAlone() {
        let h = Harness()
        h.prompt.stop()
        XCTAssertEqual(h.events, [])
    }

    // 播完去激活会话，且只一次（重复回调不去激活第二次）
    func testFinishDeactivatesSessionOnce() throws {
        let h = Harness()
        h.prompt.speak(ARWalkExitVoice.prompt)
        let synthesizer = try XCTUnwrap(h.synthesizers.first)
        let utterance = try XCTUnwrap(synthesizer.utterances.first)
        let source = AVSpeechSynthesizer()
        h.prompt.speechSynthesizer(source, didFinish: utterance)
        XCTAssertEqual(h.events, ["activate", "speak", "deactivate"])
        h.prompt.speechSynthesizer(source, didFinish: utterance)
        h.prompt.speechSynthesizer(source, didCancel: utterance)
        XCTAssertEqual(h.events, ["activate", "speak", "deactivate"], "会话只去激活一次")
    }

    // stop() 返回时会话已经收尾：startNavigation 紧接着要让 SDK 为起步播报激活会话，
    // 不能等 didCancel 回调再去激活（那时可能把 SDK 的会话关掉）
    func testStopEndsSessionBeforeReturning() throws {
        let h = Harness()
        h.prompt.speak(ARWalkExitVoice.prompt)
        let synthesizer = try XCTUnwrap(h.synthesizers.first)
        let utterance = try XCTUnwrap(synthesizer.utterances.first)
        h.prompt.stop()
        XCTAssertEqual(h.events, ["activate", "speak", "deactivate"])
        XCTAssertEqual(synthesizer.stopCalls, 1)
        XCTAssertNil(synthesizer.delegate, "先摘委托：stopSpeaking 引出的 didCancel 不再进来")
        h.prompt.speechSynthesizer(AVSpeechSynthesizer(), didCancel: utterance)   // 迟到的回调
        XCTAssertEqual(h.events, ["activate", "speak", "deactivate"], "迟到的 didCancel 不得再去激活")
    }

    // 上一条还在播时又播一条：旧的先同步收掉，不叠音、会话不被占两次
    func testSpeakWhileSpeakingRestarts() throws {
        let h = Harness()
        h.prompt.speak("第一条")
        h.prompt.speak("第二条")
        XCTAssertEqual(h.events, ["activate", "speak", "deactivate", "activate", "speak"])
        XCTAssertEqual(h.synthesizers.count, 2)
        XCTAssertEqual(h.synthesizers[0].stopCalls, 1, "旧的那条要被停掉")
        XCTAssertEqual(h.synthesizers[1].utterances.map(\.speechString), ["第二条"])
    }

    // 会话激活失败（来电、被别的 App 占着）：不播，也不去激活不是自己激活的会话
    func testActivationFailureSpeaksNothing() {
        let h = Harness(activationError: NSError(domain: "test", code: 1))
        h.prompt.speak(ARWalkExitVoice.prompt)
        XCTAssertEqual(h.events, [])
        XCTAssertTrue(h.synthesizers.isEmpty)
    }

    // 空串不播：会占着音频会话，而合成器对空串未必回调播完
    func testEmptyTextIsIgnored() {
        let h = Harness()
        h.prompt.speak("")
        XCTAssertEqual(h.events, [])
        XCTAssertTrue(h.synthesizers.isEmpty)
    }
}

/// 把 `VoicePrompt` 的两个外部边界（合成器、音频会话）换成记录器
private final class Harness {
    var events: [String] = []
    var synthesizers: [FakeSynthesizer] = []
    let activationError: Error?

    init(activationError: Error? = nil) {
        self.activationError = activationError
    }

    lazy var prompt = VoicePrompt(
        makeSynthesizer: { [self] in
            let synthesizer = FakeSynthesizer()
            synthesizer.onSpeak = { self.events.append("speak") }
            synthesizers.append(synthesizer)
            return synthesizer
        },
        activate: { [self] in
            if let activationError { throw activationError }
            events.append("activate")
        },
        deactivate: { [self] in events.append("deactivate") })
}

private final class FakeSynthesizer: SpeechSynthesizing {
    weak var delegate: AVSpeechSynthesizerDelegate?
    var utterances: [AVSpeechUtterance] = []
    var stopCalls = 0
    var onSpeak: (() -> Void)?

    func speak(_ utterance: AVSpeechUtterance) {
        utterances.append(utterance)
        onSpeak?()
    }

    func stopSpeaking(at: AVSpeechBoundary) -> Bool {
        stopCalls += 1
        return true
    }
}
