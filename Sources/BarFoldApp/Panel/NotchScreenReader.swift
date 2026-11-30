import AppKit
import BarFoldProtocol

/// Geometry of the notch cutout on one screen.
struct NotchMetrics {
    var left: CGFloat
    var right: CGFloat
    var top: CGFloat
    var bottom: CGFloat

    var width: CGFloat { max(0, right - left) }
}

/// Reads the notch geometry and computes the panel anchor.
///
/// The screen APIs are only used to decide whether a panel belongs on this
/// screen; no window or status item is created here.
enum NotchScreenReader {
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

    static func panelFrame(for metrics: NotchMetrics, on screen: NSScreen) -> NSRect {
        let availableWidth = max(240, screen.frame.width - 24)
        let desiredWidth = max(420, metrics.width + 320)
        let width = min(620, min(desiredWidth, availableWidth))
        let height: CGFloat = 112

        let centerX = (metrics.left + metrics.right) / 2
        let minX = screen.frame.minX + 12
        let maxX = screen.frame.maxX - width - 12
        let x = max(minX, min(centerX - width / 2, maxX))

        let top = metrics.bottom - 6
        let y = max(screen.frame.minY + 12, top - height)
        return NSRect(x: x, y: y, width: width, height: height)
    }

    static func notchRect(_ metrics: NotchMetrics) -> NSRect {
        return NSRect(
            x: metrics.left,
            y: metrics.bottom,
            width: metrics.width,
            height: max(0, metrics.top - metrics.bottom)
        )
    }

    static func screen(containing point: NSPoint) -> NSScreen? {
        return NSScreen.screens.first { $0.frame.contains(point) }
    }
}
