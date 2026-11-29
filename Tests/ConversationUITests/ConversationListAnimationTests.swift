#if canImport(UIKit)
import UIKit
import XCTest
@testable import ConversationUI

/// A layout pass can run inside another animation: the keyboard hiding after a send, or an
/// animated SwiftUI transaction. The list's geometry must never take part in it, or a new row
/// slides down from the top of the conversation to its place.
@MainActor
final class ConversationListAnimationTests: XCTestCase {
    private func geometryAnimations(_ layer: CALayer) -> [String] {
        (layer.animationKeys() ?? []).filter { $0.hasPrefix("position") || $0.hasPrefix("bounds") }
    }

    func testARowAddedInsideAnAnimationStartsAtItsPlaceAndTheOffsetDoesNotAnimate() throws {
        let list = ConversationListHarness()
        defer { list.close() }
        let controller = list.controller
        let scroll = try XCTUnwrap(controller.view as? UIScrollView)
        let ids = (0..<12).map { "m\($0)" }
        list.show(ids)
        controller.view.layoutIfNeeded()
        XCTAssertGreaterThan(scroll.contentSize.height, scroll.bounds.height, "the list is taller than the screen")
        let offset = scroll.contentOffset.y

        // A plain view changed in the same block shows that this host animates at all.
        let control = UIView(frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        list.window.addSubview(control)
        UIView.animate(withDuration: 0.4) {
            control.frame.origin.y = 300
            list.show(ids + ["new"])
        }
        guard !geometryAnimations(control.layer).isEmpty else {
            throw XCTSkip("UIKit adds no animations in this test host")
        }

        let view = try XCTUnwrap(controller.rowView("new"), "the new row at the bottom is built at once")
        XCTAssertEqual(geometryAnimations(view.layer), [], "the new row does not slide in")
        XCTAssertEqual(view.frame.maxY, scroll.contentSize.height, accuracy: 0.5, "it is already at the end of the list")
        XCTAssertGreaterThan(view.frame.minY, 0)
        XCTAssertGreaterThan(scroll.contentOffset.y, offset, "the list follows the new row")
        XCTAssertEqual(geometryAnimations(scroll.layer), [], "the content offset does not animate")
        for id in ids {
            if let older = controller.rowView(id) { XCTAssertEqual(geometryAnimations(older.layer), [], "\(id) does not move") }
        }
    }
}
#endif
