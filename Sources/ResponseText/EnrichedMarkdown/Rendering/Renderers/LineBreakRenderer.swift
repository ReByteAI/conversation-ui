import UIKit

final class LineBreakRenderer: NodeRenderer {
    private let separator: String

    init(endsParagraph: Bool) {
        separator = endsParagraph ? "\n" : "\u{2028}"
    }

    func render(node: MarkdownASTNode, into output: NSMutableAttributedString, context: RenderContext) {
        let lineBreak = NSAttributedString(
            string: separator,
            attributes: context.getTextAttributes()
        )
        output.append(lineBreak)
    }
}
