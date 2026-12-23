import XCTest
@testable import GuardianCore

/// LockPolicy：spec §5.4 的上锁区块、遮罩提示与底部按钮文案（文案逐字取原型）。
final class LockPolicyTests: XCTestCase {

    // MARK: 区块集合

    func testLockBlockCasesMatchSpec54Blocks() {
        // 子女首页〔位置、快捷联系、今日动态〕；动态页〔近 7 天概况、全部动态〕；
        // 设置页〔家庭成员、家庭设置〕；父母端〔联系、SOS、今日动态〕——共 10 个
        XCTAssertEqual(Set(LockBlock.allCases).count, 10)
        XCTAssertEqual(LockBlock.childLocation.rawValue, "child_location")
        XCTAssertEqual(LockBlock.childContact.rawValue, "child_contact")
        XCTAssertEqual(LockBlock.childFeed.rawValue, "child_feed")
        XCTAssertEqual(LockBlock.activityWeek.rawValue, "activity_week")
        XCTAssertEqual(LockBlock.activityHistory.rawValue, "activity_history")
        XCTAssertEqual(LockBlock.settingsMembers.rawValue, "settings_members")
        XCTAssertEqual(LockBlock.settingsRules.rawValue, "settings_rules")
        XCTAssertEqual(LockBlock.parentContact.rawValue, "parent_contact")
        XCTAssertEqual(LockBlock.parentSOS.rawValue, "parent_sos")
        XCTAssertEqual(LockBlock.parentFeed.rawValue, "parent_feed")
    }

    // MARK: 已订阅全部解锁

    func testSubscribedUnlocksEverything() {
        for block in LockBlock.allCases {
            XCTAssertFalse(LockPolicy.isLocked(block, status: .subscribed))
            XCTAssertEqual(LockPolicy.maskText(block, status: .subscribed, role: .child), "")
            XCTAssertEqual(LockPolicy.maskText(block, status: .subscribed, role: .parent), "")
        }
        XCTAssertEqual(LockPolicy.bottomButtonText(status: .subscribed), "")
        XCTAssertEqual(LockPolicy.siblingContactMaskText(status: .subscribed), "")
        for lock in LockPolicy.blockLocks(status: .subscribed, role: .child) {
            XCTAssertFalse(lock.isLocked)
            XCTAssertEqual(lock.maskText, "")
        }
    }

    // MARK: 未订阅：遮罩提示逐字等于原型

    func testUnsubscribedMaskTextsVerbatim() {
        let child = FamilyRole.child
        XCTAssertEqual(LockPolicy.maskText(.childLocation, status: .unsubscribed, role: child),
                       "实时位置与轨迹 · 点击解锁")
        XCTAssertEqual(LockPolicy.maskText(.childContact, status: .unsubscribed, role: child),
                       "快捷问候与通话 · 点击解锁")
        XCTAssertEqual(LockPolicy.maskText(.childFeed, status: .unsubscribed, role: child),
                       "今日家庭动态 · 点击解锁")
        XCTAssertEqual(LockPolicy.maskText(.activityWeek, status: .unsubscribed, role: child),
                       "近 7 天守护概况 · 点击解锁")
        XCTAssertEqual(LockPolicy.maskText(.activityHistory, status: .unsubscribed, role: child),
                       "全部历史动态 · 点击解锁")
        XCTAssertEqual(LockPolicy.maskText(.settingsMembers, status: .unsubscribed, role: child),
                       "家庭成员管理 · 点击解锁")
        XCTAssertEqual(LockPolicy.maskText(.settingsRules, status: .unsubscribed, role: child),
                       "围栏与久未出门设置 · 点击解锁")
        XCTAssertEqual(LockPolicy.maskText(.parentContact, status: .unsubscribed, role: .parent),
                       "报平安与一键通话 · 点击解锁")
        XCTAssertEqual(LockPolicy.maskText(.parentSOS, status: .unsubscribed, role: .parent),
                       "SOS 长按紧急求助 · 点击解锁")
        XCTAssertEqual(LockPolicy.maskText(.parentFeed, status: .unsubscribed, role: .parent),
                       "全家今日动态 · 点击解锁")
    }

    // MARK: 未订阅：底部按钮文案

    func testUnsubscribedBottomButton() {
        XCTAssertEqual(LockPolicy.bottomButtonText(status: .unsubscribed), "立即解锁守护家人")
    }

    // MARK: 过期：只锁互动环节，展示类放行（2026-12-23 口径：过期不清家庭数据）

    /// 展示类区块：首页今日动态（两端）、近 7 天概况、全部历史动态。
    private static let displayOnly: Set<LockBlock> = [.childFeed, .parentFeed, .activityWeek, .activityHistory]

    func testDisplayOnlySetIsExactlyTheFourShowBlocks() {
        for block in LockBlock.allCases {
            XCTAssertEqual(block.isDisplayOnly, Self.displayOnly.contains(block), "\(block)")
        }
    }

    func testExpiredUnlocksDisplayBlocks() {
        for block in Self.displayOnly {
            XCTAssertFalse(LockPolicy.isLocked(block, status: .expired), "\(block)")
            XCTAssertEqual(LockPolicy.maskText(block, status: .expired, role: .child), "")
            XCTAssertEqual(LockPolicy.maskText(block, status: .expired, role: .parent), "")
        }
    }

    func testExpiredStillLocksInteractionBlocksWithRenewCopy() {
        for block in LockBlock.allCases where !block.isDisplayOnly {
            XCTAssertTrue(LockPolicy.isLocked(block, status: .expired), "\(block)")
            XCTAssertEqual(LockPolicy.maskText(block, status: .expired, role: .child),
                           "会员已过期 · 点击续费")
            XCTAssertEqual(LockPolicy.maskText(block, status: .expired, role: .parent),
                           "会员已过期 · 点击续费")
        }
        // 位置/轨迹、快捷联系、邀请成员、SOS —— 用户点名的互动环节都必须仍在锁内
        for block in [LockBlock.childLocation, .childContact, .settingsMembers, .parentSOS, .parentContact] {
            XCTAssertTrue(LockPolicy.isLocked(block, status: .expired), "\(block)")
        }
        XCTAssertEqual(LockPolicy.bottomButtonText(status: .expired), "立即续费守护家人")
        XCTAssertEqual(LockPolicy.siblingContactMaskText(status: .expired), "会员已过期 · 点击续费")
    }

    func testInteractionLockedIsFalseOnlyWhenSubscribed() {
        XCTAssertFalse(LockPolicy.isInteractionLocked(status: .subscribed))
        XCTAssertTrue(LockPolicy.isInteractionLocked(status: .unsubscribed))
        XCTAssertTrue(LockPolicy.isInteractionLocked(status: .expired))
    }

    func testUnsubscribedStillLocksEverythingIncludingDisplayBlocks() {
        for block in LockBlock.allCases {
            XCTAssertTrue(LockPolicy.isLocked(block, status: .unsubscribed), "\(block)")
        }
    }

    // MARK: 角色差异：settingsMembers 在父母端家庭设置的文案

    func testSettingsMembersMaskDiffersByRole() {
        XCTAssertEqual(LockPolicy.maskText(.settingsMembers, status: .unsubscribed, role: .parent),
                       "家庭成员与邀请 · 点击解锁")
        XCTAssertEqual(LockPolicy.maskText(.settingsMembers, status: .unsubscribed, role: .child),
                       "家庭成员管理 · 点击解锁")
    }

    // MARK: 子女首页「日常快捷联系」卡的第二种文案

    func testSiblingContactMaskText() {
        XCTAssertEqual(LockPolicy.siblingContactMaskText(status: .unsubscribed), "日常快捷联系 · 点击解锁")
    }

    // MARK: blockLocks 的完整输出

    func testBlockLocksOrderAndValues() {
        let locks = LockPolicy.blockLocks(status: .unsubscribed, role: .child)
        XCTAssertEqual(locks.map(\.block), LockBlock.allCases.map { $0 })
        XCTAssertTrue(locks.allSatisfy { $0.isLocked && !$0.maskText.isEmpty })
    }

    // MARK: SOS 弹窗提示

    func testSOSResponseHintVerbatim() {
        XCTAssertEqual(LockPolicy.sosResponseHint, "可查看求助位置，响应需订阅")
    }
}
