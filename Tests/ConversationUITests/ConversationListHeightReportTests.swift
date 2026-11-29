#if canImport(UIKit)
import UIKit
import XCTest
@testable import ConversationUI

/// Rows report their rendered height; the list applies the reports together in its next pass.
@MainActor
final class ConversationListHeightReportTests: XCTestCase {
    func testTheLatestReportInOneTickWins() throws {
        let list = ConversationListHarness()
        defer { list.close() }
        list.show((0..<3).map { "m\($0)" })
        list.settle()
        let controller = list.controller
        XCTAssertTrue(controller.geometry.measured.contains("m2"), "the row has rendered and has its height")
        let view = try XCTUnwrap(controller.rowView("m2"))
        let height = view.frame.height
        XCTAssertGreaterThan(height, 0)

        // A passing taller height, then the settled one again, before the list's next pass
        // (seen on iOS 27 after a send: 187 then 57; the row stayed 130 pt too tall).
        controller.reported(height + 130, for: "m2")
        controller.reported(height, for: "m2")
        list.settle()

        XCTAssertEqual(controller.geometry.heights["m2"] ?? 0, height, accuracy: 0.5)
        XCTAssertEqual(view.frame.height, height, accuracy: 0.5, "the stale taller report is not applied")
    }

    func testANewHeightReportedTwiceIsApplied() throws {
        let list = ConversationListHarness()
        defer { list.close() }
        list.show((0..<3).map { "m\($0)" })
        list.settle()
        let controller = list.controller
        let view = try XCTUnwrap(controller.rowView("m2"))
        let height = view.frame.height

        controller.reported(height + 40, for: "m2")
        controller.reported(height + 40, for: "m2")
        list.settle()

        XCTAssertEqual(controller.geometry.heights["m2"] ?? 0, height + 40, accuracy: 0.5)
    }
}
#endif
