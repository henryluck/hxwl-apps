import XCTest
import Combine
import Capabilities
import GuardianCore

/// Task 28 修复轮 I2（R-iOS-34）：EntitlementStore 订阅 wrapped PayService 的 objectWillChange
///（willSet 信号）——同步 sync() 会读到旧值。修后转发推到下一轮主 runloop：
/// 改桩值并转完主队列后，store 必须等于桩的**最新值**；且之后不再有任何变更也保持
///（回归点：旧实现 isEntitlementReady 永远差一拍，冷启动 Splash 必超时）。
/// [sim] 宿主测试：SIM_READY=0 时记 SKIPPED(sim)，编译验证走 scripts/build-tests.sh。
@MainActor
final class EntitlementStoreHostTests: XCTestCase {

    /// 测试专用可变桩（FakePayService 三态是 private(set) 改不了；协议要求最小实现）
    private final class MutablePayStub: ObservableObject, PayService {
        @Published var isSubscribed = false
        @Published var hasSubscriptionHistory = false
        @Published var isEntitlementReady = false
        var productsLoading = false
        var productsLoadFailed = false
        var purchaseInProgress = false
        var isEligibleForIntroOffer = true
        var loadedProducts: [PaywallProductInfo] = []
        var currentProductID: String?

        func product(id: String) -> PaywallProductInfo? { nil }
        func loadProducts() async {}
        func purchase(_ productID: String) async throws -> Bool { false }
        func restore() async throws -> Bool { false }
        func refreshEntitlement() async {}
        func handleUnfinishedTransactions() async {}
    }

    /// 等条件成立（≤2 秒，每 10ms 复查；条件依赖「下一轮主 runloop」的转发时序）
    private func waitUntil(_ condition: () -> Bool, timeout: TimeInterval = 2) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    func testStatusFollowsLatestValueAfterObjectWillChange() async {
        let stub = MutablePayStub()
        let store = EntitlementStore(pay: stub)
        XCTAssertEqual(store.status, .unsubscribed)

        stub.isSubscribed = true
        stub.hasSubscriptionHistory = true
        await waitUntil { store.status == .subscribed }
        XCTAssertEqual(store.status, .subscribed, "willSet 转发后读到的是新值（R-iOS-34）")

        // 之后不再有任何变更：值保持，不回退到旧值
        try? await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(store.status, .subscribed)
    }

    func testIsReadyFollowsLatestValueAndStaysWithoutFurtherChanges() async {
        let stub = MutablePayStub()
        let store = EntitlementStore(pay: stub)
        XCTAssertFalse(store.isReady)

        stub.isEntitlementReady = true
        await waitUntil { store.isReady }
        XCTAssertTrue(store.isReady, "就绪信号差一拍即冷启动必超时（C0 回归点）")

        // 关键断言：此后不再有别的变更，isReady 仍为 true（旧实现会停在旧值 false）
        try? await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertTrue(store.isReady)
        XCTAssertEqual(store.status, .unsubscribed, "无订阅历史的桩：三态应为 unsubscribed")
    }
}
