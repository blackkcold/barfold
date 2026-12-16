import AppKit
import ApplicationServices
import BarFoldProtocol

struct StatusWindowRecord: Sendable {
    let ownerPID: Int32
    let ownerName: String
    let windowNumber: Int
    let layer: Int
    let frame: Rect
    let isOnscreen: Bool
}

/// Three-state menu presence. The one-bit `hasOpenMenu()` below is kept for
/// the existing UX checks, but it treats an unreadable window list as "no
/// menu". The synthetic right-click safety gate must use the protocol-level
/// `MenuBarMenuState`, where `.unknown` refuses the send.
enum MenuBarProbe {
    /// Every layer-25 window, including the wide menu-bar background window the
    /// system owns. `statusItemFrames()` narrows this to real icons for hover.
    static func statusWindows() -> [StatusWindowRecord] {
        guard let raw = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] else {
            return []
        }
        var records: [StatusWindowRecord] = []
        for window in raw {
            guard let layer = window[kCGWindowLayer as String] as? Int, layer == 25 else { continue }
            guard let bounds = window[kCGWindowBounds as String] as? [String: Any],
                  let frame = ScreenMapping.appKitRect(fromCGWindowBounds: bounds) else { continue }
            records.append(StatusWindowRecord(
                ownerPID: Int32(window[kCGWindowOwnerPID as String] as? Int ?? 0),
                ownerName: window[kCGWindowOwnerName as String] as? String ?? "",
                windowNumber: window[kCGWindowNumber as String] as? Int ?? 0,
                layer: layer,
                frame: frame,
                isOnscreen: window[kCGWindowIsOnscreen as String] as? Bool ?? false
            ))
        }
        return records
    }

    /// Frames of visible menu bar icons. Excludes our own items and the
    /// full-width menu bar background so hovering the arrow still toggles.
    static func statusItemFrames(excludingPID pid: pid_t = getpid()) -> [Rect] {
        statusWindows()
            .filter { $0.ownerPID != Int32(pid) }
            .filter { $0.isOnscreen }
            .filter { $0.frame.width > 1 && $0.frame.width < 220 }
            .filter { $0.frame.height > 1 && $0.frame.height < 80 }
            .map(\.frame)
    }

    static func visibleStatusWindowCount(excludingPID pid: pid_t = getpid()) -> Int {
        statusWindows()
            .filter { $0.ownerPID != Int32(pid) }
            .filter { $0.isOnscreen }
            .filter { $0.frame.width > 1 && $0.frame.width < 220 }
            .count
    }

    /// A pop-up menu is at level 101; while one is open, auto-collapse must wait
    /// even if the pointer has already left the menu bar.
    static func hasOpenMenu() -> Bool {
        guard let raw = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else {
            return false
        }
        return raw.contains { window in
            guard let layer = window[kCGWindowLayer as String] as? Int else { return false }
            return layer == 101
        }
    }

    /// Safety-gate version of `hasOpenMenu()`. A failed window-list read is
    /// `.unknown`, never `.closed`: an unprovable state must refuse a send.
    static func menuPresence() -> MenuBarMenuState {
        guard let raw = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else {
            return .unknown
        }
        let open = raw.contains { window in
            guard let layer = window[kCGWindowLayer as String] as? Int else {
                // A window record without its layer makes the whole list
                // incomplete. Do not treat the remaining records as proof.
                return true
            }
            return layer == 101
        }
        return open ? .open : .closed
    }

    /// Read-only before/after window baseline used only as conservative
    /// evidence. Nil means the window list or a required field could not be
    /// read; callers must treat that as unknown, never as an empty list.
    ///
    /// Only in-memory window ids are kept. Titles, coordinates, app names and
    /// ids are never written to a log.
    static func surfaceWindowSnapshot(forPID pid: Int32) -> SurfaceWindowSnapshot? {
        guard let raw = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }
        var visible = Set<UInt32>()
        var menus = Set<UInt32>()
        let ownPID = Int32(getpid())
        for window in raw {
            guard let number = window[kCGWindowNumber as String] as? Int,
                  let layer = window[kCGWindowLayer as String] as? Int,
                  let owner = window[kCGWindowOwnerPID as String] as? Int else {
                // A missing required field makes the whole snapshot incomplete.
                return nil
            }
            let windowID = UInt32(number)
            let ownerPID = Int32(owner)
            // BarFold's own panel must never become evidence about the target.
            guard ownerPID != ownPID else { continue }
            if ownerPID == pid {
                visible.insert(windowID)
            }
            if layer == 101 {
                menus.insert(windowID)
            }
        }
        return SurfaceWindowSnapshot(
            targetPID: pid,
            visibleWindowIDs: visible,
            menuWindowIDs: menus
        )
    }

    /// AX frame of one element in global top-left coordinates. Nil means the
    /// element cannot be read and the send must fail closed.
    static func axFrame(of element: AXUIElement) -> CGRect? {
        AXUIElementSetMessagingTimeout(element, 0.15)
        var positionRaw: CFTypeRef?
        var sizeRaw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &positionRaw) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeRaw) == .success,
              let positionRaw, let sizeRaw,
              CFGetTypeID(positionRaw) == AXValueGetTypeID(),
              CFGetTypeID(sizeRaw) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(positionRaw as! AXValue, .cgPoint, &point),
              AXValueGetValue(sizeRaw as! AXValue, .cgSize, &size),
              size.width > 0, size.height > 0 else { return nil }
        return CGRect(origin: point, size: size)
    }

    static func otherManagerNames() -> [String] {
        let knownBundleIDs: Set<String> = [
            "cn.better365.ibar",
            "com.dwarvesv.minimalbar",
            "com.jordanbaird.ice",
            "com.surteesstudios.bartender",
        ]
        // Exact names only: a substring match would classify "Service" as "Ice".
        let knownNames: Set<String> = ["ibar", "hidden bar", "ice", "bartender", "thaw", "menutidy"]
        var names = Set<String>()
        for app in NSWorkspace.shared.runningApplications {
            let bundle = app.bundleIdentifier?.lowercased() ?? ""
            let name = app.localizedName ?? ""
            let lowerName = name.lowercased()
            if knownBundleIDs.contains(bundle) || knownNames.contains(lowerName) {
                names.insert(name.isEmpty ? bundle : name)
            }
        }
        return names.sorted()
    }

    static func runningManagerSummary() -> JSONValue {
        .array(otherManagerNames().map { .string($0) })
    }
}
