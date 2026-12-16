import AppKit
import BarFoldProtocol

/// Geometry of the notch cutout on one screen.
struct NotchMetrics: Equatable {
    var left: CGFloat
    var right: CGFloat
    var top: CGFloat
    var bottom: CGFloat

    var width: CGFloat { max(0, right - left) }
}

/// Everything the panel needs to place itself on one screen. The controller
/// keeps this instead of a fixed anchor so a different item count can change
/// the window without ever covering the menu bar.
struct NotchPanelGeometry: Equatable {
    var metrics: NotchMetrics
    var notchRect: NSRect
    var screenFrame: NSRect
    var usableFrame: NSRect
    var availableContentSize: CGSize
}

/// Reads the notch geometry and computes the panel anchor.
///
/// The screen APIs are only used to decide whether a panel belongs on this
/// screen; no window or status item is created here.
enum NotchScreenReader {
    static let menuBarGap: CGFloat = 4
    static let edgeInset: CGFloat = 12
    static let maxPanelWidth: CGFloat = 640

    static func metrics(for screen: NSScreen) -> NotchMetrics? {
        guard let leftArea = screen.auxiliaryTopLeftArea,
              let rightArea = screen.auxiliaryTopRightArea,
              rightArea.minX > leftArea.maxX + 1 else {
            return nil
        }

        let menuBarHeight = max(
            NSStatusBar.system.thickness,
            max(screen.safeAreaInsets.top + 1, CGFloat(MenuBarGeometry.minimumMenuBarHeight))
        )
        let bottom = screen.frame.maxY - menuBarHeight
        return NotchMetrics(
            left: leftArea.maxX,
            right: rightArea.minX,
            top: screen.frame.maxY,
            bottom: bottom
        )
    }

    /// Space between the menu bar and the bottom of the usable area, minus the
    /// insets the panel keeps from every edge. Returns zero rather than a
    /// negative size when the screen has no room; the grid layout must be able
    /// to fall back to "nothing fits" instead of forcing a row off-screen.
    static func availableContentSize(for metrics: NotchMetrics, on screen: NSScreen) -> CGSize {
        let width = max(0, min(maxPanelWidth, screen.frame.width - edgeInset * 2))
        let top = metrics.bottom - menuBarGap
        let bottom = lowestPanelY(on: screen)
        return CGSize(width: width, height: max(0, top - bottom))
    }

    /// Places the panel directly below the menu bar, centered on the notch, and
    /// clamps it inside the screen. The returned frame never covers the menu
    /// bar and keeps the edge inset plus `bottomSlack` above the usable bottom,
    /// so a tall request can never make the panel read as touching the display
    /// edge.
    static func panelFrame(for geometry: NotchPanelGeometry, contentSize: CGSize) -> NSRect {
        let screenFrame = geometry.screenFrame
        let maxWidth = max(1, screenFrame.width - edgeInset * 2)
        let width = min(max(1, contentSize.width), maxWidth)

        let top = geometry.metrics.bottom - menuBarGap
        let bottom = lowestPanelY(on: geometry)
        let maxHeight = max(
            1,
            top - bottom - NotchPanelGridLayout.bottomSlack
        )
        let height = min(max(1, contentSize.height), maxHeight)

        let centerX = (geometry.metrics.left + geometry.metrics.right) / 2
        let minX = screenFrame.minX + edgeInset
        let maxX = max(minX, screenFrame.maxX - edgeInset - width)
        let x = max(minX, min(centerX - width / 2, maxX))

        return NSRect(x: x, y: top - height, width: width, height: height)
    }

    static func notchRect(_ metrics: NotchMetrics) -> NSRect {
        return NSRect(
            x: metrics.left,
            y: metrics.bottom,
            width: metrics.width,
            height: max(0, metrics.top - metrics.bottom)
        )
    }

    private static func lowestPanelY(on screen: NSScreen) -> CGFloat {
        max(screen.visibleFrame.minY, screen.frame.minY) + edgeInset
    }

    private static func lowestPanelY(on geometry: NotchPanelGeometry) -> CGFloat {
        max(geometry.usableFrame.minY, geometry.screenFrame.minY) + edgeInset
    }
}
