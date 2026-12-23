import XCTest
import UIKit
@testable import ResponseText

@MainActor final class ResponseMessageMenuTests: XCTestCase {
    private func view(_ source: String) -> ResponseMarkdownTextView {
        let textView = ResponseMarkdownTextView()
        textView.frame = CGRect(x: 0, y: 0, width: 340, height: 900)
        textView.setMarkdownAttributedText(MarkdownRenderer.renderLaTeX(ResponseMath(source).renderedMarkdown, config: .baseline()))
        textView.layoutIfNeeded()
        return textView
    }

    func testMessageMenuCannotStartNativeSelectionAndCancelReleasesSnapshot() throws {
        let textView = view("First paragraph.\n\nSecond paragraph.")
        let controller = textView.messageMenu
        var active: [Bool] = []
        textView.onInteractionChanged = { active.append($0) }
        XCTAssertFalse(textView.canBecomeFirstResponder)
        let configuration = try XCTUnwrap(controller.configuration(at: CGPoint(x: 15, y: 12)))
        let interaction = UIContextMenuInteraction(delegate: controller)
        controller.contextMenuInteraction(interaction, willDisplayMenuFor: configuration, animator: nil)
        XCTAssertTrue(controller.isInteracting)
        XCTAssertFalse(textView.canBecomeFirstResponder)
        XCTAssertEqual(textView.selectedRange.length, 0)
        controller.contextMenuInteraction(interaction, willEndFor: configuration, animator: nil)
        XCTAssertFalse(controller.isInteracting)
        XCTAssertEqual(active, [true, false])
    }

    func testMessageCopyIncludesWholeRenderedResponseWithoutChangingSelection() {
        let textView = view(#"""
        ## Heading

        Before $x^2$ and after.

        | Item | Formula |
        | --- | --- |
        | Tea | $nx^{n-1}$ |

        Last paragraph.
        """#)
        textView.pasteboard = .withUniqueName()
        defer { UIPasteboard.remove(withName: textView.pasteboard.name) }
        textView.selectedRange = NSRange(location: 0, length: 0)
        textView.messageMenu.copyResponse()
        let copied = textView.pasteboard.string ?? ""
        XCTAssertTrue(copied.contains("Heading"), copied)
        XCTAssertTrue(copied.contains("Before $x^2$ and after."), copied)
        XCTAssertTrue(copied.contains("Item\tFormula\nTea\t$nx^{n-1}$"), copied)
        XCTAssertTrue(copied.contains("Last paragraph."), copied)
        XCTAssertNotNil(textView.pasteboard.value(forPasteboardType: "public.html"))
        XCTAssertEqual(textView.selectedRange.length, 0)
        XCTAssertFalse(textView.messageMenu.isInteracting)
        XCTAssertFalse(textView.canBecomeFirstResponder)
    }

    private func actionTitles(_ actions: MarkdownMessageActions) -> [String] {
        let overlay = ResponseActionsOverlay(textView: view("Reply text."), actions: actions, sourceRect: .zero)
        overlay.loadViewIfNeeded()
        func buttons(_ view: UIView) -> [UIButton] {
            if let button = view as? UIButton { return [button] }
            return view.subviews.flatMap(buttons)
        }
        return buttons(overlay.view).compactMap { $0.configuration?.title }
    }

    func testOverlaySelectActionUsesTheHostTitle() {
        XCTAssertEqual(actionTitles(MarkdownMessageActions()), ["Copy", "Select", "Share"])
        XCTAssertEqual(actionTitles(MarkdownMessageActions(reply: {}, selectTitle: "Select text")), ["Reply", "Copy", "Select text", "Share"])
        let overlay = ResponseActionsOverlay(textView: view("Reply text."), actions: MarkdownMessageActions(selectTitle: "Select text"), sourceRect: .zero)
        overlay.loadViewIfNeeded()
        XCTAssertNotNil(Self.subview(of: overlay.view, id: "message.menu.select"), "The identifier stays the same whatever the title")
    }

    func testOverlayInsertsHostActionsBetweenReplyAndCopy() {
        let extras: [MarkdownMessageActions.ExtraAction] = [
            .init(id: "ask", title: "Ask agent", systemImage: "sparkles", perform: {}),
            .init(id: "bookmark", title: "Bookmark", systemImage: "bookmark", perform: {}),
        ]
        XCTAssertEqual(actionTitles(MarkdownMessageActions(reply: {}, extraActions: extras)),
                       ["Reply", "Ask agent", "Bookmark", "Copy", "Select", "Share"])
        XCTAssertEqual(actionTitles(MarkdownMessageActions(extraActions: extras)),
                       ["Ask agent", "Bookmark", "Copy", "Select", "Share"])
    }

    func testBubbleMenuShowsTheResponseWhereAndAsWideAsItsBubble() throws {
        let bubble = MarkdownMessageBubble(insets: NSDirectionalEdgeInsets(top: 11, leading: 17, bottom: 11, trailing: 17),
                                           topLeading: 21, bottomLeading: 21, bottomTrailing: 5, topTrailing: 21)
        func layout(_ actions: MarkdownMessageActions, source: CGRect) -> ResponseActionsOverlay {
            let overlay = ResponseActionsOverlay(textView: view("Short bubble."), actions: actions, sourceRect: source)
            overlay.view.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
            overlay.view.layoutIfNeeded(); overlay.view.layoutIfNeeded()
            return overlay
        }
        let own = layout(MarkdownMessageActions(reply: {}, bubble: bubble), source: CGRect(x: 220, y: 300, width: 130, height: 22))
        let card = try XCTUnwrap(Self.subview(of: own.view, id: "message.menu.bubble"))
        let frame = card.convert(card.bounds, to: own.view)
        XCTAssertEqual(frame.minX, 203, accuracy: 0.5, "The bubble's own place")
        XCTAssertEqual(frame.width, 164, accuracy: 0.5, "The bubble's own width")
        XCTAssertEqual(frame.minY, 289, accuracy: 0.5)
        let reply = try XCTUnwrap(Self.subview(of: own.view, id: "message.menu.reply"))
        XCTAssertGreaterThan(reply.convert(reply.bounds, to: own.view).midX, own.view.bounds.midX, "The menu sits on the bubble's side")

        let member = layout(MarkdownMessageActions(reply: {}, bubble: bubble), source: CGRect(x: 70, y: 300, width: 130, height: 22))
        let memberCard = try XCTUnwrap(Self.subview(of: member.view, id: "message.menu.bubble"))
        XCTAssertEqual(memberCard.convert(memberCard.bounds, to: member.view).minX, 53, accuracy: 0.5)
        let memberReply = try XCTUnwrap(Self.subview(of: member.view, id: "message.menu.reply"))
        XCTAssertLessThan(memberReply.convert(memberReply.bounds, to: member.view).midX, member.view.bounds.midX)

        XCTAssertNil(Self.subview(of: layout(MarkdownMessageActions(reply: {}), source: CGRect(x: 16, y: 300, width: 300, height: 22)).view,
                                  id: "message.menu.bubble"), "Without a bubble the response keeps its full-width card")
    }

    private static func subview(of view: UIView, id: String) -> UIView? {
        if view.accessibilityIdentifier == id { return view }
        return view.subviews.lazy.compactMap { subview(of: $0, id: id) }.first
    }

    func testHardBreaksCopyAsNewlinesAndAPlainTextSourceCopiesVerbatim() {
        let textView = view("\u{200B} Line one  \nLine two")
        textView.pasteboard = .withUniqueName()
        defer { UIPasteboard.remove(withName: textView.pasteboard.name) }
        XCTAssertEqual(textView.attributedText.string, "\u{200B} Line one\u{2028}Line two")
        textView.messageMenu.copyResponse()
        XCTAssertEqual(textView.pasteboard.string, " Line one\nLine two")
        XCTAssertEqual(textView.messageMenu.readableResponse(), " Line one\nLine two")
        let coordinator = MarkdownTextViewRepresentable.Coordinator()
        let markdownItems = coordinator.textView(textView, editMenuForTextIn: NSRange(location: 2, length: 4), suggestedActions: [])
        XCTAssertTrue(markdownItems?.children.contains { $0 is UIMenu } ?? false)

        textView.plainTextSource = " Typed *as is*\n\nLine two"
        textView.messageMenu.copyResponse()
        XCTAssertEqual(textView.pasteboard.string, " Typed *as is*\n\nLine two")
        XCTAssertNil(textView.pasteboard.value(forPasteboardType: "public.html"))
        XCTAssertEqual(textView.messageMenu.readableResponse(), " Typed *as is*\n\nLine two")

        textView.selectedRange = NSRange(location: 0, length: 13)
        textView.copy(nil)
        XCTAssertEqual(textView.pasteboard.string, " Line one\nLi")
        XCTAssertNil(textView.pasteboard.value(forPasteboardType: "public.html"))
        let plainItems = coordinator.textView(textView, editMenuForTextIn: NSRange(location: 2, length: 4), suggestedActions: [])
        XCTAssertFalse(plainItems?.children.contains { $0 is UIMenu } ?? true, "No Markdown items for plain text")
    }

    func testLineBreaksThatEndParagraphsKeepTheHeightAndLayOutManyLinesFast() {
        var config = MarkdownStyleConfig.baseline()
        config.paragraph.lineHeight = 24
        config.paragraph.marginTop = 0
        config.paragraph.marginBottom = 0
        func height(_ text: String, _ ends: Bool) -> CGFloat {
            let flags = Md4cFlags(hardSoftBreaks: true, preserveBlankLines: true, lineBreaksEndParagraphs: ends)
            let rendered = MarkdownRenderer.render(text, config: config, flags: flags)
            XCTAssertEqual(rendered.string.contains("\u{2028}"), !ends)
            XCTAssertEqual(MarkdownTextView.pasteboardText(of: rendered, in: NSRange(location: 0, length: rendered.length)), text)
            let textView = ResponseMarkdownTextView()
            textView.setMarkdownAttributedText(rendered)
            return textView.sizeThatFits(CGSize(width: 310, height: CGFloat.greatestFiniteMagnitude)).height
        }
        let line = "今天我们讨论一下这个问题，看看有没有更好的办法。"
        let mixed = [line, "短", "plain text and more", line, "end"].joined(separator: "\n")
        XCTAssertEqual(height(mixed, true), height(mixed, false), accuracy: 0.5)

        let start = ContinuousClock.now
        XCTAssertGreaterThan(height(Array(repeating: line, count: 460).joined(separator: "\n"), true), 10_000)
        XCTAssertLessThan(ContinuousClock.now - start, .seconds(1))
    }

    func testParagraphSelectionStartsAtThePressedParagraphAndTrimsNewlines() throws {
        let textView = view("First paragraph.\n\nSecond paragraph with **bold words**.\n\nLast paragraph.")
        let string = textView.attributedText.string as NSString
        let second = string.range(of: "Second paragraph with bold words.")
        let position = try XCTUnwrap(textView.position(from: textView.beginningOfDocument, offset: second.location + 4))
        let caret = textView.caretRect(for: position)
        let selected = textView.messageMenu.paragraphRange(at: CGPoint(x: caret.midX, y: caret.midY))
        XCTAssertEqual(selected, second)
    }

    func testVoiceOverOffersMessageCopyAndSelectText() throws {
        let textView = view("Readable reply.")
        let element = try XCTUnwrap(textView.accessibilityElements?.first as? UIAccessibilityElement)
        let actions = element.accessibilityCustomActions?.map(\.name) ?? []
        XCTAssertTrue(actions.contains("Copy Response"))
        XCTAssertTrue(actions.contains("Select Text"))
    }

    func testSelectionMenuHasNoDoneAndKeepsFormatActionsInMore() throws {
        let textView = view("First paragraph.\n\nSecond paragraph.")
        let coordinator = MarkdownTextViewRepresentable.Coordinator()
        let menu = try XCTUnwrap(coordinator.textView(textView,
            editMenuForTextIn: NSRange(location: 0, length: 5), suggestedActions: []))
        XCTAssertEqual(menu.children.compactMap { ($0 as? UIAction)?.title }, ["Copy", "Select All"])
        let more = try XCTUnwrap(menu.children.compactMap { $0 as? UIMenu }.first)
        XCTAssertEqual(more.title, "More")
        XCTAssertTrue(more.children.contains { ($0 as? UIAction)?.title == "Copy as Markdown" })
    }

    func testAbandonedSelectionCanReopenMessageMenuAndReleaseResponder() throws {
        let textView = view("First paragraph.\n\nSecond paragraph.")
        // Needs a host app's window scene; hosted app suites (Impo NativeTests) run it.
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else {
            throw XCTSkip("No window scene without a host app")
        }
        let previousWindow = scene.windows.first { $0.isKeyWindow }
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIViewController()
        window.rootViewController?.view.addSubview(textView)
        window.makeKeyAndVisible()
        defer { textView.messageMenu.finish(); window.isHidden = true; previousWindow?.makeKey() }

        textView.messageMenu.beginSelection(in: NSRange(location: 0, length: 5))
        XCTAssertEqual(textView.messageMenu.phase, .selection)
        XCTAssertTrue(textView.isFirstResponder)
        XCTAssertGreaterThan(textView.selectedRange.length, 0)
        let rect = textView.messageMenu.selectionMenuTargetRect()
        XCTAssertFalse(rect.isNull)
        XCTAssertGreaterThan(rect.height, 0)

        // No Copy or explicit completion action occurs before this long press.
        XCTAssertNotNil(textView.messageMenu.configuration(at: CGPoint(x: 180, y: 60)))
        XCTAssertEqual(textView.messageMenu.phase, .idle)
        XCTAssertFalse(textView.isFirstResponder)
        XCTAssertEqual(textView.selectedRange.length, 0)
        XCTAssertFalse(textView.canBecomeFirstResponder)
    }

    func testATapOnTheSelectionKeepsItAndATapElsewhereEndsIt() throws {
        let textView = view("First paragraph.\n\nSecond paragraph.")
        // Needs a host app's window scene; hosted app suites (Impo NativeTests) run it.
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else {
            throw XCTSkip("No window scene without a host app")
        }
        let previousWindow = scene.windows.first { $0.isKeyWindow }
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIViewController()
        window.rootViewController?.view.addSubview(textView)
        window.makeKeyAndVisible()
        defer { textView.messageMenu.finish(); window.isHidden = true; previousWindow?.makeKey() }

        textView.messageMenu.beginSelection(in: NSRange(location: 0, length: 16))
        let selected = try XCTUnwrap(textView.selectedTextRange)
        let line = try XCTUnwrap(textView.selectionRects(for: selected).first { !$0.rect.isEmpty }).rect
        XCTAssertTrue(textView.isPointInSelection(CGPoint(x: line.midX, y: line.midY)))

        textView.messageMenu.selectionTapped(at: CGPoint(x: line.midX, y: line.midY))
        XCTAssertEqual(textView.messageMenu.phase, .selection, "A tap on the selected words keeps the selection")
        XCTAssertEqual(textView.selectedRange, NSRange(location: 0, length: 16))
        XCTAssertTrue(textView.isFirstResponder)

        let below = CGPoint(x: line.midX, y: line.maxY + 200)
        XCTAssertFalse(textView.isPointInSelection(below))
        textView.messageMenu.selectionTapped(at: below)
        XCTAssertEqual(textView.messageMenu.phase, .idle, "A tap off the selection ends it")
        XCTAssertEqual(textView.selectedRange.length, 0)
        XCTAssertFalse(textView.isFirstResponder)
    }

    func testHostSelectionActionUsesOnlySelectedRenderedTextAndPreservesRichContent() throws {
        let textView = view("First paragraph.\n\n中文 **selected words** $x^2$.\n\n| A | B |\n| --- | --- |\n| one | two |\n\nLast paragraph.")
        let coordinator = MarkdownTextViewRepresentable.Coordinator()
        coordinator.selectionAction = MarkdownSelectionAction(title: "Ask Rebyte", systemImage: "text.bubble") { _ in }
        let range = (textView.attributedText.string as NSString).range(of: "中文 selected words")
        XCTAssertEqual(MarkdownTextViewRepresentable.Coordinator.selectedText(in: textView, range: range), "中文 selected words")
        let menu = try XCTUnwrap(coordinator.textView(textView, editMenuForTextIn: range, suggestedActions: []))
        XCTAssertEqual(menu.children.compactMap { ($0 as? UIAction)?.title }, ["Ask Rebyte", "Copy", "Select All"])
        let fullText = try XCTUnwrap(MarkdownTextViewRepresentable.Coordinator.selectedText(in: textView,
            range: NSRange(location: 0, length: textView.attributedText.length)))
        XCTAssertTrue(fullText.contains("$x^2$"), fullText)
        XCTAssertTrue(fullText.contains("A\tB\none\ttwo"), fullText)
        XCTAssertFalse(fullText.contains("\u{FFFC}"))
        XCTAssertNil(MarkdownTextViewRepresentable.Coordinator.selectedText(in: textView,
            range: NSRange(location: NSNotFound, length: 1)))
        XCTAssertNil(MarkdownTextViewRepresentable.Coordinator.selectedText(in: textView,
            range: NSRange(location: 0, length: 0)))
    }

    func testHostPicksTheLongPressTrigger() {
        let textView = view("A reply.")
        let menu = textView.messageMenu
        func contextMenu() -> Bool { textView.interactions.contains { ($0 as? UIContextMenuInteraction)?.delegate === menu } }
        func longPress() -> Bool { textView.gestureRecognizers?.contains { $0 is UILongPressGestureRecognizer && $0.delegate === menu } ?? false }
        XCTAssertTrue(contextMenu())
        XCTAssertFalse(longPress())
        menu.style = .actionsOverlay
        XCTAssertFalse(contextMenu())
        XCTAssertTrue(longPress())
        XCTAssertNotNil(menu.prepareMessage(at: CGPoint(x: 15, y: 12)))
        menu.style = .contextMenu
        XCTAssertTrue(contextMenu())
        XCTAssertFalse(longPress())
    }
}
