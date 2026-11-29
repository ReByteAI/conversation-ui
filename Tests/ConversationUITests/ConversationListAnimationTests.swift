#if canImport(UIKit)
import SwiftUI
import UIKit
import XCTest
@testable import ConversationUI

/// A layout pass can run inside another animation: the keyboard hiding after a send, or an
/// animated SwiftUI transaction. The list's geometry must never take part in it, or a new row
/// slides down from the top of the conversation to its place.
@MainActor
final class ConversationListAnimationTests: XCTestCase {
    private let style = ConversationListController.Style(spacing: 8, padding: EdgeInsets(), maximumWidth: .infinity)

    private func row(_ id: String) -> ConversationListRow {
        ConversationListRow(id: id) { Text("Message \(id)").frame(maxWidth: .infinity, minHeight: 80) }
    }

    private func show(_ ids: [String], in controller: ConversationListController) {
        controller.update(rows: ids.map(row), environment: EnvironmentValues(), style: style,
                          enabled: true, isInteracting: false, followRequest: 0)
    }

    private func window() -> UIWindow {
        let frame = CGRect(x: 0, y: 0, width: 390, height: 600)
        if let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first {
            let window = UIWindow(windowScene: scene)
            window.frame = frame
            return window
        }
        return UIWindow(frame: frame)
    }

    private func geometryAnimations(_ layer: CALayer) -> [String] {
        (layer.animationKeys() ?? []).filter { $0.hasPrefix("position") || $0.hasPrefix("bounds") }
    }

    func testARowAddedInsideAnAnimationStartsAtItsPlaceAndTheOffsetDoesNotAnimate() throws {
        let window = window()
        let controller = ConversationListController()
        window.rootViewController = controller
        window.isHidden = false
        defer { window.isHidden = true }
        controller.view.frame = window.bounds
        controller.view.layoutIfNeeded()
        let scroll = try XCTUnwrap(controller.view as? UIScrollView)
        let ids = (0..<12).map { "m\($0)" }
        show(ids, in: controller)
        controller.view.layoutIfNeeded()
        XCTAssertGreaterThan(scroll.contentSize.height, scroll.bounds.height, "the list is taller than the screen")
        let offset = scroll.contentOffset.y

        // A plain view changed in the same block shows that this host animates at all.
        let control = UIView(frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        window.addSubview(control)
        UIView.animate(withDuration: 0.4) {
            control.frame.origin.y = 300
            self.show(ids + ["new"], in: controller)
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
