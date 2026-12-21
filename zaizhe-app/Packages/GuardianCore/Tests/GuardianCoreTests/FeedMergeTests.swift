import XCTest
@testable import GuardianCore

/// FeedMerge：首页动态与 SOS 横幅的合并（去重、只置顶仍待响应的 SOS）。
final class FeedMergeTests: XCTestCase {

    /// 构造 sos 动态条目（服务端 compose 形态）
    private func sosItem(id: Int, sosId: Int = 0, state: String? = "pending",
                         text: String = "妈妈发起了 SOS 求助") -> FeedItem {
        FeedItem(id: "sos-\(sosId == 0 ? id : sosId)", refId: sosId == 0 ? id : sosId,
                 kind: "sos", at: 1_000, updatedAt: 1_000, whoId: 2, whoName: "妈妈",
                 isSelf: false, text: text, state: state,
                 sosId: sosId == 0 ? id : sosId, sosState: "pending", hasLocation: true)
    }

    private func placeItem(id: String, at: Millis) -> FeedItem {
        FeedItem(id: id, refId: 9, kind: "place", at: at, updatedAt: at,
                 whoId: 2, whoName: "妈妈", isSelf: false,
                 text: "妈妈已回到家", state: "",
                 place: FeedPlace(placeId: 1, placeName: "阳光花园小区", action: "in", isHome: true))
    }

    // MARK: feed/list 口径

    func testPendingSosStaysFirstAndRestKeepsServerOrder() {
        let pending = sosItem(id: 5)
        let today = placeItem(id: "evt-1", at: 2_000)
        let merged = FeedMerge.home(items: [pending, today], pendingSosIds: [5])
        XCTAssertEqual(merged.items, [pending, today])
        XCTAssertEqual(merged.pendingSosIds, [5])
    }

    func testDeduplicatesSameItem() {
        let pending = sosItem(id: 5)
        let duplicated = sosItem(id: 5)
        let merged = FeedMerge.home(items: [pending, duplicated], pendingSosIds: [5])
        XCTAssertEqual(merged.items, [pending])
        XCTAssertEqual(merged.pendingSosIds, [5])
    }

    func testRespondedSosIsNotPinned() {
        // 已结束的 SOS 即使混进 pendingSosIds（防御）也不置顶、不进 pendingSosIds
        var responded = sosItem(id: 5)
        responded = FeedItem(id: responded.id, refId: responded.refId, kind: "sos",
                             at: responded.at, updatedAt: 3_000, whoId: responded.whoId,
                             whoName: responded.whoName, isSelf: false, text: responded.text,
                             state: "小雨已响应", sosId: 5, sosState: "responded", hasLocation: true)
        let merged = FeedMerge.home(items: [responded], pendingSosIds: [5])
        XCTAssertEqual(merged.items, [responded])
        XCTAssertEqual(merged.pendingSosIds, [])
    }

    func testPendingIdsKeptEvenWhenItemMissing() {
        // items 被 limit 截断后 sosId 仍在横幅数组里
        let merged = FeedMerge.home(items: [], pendingSosIds: [7])
        XCTAssertEqual(merged.items, [])
        XCTAssertEqual(merged.pendingSosIds, [7])
    }

    func testDuplicatePendingIdsDeduplicated() {
        let merged = FeedMerge.home(items: [], pendingSosIds: [7, 7, 3])
        XCTAssertEqual(merged.pendingSosIds, [7, 3])
    }

    func testNonSosPendingIdsIgnoredInPinDecision() {
        // pendingSosIds 只作用于 sos 条目；普通条目不受影响
        let place = placeItem(id: "evt-1", at: 2_000)
        let merged = FeedMerge.home(items: [place], pendingSosIds: [9])
        XCTAssertEqual(merged.items, [place])
    }

    // MARK: bootstrap 口径（SOS 对象数组）

    private func bootstrapSOS(id: Int, name: String = "妈妈", isSelf: Bool = false,
                              state: String = "pending") -> SOSItem {
        SOSItem(id: id, userId: 2, userName: name, lat: 30.0, lng: 120.0, acc: 10.0,
                locationAt: 1_000, hasLocation: true, state: state, createdAt: 1_000,
                responderId: nil, responderName: nil, respondedAt: 0,
                isSelf: isSelf, canRespond: !isSelf)
    }

    func testBootstrapPendingSosSynthesizedAndPinned() {
        let sos = bootstrapSOS(id: 5)
        let place = placeItem(id: "evt-1", at: 2_000)
        let merged = FeedMerge.home(items: [place], pendingSos: [sos])
        XCTAssertEqual(merged.pendingSosIds, [5])
        XCTAssertEqual(merged.items.first?.kind, "sos")
        XCTAssertEqual(merged.items.first?.id, "sos-5")
        XCTAssertEqual(merged.items.first?.text, "妈妈发起了 SOS 求助")
        XCTAssertEqual(merged.items.first?.state, "待响应")
        XCTAssertEqual(merged.items.count, 2)
        XCTAssertEqual(Array(merged.items.dropFirst()), [place])
    }

    func testBootstrapSynthesisMatchesServerCompose() {
        // 本人发起：省称呼（feed.py::compose：who 为空串）
        let own = bootstrapSOS(id: 6, name: "妈妈", isSelf: true)
        let ownItem = FeedMerge.sosFeedItem(own)
        XCTAssertEqual(ownItem.text, "发起了 SOS 求助")
        XCTAssertEqual(ownItem.isSelf, true)
        // updatedAt = respondedAt > 0 ? respondedAt : createdAt
        XCTAssertEqual(ownItem.updatedAt, own.createdAt)
        // 无位置时 hasLocation=false
        let noLocation = SOSItem(id: 7, userId: 2, userName: "爸爸", lat: nil, lng: nil, acc: nil,
                                 locationAt: 0, hasLocation: false, state: "pending", createdAt: 2_000,
                                 responderId: nil, responderName: nil, respondedAt: 0,
                                 isSelf: false, canRespond: true)
        let item = FeedMerge.sosFeedItem(noLocation)
        XCTAssertFalse(item.hasLocation!)
        XCTAssertEqual(item.updatedAt, 2_000)
    }

    func testBootstrapRespondedSosNotPinned() {
        let responded = bootstrapSOS(id: 8, state: "responded")
        let merged = FeedMerge.home(items: [], pendingSos: [responded])
        XCTAssertEqual(merged.pendingSosIds, [])
        XCTAssertEqual(merged.items, [])
    }

    func testBootstrapDeduplicatesAgainstFeedItems() {
        // feed 条目里已有同一条待响应 SOS（服务端已置顶），合成条目不应重复出现
        let sos = bootstrapSOS(id: 5)
        let fromFeed = sosItem(id: 5)
        let merged = FeedMerge.home(items: [fromFeed], pendingSos: [sos])
        XCTAssertEqual(merged.items.count, 1)
        XCTAssertEqual(merged.items.first?.id, "sos-5")
        XCTAssertEqual(merged.pendingSosIds, [5])
    }

    // MARK: FeedItemKind

    func testFeedItemKindMatchesServerKinds() {
        XCTAssertEqual(FeedItemKind.allCases.map(\.rawValue),
                       ["place", "greet", "peace", "inactivity", "sos"])
        XCTAssertEqual(FeedItemKind(serverKind: "place"), .place)
        XCTAssertEqual(FeedItemKind(serverKind: "greet"), .greet)
        XCTAssertEqual(FeedItemKind(serverKind: "peace"), .peace)
        XCTAssertEqual(FeedItemKind(serverKind: "inactivity"), .inactivity)
        XCTAssertEqual(FeedItemKind(serverKind: "sos"), .sos)
        XCTAssertNil(FeedItemKind(serverKind: "unknown"))
    }
}
