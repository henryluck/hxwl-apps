import XCTest
@testable import GuardianCore

/// LegalText：法条 markdown-lite 块解析（# 标题 / ## 小节 / - 条目 / 其余正文）
final class LegalTextTests: XCTestCase {
    func testParsesTitleSectionBodyAndBullet() {
        let source = """
        # 隐私政策
        ## 一、信息收集
        我们收集以下信息：
        - 位置信息
        - 设备信息
        """
        let blocks = LegalText.blocks(source)
        XCTAssertEqual(blocks.first?.style, .title)
        XCTAssertEqual(blocks.first?.text, "隐私政策")
        XCTAssertEqual(blocks[1].style, .section)
        XCTAssertEqual(blocks[1].text, "一、信息收集")
        XCTAssertEqual(blocks[2].style, .body)
        XCTAssertTrue(blocks[3..<(3 + 2)].allSatisfy { $0.style == .bullet })
        XCTAssertEqual(blocks[3].text, "位置信息")
    }

    func testSkipsBlankLinesAndKeepsPlainText() {
        let blocks = LegalText.blocks("第一段\n\n第二段")
        XCTAssertEqual(blocks.map(\.style), [.body, .body])
        XCTAssertEqual(blocks.map(\.text), ["第一段", "第二段"])
    }

    func testIndentationAndMarkerSpacing() {
        // "  # " 与 "#x"（无空格）都不是标题；"-x" 不是条目
        let blocks = LegalText.blocks("  # 缩进的井号\n#无空格\n-无空格\n- 真条目")
        XCTAssertEqual(blocks.map(\.style), [.body, .body, .body, .bullet])
        XCTAssertEqual(blocks[1].text, "#无空格")
        XCTAssertEqual(blocks[2].text, "-无空格")
    }

    func testPlaceholderCarriesReplaceMarker() {
        // 占位正文必须写明「待替换为正式文本」（上线配置清单项）
        XCTAssertTrue(LegalText.placeholderPrivacy.contains("待替换为正式文本"))
        XCTAssertTrue(LegalText.placeholderTerms.contains("待替换为正式文本"))
    }
}
