#if canImport(UIKit)
import UIKit
import XCTest
@testable import ConversationUI

/// A rendered row whose content changes takes its new height in the same update, together with
/// the rows added or removed beside it: the reader never sees a frame with only part of the change.
@MainActor
final class ConversationListUpdateTests: XCTestCase {
    private typealias Harness = ConversationListHarness

    private func bottomGap(_ list: Harness) throws -> CGFloat {
        let scroll = try XCTUnwrap(list.controller.view as? UIScrollView)
        return scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom - scroll.contentOffset.y
    }

    func testARenderedRowWhoseContentChangesTakesItsNewHeightInTheSameUpdate() throws {
        let list = Harness()
        defer { list.close() }
        let ids = (0..<12).map { "m\($0)" }
        list.show(ids)
        list.settle()
        let view = try XCTUnwrap(list.controller.rowView("m11"))
        XCTAssertEqual(view.frame.height, 80, accuracy: 0.5)

        list.show(rows: ids.dropLast().map { Harness.row($0) } + [Harness.row("m11", height: 200, revision: 1)])

        XCTAssertEqual(list.controller.geometry.heights["m11"] ?? 0, 200, accuracy: 0.5, "measured in this update, not after a report")
        XCTAssertEqual(view.frame.height, 200, accuracy: 0.5, "the same view, placed at its new height")
        XCTAssertEqual(try bottomGap(list), 0, accuracy: 0.5, "the bottom stays in place")
        list.settle()
        XCTAssertEqual(view.frame.height, 200, accuracy: 0.5)
    }

    func testAThinkingRowRemovedAsTheReplyGrowsMovesTheListOnce() throws {
        let list = Harness()
        defer { list.close() }
        let earlier = (0..<10).map { Harness.row("m\($0)") }
        list.show(rows: earlier + [Harness.row("reply", height: 80), Harness.row("thinking", height: 32)])
        list.settle()
        let reply = try XCTUnwrap(list.controller.rowView("reply"))
        let earlierRow = try XCTUnwrap(list.controller.rowView("m9"))
        let before = earlierRow.convert(earlierRow.bounds, to: list.window).minY

        list.show(rows: earlier + [Harness.row("reply", height: 122, revision: 1)])

        XCTAssertNil(list.controller.rowView("thinking"))
        XCTAssertEqual(reply.frame.height, 122, accuracy: 0.5)
        XCTAssertEqual(try bottomGap(list), 0, accuracy: 0.5)
        let after = earlierRow.convert(earlierRow.bounds, to: list.window).minY
        XCTAssertEqual(after, before - 2, accuracy: 0.5, "42 pt added, 40 pt (row and gap) removed: one move of 2 pt up")
        list.settle()
        XCTAssertEqual(earlierRow.convert(earlierRow.bounds, to: list.window).minY, after, accuracy: 0.5, "no later correction")
    }
}
#endif
