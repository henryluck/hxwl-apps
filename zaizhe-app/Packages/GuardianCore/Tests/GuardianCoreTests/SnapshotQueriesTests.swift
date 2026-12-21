import XCTest
@testable import GuardianCore

/// Task 29：家庭快照便捷查询
final class SnapshotQueriesTests: XCTestCase {
    private func makeSnapshot(myRole: String = "parent", isOwner: Bool = true,
                              includeHome: Bool = true) -> FamilySnapshot {
        let me = User(id: 1, displayName: "妈妈", phone: "13800000000", createdAt: 1_700_000_000_000)
        let family = FamilyInfo(
            id: 10, name: "我的家庭", inviteCode: isOwner ? "123456" : "",
            memberCount: 3, isOwner: isOwner, myRole: myRole, createdAt: 1_700_000_000_000,
            inactivity: InactivitySettings(enabled: true, hours: 12, sendMessage: true, message: "记得出门走走"))
        let places: [Place] = includeHome
            ? [Place(id: 100, name: "家", address: "测试小区 1 号楼", lat: 39.9, lng: 116.4,
                     radius: 200, isHome: true),
               Place(id: 101, name: "菜市场", address: "测试路 2 号", lat: 39.91, lng: 116.41,
                     radius: 100, isHome: false)]
            : [Place(id: 101, name: "菜市场", address: "测试路 2 号", lat: 39.91, lng: 116.41,
                     radius: 100, isHome: false)]
        let members = [
            Member(userId: 1, displayName: "妈妈", phone: "13800000000", role: "parent",
                   joinedAt: 1_700_000_000_000, isOwner: true, isSelf: true,
                   latest: MemberLatest(lat: 39.9, lng: 116.4, accuracy: 10,
                                        ts: 1_700_000_060_000, insidePlaceIds: [100])),
            Member(userId: 2, displayName: "爸爸", phone: "", role: "parent",
                   joinedAt: 1_700_000_100_000, isOwner: false, isSelf: false, latest: nil),
            Member(userId: 3, displayName: "小明", phone: "", role: "child",
                   joinedAt: 1_700_000_200_000, isOwner: false, isSelf: false, latest: nil),
        ]
        return FamilySnapshot(serverTime: 1_700_000_300_000, me: me, family: family,
                              places: places, members: members)
    }

    func testMyRole() {
        XCTAssertEqual(SnapshotQueries.myRole(in: makeSnapshot(myRole: "parent")), .parent)
        XCTAssertEqual(SnapshotQueries.myRole(in: makeSnapshot(myRole: "child")), .child)
        XCTAssertNil(SnapshotQueries.myRole(in: makeSnapshot(myRole: "unknown")))
    }

    func testIsOwner() {
        XCTAssertTrue(SnapshotQueries.isOwner(in: makeSnapshot(isOwner: true)))
        XCTAssertFalse(SnapshotQueries.isOwner(in: makeSnapshot(isOwner: false)))
    }

    func testParentAndChildMembers() {
        let snapshot = makeSnapshot()
        XCTAssertEqual(SnapshotQueries.parentMembers(in: snapshot).map(\.displayName), ["妈妈", "爸爸"])
        XCTAssertEqual(SnapshotQueries.childMembers(in: snapshot).map(\.displayName), ["小明"])
    }

    func testHomePlace() {
        XCTAssertEqual(SnapshotQueries.homePlace(in: makeSnapshot())?.id, 100)
        XCTAssertNil(SnapshotQueries.homePlace(in: makeSnapshot(includeHome: false)))
    }

    func testMemberLookup() {
        let snapshot = makeSnapshot()
        XCTAssertEqual(SnapshotQueries.member(userId: 2, in: snapshot)?.displayName, "爸爸")
        XCTAssertNil(SnapshotQueries.member(userId: 99, in: snapshot))
    }
}
