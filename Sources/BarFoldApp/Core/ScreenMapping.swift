import AppKit
import BarFoldProtocol

extension NSScreen {
    /// The display id the window server uses. This is the identity that AX
    /// frames and `CGMainDisplayID()` are expressed against.
    var barFoldDisplayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    var barFoldDescriptor: ScreenDescriptor {
        ScreenDescriptor(
            name: localizedName,
            frame: Rect(
                x: Double(frame.origin.x),
                y: Double(frame.origin.y),
                width: Double(frame.width),
                height: Double(frame.height)
            ),
            visibleFrame: Rect(
                x: Double(visibleFrame.origin.x),
                y: Double(visibleFrame.origin.y),
                width: Double(visibleFrame.width),
                height: Double(visibleFrame.height)
            ),
            safeAreaTop: Double(safeAreaInsets.top),
            // "Main" for AX/CG coordinate purposes is the CG main display,
            // not whichever screen currently owns the key window.
            isMain: barFoldDisplayID == CGMainDisplayID(),
            backingScale: Double(backingScaleFactor)
        )
    }
}

enum ScreenMapping {
    static var descriptors: [ScreenDescriptor] {
        NSScreen.screens.map(\.barFoldDescriptor)
    }

    static var systemThickness: Double {
        Double(NSStatusBar.system.thickness)
    }

    /// The display returned by `CGMainDisplayID()`. Its top-left is the origin
    /// of AX global coordinates, regardless of what `NSScreen.main` reports.
    static var primaryScreen: NSScreen? {
        let mainID = CGMainDisplayID()
        return NSScreen.screens.first { $0.barFoldDisplayID == mainID }
            ?? NSScreen.screens.first
    }

    static var mainScreenHeight: Double {
        Double(primaryScreen?.frame.height ?? 0)
    }

    static func coreGraphicsRect(from window: NSWindow) -> Rect {
        let f = window.frame
        return Rect(x: f.origin.x, y: f.origin.y, width: f.width, height: f.height)
    }

    static func appKitRect(fromCGWindowBounds bounds: [String: Any]) -> Rect? {
        guard let x = bounds["X"] as? Double,
              let y = bounds["Y"] as? Double,
              let width = bounds["Width"] as? Double,
              let height = bounds["Height"] as? Double else {
            return nil
        }
        return MenuBarGeometry.appKitRect(
            fromCoreGraphics: Rect(x: x, y: y, width: width, height: height),
            mainScreenHeight: mainScreenHeight
        )
    }
}
