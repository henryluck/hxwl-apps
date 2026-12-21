import XCTest
import CoreKit
import GuardianCore
@testable import GuardianKit

/// Task 48 修复轮 WP-B 的视觉对齐回归锚（宿主纯逻辑，无 UI）。
/// R-48-6：父母端首页底部解锁条的显隐口径——仅未订阅 / 过期显示（与 ChildHomeView
/// 同口径：经 LockPolicy 判定，页面不自判订阅态）。修复前的实现写成
/// `!LockPolicy.isLocked(...)`，条件反了：已订阅反而显示一条文案为空的紫色胶囊。
@MainActor
final class Task48BVisualHostTests: XCTestCase {

    func testParentHomeBottomUnlockBarVisibilityMatchesLockPolicy() {
        XCTAssertTrue(ParentHomeView.showsBottomUnlockBar(.unsubscribed),
                      "未订阅 → 显示底部解锁条")
        XCTAssertTrue(ParentHomeView.showsBottomUnlockBar(.expired),
                      "会员过期 → 显示底部解锁条")
        XCTAssertFalse(ParentHomeView.showsBottomUnlockBar(.subscribed),
                       "已订阅 → 不显示底部解锁条（R-48-6：修复前写反）")
    }
}
