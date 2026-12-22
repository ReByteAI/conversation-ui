#if canImport(UIKit)
import SwiftUI
import UIKit
@testable import ConversationUI

/// A `ConversationListController` in a 390 × 600 window, showing rows of plain text.
@MainActor
struct ConversationListHarness {
    let window: UIWindow
    let controller = ConversationListController()
    private let style = ConversationListController.Style(spacing: 8, padding: EdgeInsets(), maximumWidth: .infinity)

    init() {
        let frame = CGRect(x: 0, y: 0, width: 390, height: 600)
        if let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first {
            window = UIWindow(windowScene: scene)
            window.frame = frame
        } else {
            window = UIWindow(frame: frame)
        }
        window.rootViewController = controller
        window.isHidden = false
        controller.view.frame = window.bounds
        controller.view.layoutIfNeeded()
    }

    func show(_ ids: [String], cause: String = "update") {
        show(rows: ids.map { Self.row($0) }, cause: cause)
    }

    func show(rows: [ConversationListRow], cause: String = "update") {
        controller.update(rows: rows, environment: EnvironmentValues(), style: style,
                          enabled: true, isInteracting: false, followRequest: 0, cause: cause)
    }

    /// Lets the rows render and report their heights, and the list run its next passes.
    func settle() {
        controller.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        controller.view.layoutIfNeeded()
    }

    func close() { window.isHidden = true }

    static func row(_ id: String, height: CGFloat = 80, revision: Int = 0) -> ConversationListRow {
        ConversationListRow(id: id, revision: revision) { Text("Message \(id)").frame(maxWidth: .infinity, minHeight: height) }
    }
}
#endif
