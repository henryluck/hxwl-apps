import Foundation

/// 法条文本的极简渲染模型（App 内协议页用；不引入 markdown 依赖）。
/// 「可替换承载结构」：正文放 `Resources/Legal/{privacy,terms}.md`，本类型只做
/// 行级解析 —— `# ` 标题、`## ` 小节、`- ` 条目、其余正文；空行跳过。
/// 识别规则从严：井号必须顶格且后随空格，条目必须顶格 `- `（缩进行按正文渲染）。
public enum LegalText {
    public struct Block: Equatable {
        public enum Style: Equatable { case title, section, body, bullet }
        public let style: Style
        public let text: String

        public init(style: Style, text: String) {
            self.style = style
            self.text = text
        }
    }

    public static func blocks(_ source: String) -> [Block] {
        source.split(separator: "\n", omittingEmptySubsequences: true).map { rawLine in
            let line = String(rawLine)
            if line.hasPrefix("# ") {
                return Block(style: .title, text: String(line.dropFirst(2)))
            }
            if line.hasPrefix("## ") {
                return Block(style: .section, text: String(line.dropFirst(3)))
            }
            if line.hasPrefix("- ") {
                return Block(style: .bullet, text: String(line.dropFirst(2)))
            }
            return Block(style: .body, text: line)
        }
    }

    /// bundle 里 `Resources/Legal/{privacy,terms}.md` 缺失时的兜底正文
    /// （自拟占位；正式文本上线前由用户提供的法律文本替换，见 `docs/launch-checklist.md`）。
    public static let placeholderPrivacy = """
        # 隐私政策
        正式文本待提供：本页面为占位内容，待替换为正式文本。
        上线前由运营提供正式《隐私政策》全文，替换 `Resources/Legal/privacy.md` 即可，无需改代码。
        """
    public static let placeholderTerms = """
        # 用户协议
        正式文本待提供：本页面为占位内容，待替换为正式文本。
        上线前由运营提供正式《用户协议》全文，替换 `Resources/Legal/terms.md` 即可，无需改代码。
        """
}
