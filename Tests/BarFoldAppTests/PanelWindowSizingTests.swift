import AppKit
import SwiftUI
import XCTest
@testable import BarFold

/// Real-window probe for the field bug where a 148 pt panel was logged as
/// 1063 pt at close. A simplified SwiftUI view does not reproduce the growth,
/// so this test uses the real `FoldedPanelView` and the real `NotchPanelWindow`
/// with the same sizing options the controller installs.
@MainActor
final class PanelWindowSizingTests: XCTestCase {
    func testRealPanelViewKeepsTheCompactHeightAfterOrderFront() {
        _ = NSApplication.shared

        let size = NotchPanelGridLayout.statusSize(for: .needsSnapshot)
        XCTAssertEqual(size.height, 148, accuracy: 0.001)

        let model = FoldedPanelModel()
        let view = FoldedPanelView(
            model: model,
            layout: nil,
            tileRegistry: FoldedPanelTileRegistry(),
            onActivate: { _, _, _ in },
            onRead: {},
            onRetryUnresolved: {},
            onClose: {},
            onOpenAccessibilitySettings: {},
            onKeepExpanded: {},
            onRestoreFold: {},
            onDeclareSurfaceClosed: {},
            onRequestEventPermission: {}
        )
        let hosting = NSHostingView(rootView: view)
        hosting.sizingOptions = []
        hosting.frame = NSRect(origin: .zero, size: size)
        hosting.autoresizingMask = [.width]

        let panel = NotchPanelWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.contentMinSize = size
        panel.contentMaxSize = size
        panel.contentView = hosting
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.alphaValue = 0
        panel.ignoresMouseEvents = true
        panel.orderFrontRegardless()

        // Sample while AppKit/SwiftUI lays out the real view. The field bug
        // grew the window from 148 to ~1063, so every checkpoint must stay at
        // the computed size.
        for (label, delay) in [("0.2s", 0.2), ("1.0s", 0.8), ("2.0s", 1.0)] {
            RunLoop.main.run(until: Date().addingTimeInterval(delay))
            print("panel frame at \(label): \(panel.frame)")
            XCTAssertEqual(
                panel.frame.height,
                size.height,
                accuracy: 0.5,
                "the real panel view resized the window by \(label)"
            )
            XCTAssertEqual(
                panel.frame.width,
                size.width,
                accuracy: 0.5,
                "the real panel view resized the window by \(label)"
            )
        }

        panel.orderOut(nil)
        panel.contentView = nil
    }

    func testLoadingStatusIsSeventySixAndGridStaysCompact() {
        XCTAssertEqual(NotchPanelGridLayout.statusSize(for: .loading).height, 76, accuracy: 0.001)

        let grid = NotchPanelGridLayout.make(
            itemCount: 18,
            available: CGSize(width: 640, height: 907)
        )
        XCTAssertEqual(grid.panelSize.width, 392, accuracy: 0.001)
        XCTAssertEqual(grid.panelSize.height, 162, accuracy: 0.001)
    }
}
