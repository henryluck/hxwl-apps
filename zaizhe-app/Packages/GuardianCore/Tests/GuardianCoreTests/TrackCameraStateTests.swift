import XCTest
@testable import GuardianCore

/// 轨迹页相机指令状态（Task 48 收尾修复 C-1；复刻 AMapMapConfig.centerToken
/// 「token 变化才执行」的口径：id 单调递增、0 = 无指令，协调器只认 id 变化）。
final class TrackCameraStateTests: XCTestCase {

    func testInitialStateIsNoInstruction() {
        let state = TrackCameraState()
        XCTAssertEqual(state.id, 0, "0 = 无指令（与 centerToken 初值口径一致）")
        XCTAssertNil(state.action)
    }

    func testPerformZoomInIncrementsIDAndSetsAction() {
        var state = TrackCameraState()
        state.perform(.zoomIn)
        XCTAssertEqual(state.id, 1, "id 单调递增")
        XCTAssertEqual(state.action, .zoomIn)
    }

    func testPerformZoomOutAndRecenterCarryActions() {
        var state = TrackCameraState()
        state.perform(.zoomOut)
        XCTAssertEqual(state.id, 1)
        XCTAssertEqual(state.action, .zoomOut)
        state.perform(.recenter)
        XCTAssertEqual(state.id, 2, "连续指令 id 继续递增（协调器按变化执行）")
        XCTAssertEqual(state.action, .recenter)
    }
}
