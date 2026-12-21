import XCTest
@testable import GuardianCore

/// SOSPressMachine：长按 3 秒状态机（family.html 父母首页长按口径）。
final class SOSPressMachineTests: XCTestCase {

    func testInitialIdle() {
        let machine = SOSPressMachine()
        XCTAssertEqual(machine.phase, .idle)
        XCTAssertFalse(machine.isHolding)
        XCTAssertEqual(machine.progress, 0)
        XCTAssertEqual(machine.remainingSeconds, 0)
    }

    func testPressBeganEntersPressing() {
        var machine = SOSPressMachine()
        machine.pressBegan(atMillis: 1_000)
        XCTAssertEqual(machine.phase, .pressing)
        XCTAssertTrue(machine.isHolding)
        XCTAssertEqual(machine.progress, 0)
        XCTAssertEqual(machine.remainingSeconds, 3)
        XCTAssertEqual(machine.startedAtMillis, 1_000)
    }

    func testTickProgressAndRemainingSeconds() {
        var machine = SOSPressMachine()
        machine.pressBegan(atMillis: 0)
        // 原型按钮首位数字 = max(1, 3 - floor(已按毫秒/1000))
        XCTAssertFalse(machine.tick(atMillis: 999))
        XCTAssertEqual(machine.progress, 0.333, accuracy: 0.001)
        XCTAssertEqual(machine.remainingSeconds, 3)

        XCTAssertFalse(machine.tick(atMillis: 1_000))
        XCTAssertEqual(machine.remainingSeconds, 2)

        XCTAssertFalse(machine.tick(atMillis: 1_500))
        XCTAssertEqual(machine.progress, 0.5, accuracy: 0.0001)
        XCTAssertEqual(machine.remainingSeconds, 2)

        XCTAssertFalse(machine.tick(atMillis: 2_999))
        XCTAssertEqual(machine.progress, 2_999.0 / 3_000.0, accuracy: 0.0001)
        XCTAssertEqual(machine.remainingSeconds, 1)
    }

    func testTickAtThreeSecondsFires() {
        var machine = SOSPressMachine()
        machine.pressBegan(atMillis: 100)
        XCTAssertTrue(machine.tick(atMillis: 3_100))
        XCTAssertEqual(machine.phase, .firing)
        XCTAssertFalse(machine.isHolding)
        XCTAssertEqual(machine.progress, 1)
        XCTAssertEqual(machine.remainingSeconds, 0)
    }

    func testTickDuringFiringIsNoOp() {
        var machine = SOSPressMachine()
        machine.pressBegan(atMillis: 0)
        XCTAssertTrue(machine.tick(atMillis: 3_000))
        XCTAssertFalse(machine.tick(atMillis: 3_500))
        XCTAssertEqual(machine.phase, .firing)
    }

    func testMarkSent() {
        var machine = SOSPressMachine()
        machine.pressBegan(atMillis: 0)
        machine.tick(atMillis: 3_000)
        machine.markSent()
        XCTAssertEqual(machine.phase, .sent)
        // sent 之后可以再次按下
        machine.pressBegan(atMillis: 10_000)
        XCTAssertEqual(machine.phase, .pressing)
        XCTAssertEqual(machine.remainingSeconds, 3)
    }

    func testMarkSentRequiresFiring() {
        var machine = SOSPressMachine()
        machine.markSent()
        XCTAssertEqual(machine.phase, .idle)
        machine.pressBegan(atMillis: 0)
        machine.pressEnded(atMillis: 100)   // 取消
        machine.markSent()
        XCTAssertEqual(machine.phase, .idle)
    }

    func testEarlyReleaseCancels() {
        var machine = SOSPressMachine()
        machine.pressBegan(atMillis: 0)
        machine.tick(atMillis: 1_200)
        XCTAssertFalse(machine.pressEnded(atMillis: 1_200))
        XCTAssertEqual(machine.phase, .idle)
        XCTAssertFalse(machine.isHolding)
        XCTAssertEqual(machine.progress, 0)
        XCTAssertEqual(machine.remainingSeconds, 0)
        XCTAssertEqual(machine.startedAtMillis, 0)
    }

    func testReleaseAtOrAfterThreeSecondsFires() {
        var machine = SOSPressMachine()
        machine.pressBegan(atMillis: 0)
        // tick 没来得及推进（UI 线程间隙）也按时间判定
        XCTAssertTrue(machine.pressEnded(atMillis: 3_000))
        XCTAssertEqual(machine.phase, .firing)

        var machine2 = SOSPressMachine()
        machine2.pressBegan(atMillis: 0)
        machine2.tick(atMillis: 2_900)
        XCTAssertTrue(machine2.pressEnded(atMillis: 3_050))
        XCTAssertEqual(machine2.phase, .firing)
    }

    func testPressEndedWithoutPressIsNoOp() {
        var machine = SOSPressMachine()
        XCTAssertFalse(machine.pressEnded(atMillis: 0))
        XCTAssertEqual(machine.phase, .idle)
    }

    func testPressBeganWhilePressingKeepsOriginalStart() {
        var machine = SOSPressMachine()
        machine.pressBegan(atMillis: 0)
        machine.pressBegan(atMillis: 2_500)   // 重复按下无效（原型 if(press||…) 守卫）
        XCTAssertEqual(machine.startedAtMillis, 0)
        machine.tick(atMillis: 3_000)
        XCTAssertEqual(machine.phase, .firing)
    }

    func testPressBeganWhileFiringIsNoOp() {
        var machine = SOSPressMachine()
        machine.pressBegan(atMillis: 0)
        machine.tick(atMillis: 3_000)
        machine.pressBegan(atMillis: 4_000)
        XCTAssertEqual(machine.phase, .firing)
    }

    func testHoldDurationMatchesPrototype() {
        XCTAssertEqual(SOSPressMachine.holdDurationMillis, 3_000)
    }

    func testTimeEarlierThanPressStartClamps() {
        var machine = SOSPressMachine()
        machine.pressBegan(atMillis: 1_000)
        // 时钟回拨/乱序（now 早于按压开始）：已按毫秒钳制为 0——进度 0、剩余 3 秒、不触发
        XCTAssertFalse(machine.tick(atMillis: 400))
        XCTAssertEqual(machine.progress, 0)
        XCTAssertEqual(machine.remainingSeconds, 3)
        XCTAssertEqual(machine.phase, .pressing)
        // pressEnded 按「未满 3000ms」取消回 idle
        XCTAssertFalse(machine.pressEnded(atMillis: 400))
        XCTAssertEqual(machine.phase, .idle)
        XCTAssertFalse(machine.isHolding)
        XCTAssertEqual(machine.progress, 0)
        XCTAssertEqual(machine.remainingSeconds, 0)
        XCTAssertEqual(machine.startedAtMillis, 0)
    }
}
