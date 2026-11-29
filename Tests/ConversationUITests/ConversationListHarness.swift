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

    func show(_ ids: [String]) {
        controller.update(rows: ids.map(Self.row), environment: EnvironmentValues(), style: style,
                          enabled: true, isInteracting: false, followRequest: 0)
    }

    /// Lets the rows render and report their heights, and the list run its next passes.
    func settle() {
        controller.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        controller.view.layoutIfNeeded()
    }

    func close() { window.isHidden = true }

    private static func row(_ id: String) -> ConversationListRow {
        ConversationListRow(id: id) { Text("Message \(id)").frame(maxWidth: .infinity, minHeight: 80) }
    }
}
#endif
