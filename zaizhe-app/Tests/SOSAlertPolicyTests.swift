import GuardianCore
import XCTest

/// 测试反馈 12.22/12.24 表 row=16「父母端发送 SOS 后，子女端若在 app 内应弹出框或页面展示」。
///
/// 根因：`RootView` 观察 `pendingSos` 时，**首次建立基线**（`seenPendingSosIds == nil`）
/// 无条件 `return`——冷启动/首次进 App 时父母刚发的 SOS 只留一条首页横幅，不弹全屏警示层。
/// 修复：判定抽到 `SOSAlertPolicy.pick`，首次基线也允许弹**新鲜**（≤ 2 分钟）且非本人的求助；
/// 不新鲜的仍只记基线（否则回前台会被几十分钟前的旧求助打断）。
final class SOSAlertPolicyTests: XCTestCase {

    private let now: Millis = 1_700_000_000_000

    private func item(id: Int, createdAt: Millis, isSelf: Bool = false,
                      state: String = "pending") -> SOSItem {
        SOSItem(id: id, userId: isSelf ? 2 : 1, userName: isSelf ? "我" : "妈妈",
                lat: nil, lng: nil, acc: nil, locationAt: 0, hasLocation: false,
                state: state, createdAt: createdAt, responderId: nil, responderName: nil,
                respondedAt: 0, isSelf: isSelf,
                canRespond: !isSelf && state == "pending")
    }

    // MARK: 首次基线（冷启动）——row 16 的核心修复点

    func testColdLaunchWithFreshSOSFromOtherPresentsAlert() {
        // 冷启动时父母刚发 30 秒的 SOS：必须弹全屏框，不能只留首页横幅
        let pending = [item(id: 5, createdAt: now - 30_000)]
        let picked = SOSAlertPolicy.pick(pending, seen: nil, now: now)
        XCTAssertEqual(picked?.id, 5, "首次基线也要弹新鲜的他人求助（row 16）")
    }

    func testColdLaunchWithStaleSOSOnlyRecordsBaseline() {
        // 冷启动时 10 分钟前的旧求助：只记基线，不打断用户
        let pending = [item(id: 7, createdAt: now - 10 * 60_000)]
        XCTAssertNil(SOSAlertPolicy.pick(pending, seen: nil, now: now),
                     "不新鲜的求助不应在冷启动时弹出")
    }

    func testColdLaunchWithOwnSOSDoesNotPresent() {
        // 自己发的求助不弹给自己（即便新鲜）
        let pending = [item(id: 3, createdAt: now - 10_000, isSelf: true)]
        XCTAssertNil(SOSAlertPolicy.pick(pending, seen: nil, now: now))
    }

    // MARK: 后续轮次（已建立基线）

    func testNewlyAppearedFreshSOSPresents() {
        let pending = [item(id: 9, createdAt: now - 5_000)]
        let picked = SOSAlertPolicy.pick(pending, seen: [], now: now)
        XCTAssertEqual(picked?.id, 9)
    }

    func testAlreadySeenSOSDoesNotPresentAgain() {
        // 同一条求助第二次快照到达：不重复弹
        let pending = [item(id: 9, createdAt: now - 5_000)]
        XCTAssertNil(SOSAlertPolicy.pick(pending, seen: [9], now: now))
    }

    func testStaleNewSOSDoesNotPresent() {
        // 新出现但已超过新鲜窗口：不弹
        let pending = [item(id: 11, createdAt: now - 3 * 60_000)]
        XCTAssertNil(SOSAlertPolicy.pick(pending, seen: [], now: now))
    }

    func testFreshBoundaryIsInclusive() {
        // 恰好 2 分钟：仍算新鲜（>= 边界）
        let boundary = now - SOSAlertPolicy.freshWindowMs
        let pending = [item(id: 13, createdAt: boundary)]
        XCTAssertEqual(SOSAlertPolicy.pick(pending, seen: [], now: now)?.id, 13)
        // 再早 1 毫秒就不新鲜
        let justStale = [item(id: 14, createdAt: boundary - 1)]
        XCTAssertNil(SOSAlertPolicy.pick(justStale, seen: [], now: now))
    }

    func testEmptyPendingReturnsNil() {
        XCTAssertNil(SOSAlertPolicy.pick([], seen: nil, now: now))
        XCTAssertNil(SOSAlertPolicy.pick([], seen: [], now: now))
    }

    // MARK: 多条待响应

    func testPicksFirstFreshUnseenAmongMultiple() {
        let pending = [
            item(id: 20, createdAt: now - 20 * 60_000),   // 旧：不弹
            item(id: 21, createdAt: now - 30_000),        // 新鲜且未见过：弹这条
            item(id: 22, createdAt: now - 10_000),        // 也新鲜，但排在后面
        ]
        XCTAssertEqual(SOSAlertPolicy.pick(pending, seen: [], now: now)?.id, 21)
    }

    func testSeenFilterSkipsToNextFreshCandidate() {
        let pending = [
            item(id: 21, createdAt: now - 30_000),   // 新鲜但已见过
            item(id: 22, createdAt: now - 10_000),   // 新鲜且未见过
        ]
        XCTAssertEqual(SOSAlertPolicy.pick(pending, seen: [21], now: now)?.id, 22)
    }

    // MARK: 新鲜窗口可注入

    func testCustomFreshWindowIsHonored() {
        let pending = [item(id: 30, createdAt: now - 5 * 60_000)]
        XCTAssertNil(SOSAlertPolicy.pick(pending, seen: [], now: now),
                     "默认 2 分钟窗口下 5 分钟前的求助不新鲜")
        XCTAssertEqual(SOSAlertPolicy.pick(pending, seen: [], now: now,
                                           freshWindowMs: 10 * 60_000)?.id, 30,
                       "放宽到 10 分钟窗口后应判定为新鲜")
    }
}
