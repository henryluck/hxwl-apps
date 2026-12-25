import XCTest
import GuardianCore
@testable import GuardianKit
import UIKit

/// 测试反馈 12.22 表 row=7：「分享邀请码给微信」报「不支持的分享类型，无法分享到微信」。
/// 根因是载荷类型——微信分享扩展只收单张图片或单个 https 链接，原混合载荷
/// （标题 + 文案 + zaizhema:// 深链）一律被拒。InviteShareSheet 按目标 Activity 定制载荷。
final class InviteShareSheetHostTests: XCTestCase {

    private let weChatTypes: [UIActivity.ActivityType] = [
        UIActivity.ActivityType("com.tencent.xin.sharetimeline"),
        UIActivity.ActivityType("com.tencent.xin.sharemessage"),
    ]
    private let otherTypes: [UIActivity.ActivityType] = [.message, .mail, .copyToPasteboard]

    private func makeItem(qr: Bool = false) -> WeChatImageItem {
        let qrImage = qr ? InviteQRCode.image(content: "123456") : nil
        return WeChatImageItem(code: "123456", qrImage: qrImage,
                               fallback: UIGraphicsImageRenderer(size: CGSize(width: 10, height: 10)).image { _ in })
    }

    // MARK: 合成图

    func testCompositeImageRendersForCodeOnlyAndWithQR() {
        for qr in [false, true] {
            let image = InviteShareImage.render(code: "123456", qr: qr ? InviteQRCode.image(content: "123456") : nil)
            XCTAssertNotNil(image, "qr=\(qr) 合成图必须能生成")
            XCTAssertEqual(image?.size.width, InviteShareImage.width)
            XCTAssertGreaterThan(image?.size.height ?? 0, 400, "竖版图要放得下标题/邀请码/说明")
        }
    }

    func testCompositeImageWithQRTallerThanCodeOnly() {
        let codeOnly = InviteShareImage.render(code: "123456", qr: nil)
        let withQR = InviteShareImage.render(code: "123456", qr: InviteQRCode.image(content: "123456"))
        XCTAssertGreaterThan(withQR!.size.height, codeOnly!.size.height)
    }

    // MARK: 微信：只给图片（单一载荷，不能是混合数组）

    func testWeChatReceivesSingleImageNotURL() {
        let item = makeItem(qr: true)
        let vc = UIActivityViewController(activityItems: [item], applicationActivities: nil)
        for type in weChatTypes {
            let payload = item.activityViewController(vc, itemForActivityType: type)
            XCTAssertTrue(payload is UIImage, "微信必须收到 UIImage，实际 \(String(describing: payload))")
        }
        XCTAssertTrue(item.activityViewControllerPlaceholderItem(vc) is UIImage)
    }

    func testWeChatSubjectIsEmptySoExtensionTreatsItAsPureImage() {
        let item = makeItem()
        let vc = UIActivityViewController(activityItems: [item], applicationActivities: nil)
        for type in weChatTypes {
            XCTAssertEqual(item.activityViewController(vc, subjectForActivityType: type), "")
        }
    }

    // MARK: 其他 App：保持链接 + 标题（原有行为不变）

    func testOtherActivitiesReceiveURLAndTitle() {
        let item = makeItem()
        let vc = UIActivityViewController(activityItems: [item], applicationActivities: nil)
        for type in otherTypes {
            XCTAssertTrue(item.activityViewController(vc, itemForActivityType: type) is URL,
                          "\(type.rawValue) 应收到邀请深链")
            XCTAssertEqual(item.activityViewController(vc, subjectForActivityType: type), InviteCopy.shareTitle)
        }
    }

    func testWeChatDetectionIsPrefixScopedToTencentXin() {
        // 非微信的第三方 Activity（如微博）不得被误判成微信
        let item = makeItem()
        let vc = UIActivityViewController(activityItems: [item], applicationActivities: nil)
        let weibo = UIActivity.ActivityType("com.sinaweibo.share")
        XCTAssertFalse(item.activityViewController(vc, itemForActivityType: weibo) is UIImage)
    }
}
