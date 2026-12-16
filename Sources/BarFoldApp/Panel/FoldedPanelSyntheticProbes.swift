import AppKit
import ApplicationServices
import BarFoldProtocol
import CoreGraphics

/// Public Quartz input state. This never installs an event tap and never
/// requests Input Monitoring. It reads only the current mouse buttons and the
/// modifier flag set; it does not claim to know every ordinary key.
enum SystemSyntheticInputProbe {
    private static let modifierKeyCodes: [CGKeyCode] = [
        54, // right command
        55, // left command
        56, // left shift
        60, // right shift
        58, // left option
        61, // right option
        59, // left control
        62, // right control
        63, // fn
    ]

    static func read() -> SyntheticInputState {
        let left = CGEventSource.buttonState(.combinedSessionState, button: .left)
        let right = CGEventSource.buttonState(.combinedSessionState, button: .right)
        let center = CGEventSource.buttonState(.combinedSessionState, button: .center)
        let flags = CGEventSource.flagsState(.combinedSessionState)
            .intersection([.maskShift, .maskControl, .maskAlternate, .maskCommand, .maskSecondaryFn])
        let keyDown = modifierKeyCodes.contains {
            CGEventSource.keyState(.combinedSessionState, key: $0)
        }
        return SyntheticInputState(
            readable: true,
            mouseButtonDown: left || right || center,
            modifierKeyDown: !flags.isEmpty || keyDown
        )
    }
}

/// Public display topology for the synthetic precheck. A failed list is nil
/// and fails closed; it is never treated as an empty set.
enum SystemDisplayTopology {
    /// AX uses a top-left origin, AppKit uses the bottom left of the primary
    /// display. Never use the shelf screen's height or truncate a window number.
    static func positionWindow(at point: CGPoint, in band: MenuBarBand) -> Int? {
        let lookup: @MainActor () -> Int? = {
            let screen = CGDisplayBounds(band.displayID)
            let primary = CGDisplayBounds(CGMainDisplayID())
            guard !primary.isEmpty,
                  screen == CGRect(x: band.displayRect.x, y: band.displayRect.y,
                                   width: band.displayRect.width, height: band.displayRect.height),
                  screen.contains(point) else { return nil }
            let location = CGPoint(x: point.x, y: primary.maxY - point.y)
            let number = NSWindow.windowNumber(at: location, belowWindowWithWindowNumber: 0)
            return number > 0 ? number : nil
        }
        if Thread.isMainThread { return MainActor.assumeIsolated { lookup() } }
        return DispatchQueue.main.sync { lookup() }
    }

    static func activeDisplayIDs() -> Set<UInt32>? {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else {
            return nil
        }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &ids, &count) == .success else {
            return nil
        }
        return Set(ids.prefix(Int(count)).map { UInt32($0) })
    }
}
