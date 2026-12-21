import XCTest
@testable import GuardianCore

/// Task 36：家庭消息分页（服务端 families.py list_log 口径：before 为 createdAt 严格小于、倒序）。
final class FamilyLogPagingTests: XCTestCase {

    private func item(id: Int, createdAt: Int64) -> FamilyLogItem {
        try! JSONDecoder().decode(FamilyLogItem.self, from: Data(
            #"{"id": \#(id), "title": "T\#(id)", "detail": "D\#(id)", "createdAt": \#(createdAt)}"#.utf8))
    }

    func testPageSizeMatchesServerDefault() {
        XCTAssertEqual(FamilyLogPaging.pageSize, 50)
    }

    func testNextBeforeUsesOldestCreatedAt() {
        let loaded = [item(id: 3, createdAt: 3_000), item(id: 2, createdAt: 2_000), item(id: 1, createdAt: 1_000)]
        XCTAssertEqual(FamilyLogPaging.nextBefore(loaded), 1_000)
        XCTAssertNil(FamilyLogPaging.nextBefore([]), "空列表无游标（首页不带 before）")
    }

    func testHasMoreByPageSize() {
        XCTAssertTrue(FamilyLogPaging.hasMore(pageCount: 50))
        XCTAssertFalse(FamilyLogPaging.hasMore(pageCount: 49), "不足一页 = 到底")
        XCTAssertFalse(FamilyLogPaging.hasMore(pageCount: 0))
    }

    func testMergeDeduplicatesAndKeepsNewestFirst() {
        let loaded = [item(id: 5, createdAt: 5_000), item(id: 4, createdAt: 4_000)]
        let page = [item(id: 4, createdAt: 4_000), item(id: 3, createdAt: 3_000), item(id: 2, createdAt: 2_000)]
        let merged = FamilyLogPaging.merge(loaded, page: page)
        XCTAssertEqual(merged.map(\.id), [5, 4, 3, 2], "id 去重，createdAt 降序")
    }

    func testMergeSortsTiesByIDDescending() {
        let a = item(id: 7, createdAt: 5_000)
        let b = item(id: 6, createdAt: 5_000)
        XCTAssertEqual(FamilyLogPaging.merge([], page: [b, a]).map(\.id), [7, 6],
                       "同刻按 id 降序（服务端 ORDER BY id DESC 同口径）")
    }
}
