import XCTest
@testable import ConversationUI

/// The two things a reader sees when the model behind a list is wrong: a row that goes away and
/// comes back, and rows that move down while the list follows the latest one.
final class ConversationJumpDetectorTests: XCTestCase {
    private func drawn(_ rows: KeyValuePairs<String, Double>) -> [(id: String, aboveBottom: Double)] {
        rows.map { (id: $0.key, aboveBottom: $0.value) }
    }

    func testARowThatLeavesAndComesBackWithinTwoSecondsIsAJump() {
        var detector = ConversationJumpDetector()
        XCTAssertEqual(detector.pass(ids: ["m1", "c1"], visible: [], following: true, now: 10, cause: "send"), [])
        XCTAssertEqual(detector.pass(ids: ["m1"], visible: [], following: true, now: 10.5, cause: "receipt"), [])
        let back = detector.pass(ids: ["m1", "c1"], visible: [], following: true, now: 12, cause: "sync")
        XCTAssertEqual(back, [ConversationJump(kind: .returned, row: "c1", rows: 1, amount: 1.5, cause: "sync")])
        XCTAssertEqual(detector.pass(ids: ["m1"], visible: [], following: true, now: 13, cause: "delete"), [])
        XCTAssertEqual(detector.pass(ids: ["m1", "c1"], visible: [], following: true, now: 15.5, cause: "sync"), [],
                       "later than two seconds is a new row, not the same jump")
    }

    func testAVisibleRowThatMovesDownWhileFollowingIsAJump() {
        var detector = ConversationJumpDetector()
        _ = detector.pass(ids: ["m1", "m2", "c1"], visible: drawn(["m1": 176, "m2": 88, "c1": 0]), following: true, now: 0, cause: "send")
        let jumps = detector.pass(ids: ["m1", "m2"], visible: drawn(["m1": 88, "m2": 0]), following: true, now: 0.1, cause: "receipt")
        XCTAssertEqual(jumps, [ConversationJump(kind: .movedDown, row: "m1", rows: 2, amount: 88, cause: "receipt")])
    }

    func testRowsThatMoveUpOrStayAreNotJumps() {
        var detector = ConversationJumpDetector()
        _ = detector.pass(ids: ["m1", "m2"], visible: drawn(["m1": 88, "m2": 0]), following: true, now: 0, cause: "open")
        XCTAssertEqual(detector.pass(ids: ["m1", "m2", "c1"], visible: drawn(["m1": 176, "m2": 88, "c1": 0]), following: true, now: 1, cause: "send"), [],
                       "a new row at the end moves the rows above it up")
        XCTAssertEqual(detector.pass(ids: ["m1", "m2", "c1"], visible: drawn(["m2": 88, "c1": 0]), following: true, now: 2, cause: "inset"), [],
                       "a keyboard changes how many rows show, not where they are above the bottom")
        XCTAssertEqual(detector.pass(ids: ["m1", "m2", "c1"], visible: drawn(["m2": 87.4, "c1": 0]), following: true, now: 3, cause: "height"), [],
                       "rounding")
    }

    func testAReaderWhoScrolledAwayIsNotChecked() {
        var detector = ConversationJumpDetector()
        _ = detector.pass(ids: ["m1", "m2"], visible: drawn(["m1": 300, "m2": 200]), following: false, now: 0, cause: "scroll")
        XCTAssertEqual(detector.pass(ids: ["m1", "m2"], visible: drawn(["m1": 200, "m2": 100]), following: false, now: 1, cause: "scroll"), [])
        XCTAssertEqual(detector.pass(ids: ["m1", "m2"], visible: drawn(["m1": 88, "m2": 0]), following: true, now: 2, cause: "update"), [],
                       "the pass that starts following again has nothing to compare with")
        XCTAssertEqual(detector.pass(ids: ["m1", "m2"], visible: drawn(["m1": 60, "m2": 0]), following: true, now: 3, cause: "height").map(\.kind), [.movedDown])
    }
}

#if canImport(UIKit)
import UIKit

/// The row orders a conversation model gives the list, replayed through the real controller.
@MainActor
final class ConversationListJumpTests: XCTestCase {
    private typealias Harness = ConversationListHarness

    func testARowThatLeavesAtTheReceiptAndReturnsAtTheSyncIsReported() {
        let list = Harness()
        defer { list.close() }
        var found: [ConversationJump] = []
        list.controller.onJump = { found.append($0) }
        let earlier = (0..<10).map { "m\($0)" }
        list.show(earlier, cause: "open")
        list.settle()
        list.show(earlier + ["c1"], cause: "send")
        list.settle()
        XCTAssertEqual(found, [], "a new last row moves the others up")

        list.show(earlier, cause: "receipt")
        list.settle()
        XCTAssertEqual(found.map(\.kind), [.movedDown])
        XCTAssertEqual(found.first?.amount ?? 0, 88, accuracy: 0.5, "the row and its gap")
        XCTAssertEqual(found.first?.cause, "receipt")

        list.show(earlier + ["c1"], cause: "sync")
        list.settle()
        XCTAssertEqual(found.map(\.kind), [.movedDown, .returned])
        XCTAssertEqual(found.last?.row, "c1")
        XCTAssertEqual(found.last?.cause, "sync")
    }

    func testTheOrdersOfOneTimelineMoveNoRowDownAndBuildNoRowTwice() throws {
        let list = Harness()
        defer { list.close() }
        var found: [ConversationJump] = []
        list.controller.onJump = { found.append($0) }
        let earlier = (0..<10).map { Harness.row("m\($0)") }
        list.show(rows: earlier, cause: "open")
        list.settle()

        // A plain message: the tap, the receipt, a page that does not have it yet, the sync.
        list.show(rows: earlier + [Harness.row("c1")], cause: "send")
        list.settle()
        let own = try XCTUnwrap(list.controller.rowView("c1"))
        list.show(rows: earlier + [Harness.row("c1")], cause: "receipt")
        list.show(rows: earlier + [Harness.row("c1")], cause: "record")
        list.settle()
        let sent = earlier + [Harness.row("c1", revision: 1)]
        list.show(rows: sent, cause: "sync")
        list.settle()

        // Someone else's earlier message goes above the message the server has not placed.
        list.show(rows: sent + [Harness.row("c2")], cause: "send")
        list.settle()
        let placed = sent + [Harness.row("m10"), Harness.row("c2")]
        list.show(rows: placed, cause: "sync")
        list.settle()

        // An ask: the reply is one row from Thinking to its last word.
        let asked = placed + [Harness.row("c3")]
        list.show(rows: asked + [Harness.row("reply:c3", height: 32)], cause: "send")
        list.settle()
        let reply = try XCTUnwrap(list.controller.rowView("reply:c3"))
        list.show(rows: asked + [Harness.row("reply:c3", height: 32)], cause: "receipt")
        for (revision, height) in [(1, 60), (2, 140), (3, 260)] {
            list.show(rows: asked + [Harness.row("reply:c3", height: CGFloat(height), revision: revision)], cause: "stream")
            list.settle()
        }
        list.show(rows: asked + [Harness.row("reply:c3", height: 268, revision: 4)], cause: "sync")
        list.settle()

        XCTAssertEqual(found, [], "no row left and returned, and no visible row moved down")
        XCTAssertTrue(list.controller.rowView("c1") === own, "the message is one view from the tap to the server copy")
        XCTAssertTrue(list.controller.rowView("reply:c3") === reply, "the reply is one view from Thinking to its text")
    }

    func testWithoutAHandlerNothingIsMeasured() {
        let list = Harness()
        defer { list.close() }
        let earlier = (0..<10).map { "m\($0)" }
        list.show(earlier + ["c1"])
        list.settle()
        list.show(earlier)
        list.settle()
        var found: [ConversationJump] = []
        list.controller.onJump = { found.append($0) }
        list.show(earlier + ["c1"], cause: "sync")
        list.settle()
        XCTAssertEqual(found, [], "a handler set later starts from what the list shows now")
    }
}
#endif
