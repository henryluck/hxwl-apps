@testable import GuardianKit
import SwiftUI
import UIKit
import XCTest

/// 测试反馈（12.28 表 row=35 第 2 条）：切换页面时头像先闪默认头像再变成设置过的头像。
///
/// 根因：`RemoteAvatar` 只用 `AsyncImage`，每次视图重建都从 `.empty` 阶段开始——先渲染占位
/// （系统头像/插画），等 URLSession 从 URLCache 读回后才切到真图。现加进程级 `AvatarImageCache`：
/// 命中时首帧同步出图；`MemberAvatar` 二次构造时直接带缓存图，不再经过占位阶段。
@MainActor
final class AvatarCacheHostTests: XCTestCase {

    override func setUp() {
        super.setUp()
        AvatarImageCache.removeAll()
    }

    private func solidImage(_ color: UIColor, size: CGSize = CGSize(width: 8, height: 8)) -> UIImage {
        UIGraphicsImageRenderer(size: size).image { ctx in
            color.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
        }
    }

    func testCacheReturnsNilBeforeStoreAndImageAfter() {
        let url = URL(string: "https://example.com/avatars/a.jpg")!
        XCTAssertNil(AvatarImageCache.image(for: url), "未加载过不应有缓存")
        let image = solidImage(.purple)
        AvatarImageCache.store(image, for: url)
        XCTAssertTrue(AvatarImageCache.image(for: url) === image, "存后取应是同一实例")
    }

    func testCacheIsPerURL() {
        let a = URL(string: "https://example.com/avatars/a.jpg")!
        let b = URL(string: "https://example.com/avatars/b.jpg")!
        AvatarImageCache.store(solidImage(.red), for: a)
        XCTAssertNil(AvatarImageCache.image(for: b), "不同 URL 不得串缓存")
    }

    func testRemoveAllClearsEverything() {
        let url = URL(string: "https://example.com/avatars/a.jpg")!
        AvatarImageCache.store(solidImage(.red), for: url)
        AvatarImageCache.removeAll()
        XCTAssertNil(AvatarImageCache.image(for: url))
    }

    /// 核心断言：有缓存时 `RemoteAvatar` **构造期**就命中（首帧直接出真图，不先画占位）。
    /// 不查渲染树：SwiftUI `Image(uiImage:)` 由自身绘制，不实例化 UIImageView。
    func testRemoteAvatarHitsCacheAtInitSoFirstFrameIsRealImage() {
        let url = URL(string: "https://example.com/avatars/me.jpg")!
        let uploaded = solidImage(.systemTeal)
        AvatarImageCache.store(uploaded, for: url)

        let remote = RemoteAvatar(url: url) { PlaceholderAvatar(name: "妈妈", slot: 1, diameter: 38) }
        XCTAssertTrue(remote.cached === uploaded, "构造期应同步命中内存缓存——否则首帧先画占位再切换（闪）")
    }

    /// 未命中：加载器成功后写入缓存并把 cached 置位。
    func testRemoteAvatarLoadsThenStoresIntoCache() async throws {
        let url = URL(string: "https://example.com/avatars/loaded.jpg")!
        let downloaded = solidImage(.systemOrange)
        let originalLoad = AvatarImageCache.load
        AvatarImageCache.load = { fetchedURL in fetchedURL == url ? downloaded : nil }
        defer { AvatarImageCache.load = originalLoad }

        let remote = RemoteAvatar(url: url) { PlaceholderAvatar(name: "爸爸", slot: 2, diameter: 38) }
        XCTAssertNil(remote.cached, "未加载过不应命中")
        await remote.loadIfNeeded()
        XCTAssertTrue(AvatarImageCache.image(for: url) === downloaded, "加载成功后应写入内存缓存")
        // `@State` 写入在未挂载的 struct 上不回读（SwiftUI 图语义），不在此断言 remote.cached；
        // 以「后续构造即命中」验证链路——这正是切 Tab 回来时的首帧行为。

        // 二次构造：直接从内存缓存取，首帧即真图，无需再加载
        AvatarImageCache.load = { _ in
            XCTFail("有内存缓存时不应再走网络/磁盘加载"); return nil
        }
        let second = RemoteAvatar(url: url) { PlaceholderAvatar(name: "爸爸", slot: 2, diameter: 38) }
        XCTAssertTrue(second.cached === downloaded, "二次展示首帧应直接是缓存真图")
    }

    func testLoadFailureKeepsPlaceholderAndDoesNotCache() async {
        let url = URL(string: "https://example.com/avatars/missing.jpg")!
        let originalLoad = AvatarImageCache.load
        AvatarImageCache.load = { _ in nil }
        defer { AvatarImageCache.load = originalLoad }

        let remote = RemoteAvatar(url: url) { PlaceholderAvatar(name: "妈妈", slot: 1, diameter: 38) }
        await remote.loadIfNeeded()
        XCTAssertNil(remote.cached, "加载失败应保持占位")
        XCTAssertNil(AvatarImageCache.image(for: url), "失败不得写缓存（否则永远显示不出）")
    }
}
