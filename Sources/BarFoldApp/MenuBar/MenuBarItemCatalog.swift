import AppKit
import ApplicationServices
import BarFoldProtocol

/// Result of one read-only scan of the menu bar extras.
struct MenuBarCatalogScan: @unchecked Sendable {
    var axTrusted: Bool
    var items: [MenuBarItemSnapshot]
    /// Raw AX global frame per item, aligned by index with `items`. An array is
    /// required because two items can produce the same id (duplicate AX
    /// identifiers), and a dictionary keyed by id would overwrite one of them.
    var globalFrames: [CGRect]
    /// Raw AX global x per stable item id. Kept for the explicit move geometry
    /// and out of the public Codable snapshot so old snapshots keep decoding.
    var globalXByID: [String: Double]
    /// Owning process per item, aligned by index.
    var pids: [Int32]
    /// Exact AX objects read by this scan, aligned by index.
    var elements: [AXUIElement]
    /// Owning process launch date, aligned by index.
    var launchDates: [Date?]
    /// Scan completeness evidence. These are the only way a scan may prove
    /// that "no items" is a real empty result instead of unreadable AX data.
    var timedOutApps: Int
    var failedApps: Int
    var unreadableItems: Int
    var arrowMinX: Double?
    var collapsed: Bool
    var scannedApps: Int
    var durationMs: Double
}

/// Identity of one target re-read from the accessibility tree immediately
/// before an action. Compared with the panel scan to detect a target that moved
/// or was replaced between display and click.
struct MenuBarTargetIdentity: Sendable, Equatable {
    var bundleID: String
    var identifier: String
    var frame: CGRect
}

enum MenuBarTargetResolution {
    case resolved(AXUIElement, MenuBarTargetIdentity)
    case blocked(String)
}

/// Enumerates menu bar extras through the Accessibility API.
///
/// Why AX and not `CGWindowList`: on macOS 26 every third-party extra is hosted
/// by Control Center, so window ownership only tells us "Control Center". The
/// accessibility tree still exposes each extra's owning process, which is the
/// only reliable way to name an item. Reading requires the Accessibility
/// permission; the folding engine itself stays permission-free.
///
/// The scan is read-only. It never writes AX positions (macOS marks them
/// `settable = false` for menu bar extras) and never posts events.
///
/// Deliberately not main-actor isolated: a cold scan costs seconds, so it must be
/// callable from a background queue. All state is per-call, and the AX API is
/// thread-safe, which makes the type safe to share.
final class MenuBarItemCatalog: @unchecked Sendable {
    static let systemBundleID = "com.apple.controlcenter"

    /// Extras hosted by other processes time out instead of blocking the scan.
    private let messagingTimeout: Float = 0.1

    func permissionStatus() -> [String: JSONValue] {
        let trusted = AXIsProcessTrusted()
        return [
            "axTrusted": .bool(trusted),
            "coreRequiresAccessibility": .bool(false),
            "itemManagementRequiresAccessibility": .bool(true),
            "detail": .string(trusted
                ? "图标管理可用；折叠、悬停、热键仍然零权限。"
                : "图标管理需要辅助功能权限；未授权时核心折叠功能不受影响。"),
        ]
    }

    func scan(
        arrowMinX: Double?,
        collapsed: Bool,
        screens: [Rect] = []
    ) -> MenuBarCatalogScan {
        let started = Date()
        let trusted = AXIsProcessTrusted()
        let arrowRelativeX = arrowMinX.map { MenuBarCoordinates.relativeX($0, screens: screens) }
        guard trusted else {
            return MenuBarCatalogScan(
                axTrusted: false,
                items: [],
                globalFrames: [],
                globalXByID: [:],
                pids: [],
                elements: [],
                launchDates: [],
                timedOutApps: 0,
                failedApps: 0,
                unreadableItems: 0,
                arrowMinX: arrowRelativeX,
                collapsed: collapsed,
                scannedApps: 0,
                durationMs: Date().timeIntervalSince(started) * 1000
            )
        }

        let ownPID = getpid()
        var raw: [RawItem] = []
        var timedOutApps = 0
        var failedApps = 0
        var unreadableItems = 0

        // Background-only processes and nested XPC helpers cannot own a status
        // item; probing every one of them cost ~6 s per scan on this machine.
        let apps = NSWorkspace.shared.runningApplications.filter {
            guard $0.processIdentifier != ownPID,
                  $0.activationPolicy != .prohibited,
                  let url = $0.bundleURL else { return false }
            let path = url.path
            if path.hasSuffix(".xpc") { return false }
            if path.contains(".app/Contents/") { return false }
            return true
        }
        for app in apps {
            let pid = app.processIdentifier
            // Control Center hosts every system extra and answers slower than a
            // normal app, so it gets a wider budget than the generic probe.
            let isSystemHost = app.bundleIdentifier == Self.systemBundleID
            let (extras, error) = extrasMenuBar(for: pid, timeout: isSystemHost ? 0.5 : nil)
            guard let extras else {
                switch error {
                case .noValue, .attributeUnsupported:
                    // This app genuinely has no extras menu bar.
                    break
                case .cannotComplete:
                    timedOutApps += 1
                default:
                    failedApps += 1
                }
                continue
            }
            let bundleID = app.bundleIdentifier ?? "pid:\(pid)"
            let isSystem = bundleID == Self.systemBundleID
            // A children read failure must never collapse into "no items".
            guard let children = childrenResult(of: extras) else {
                failedApps += 1
                continue
            }
            for element in children {
                guard let role = Self.stringResult(element, kAXRoleAttribute) else {
                    unreadableItems += 1
                    continue
                }
                guard role == (kAXMenuBarItemRole as String) else { continue }
                guard let frame = Self.frame(of: element),
                      frame.width > 2, frame.height > 2 else {
                    unreadableItems += 1
                    continue
                }
                raw.append(RawItem(
                    pid: pid,
                    bundleID: bundleID,
                    kind: isSystem ? .system : .app,
                    identifier: Self.string(element, kAXIdentifierAttribute),
                    title: Self.string(element, kAXTitleAttribute).trimmingCharacters(in: .whitespacesAndNewlines),
                    detail: Self.string(element, kAXDescriptionAttribute).trimmingCharacters(in: .whitespacesAndNewlines),
                    appName: app.localizedName ?? bundleID,
                    frame: frame,
                    relativeX: MenuBarCoordinates.relativeX(frame.minX, screens: screens),
                    element: element,
                    launchDate: app.launchDate
                ))
            }
        }

        raw.sort { lhs, rhs in
            if lhs.relativeX == rhs.relativeX { return lhs.bundleID < rhs.bundleID }
            return lhs.relativeX < rhs.relativeX
        }

        // Ordinals must count every item of a bundle in bar order, including the
        // ones that carry an accessibility identifier, or `n:` ids would shift
        // whenever a system extra appears or disappears.
        var counters: [String: Int] = [:]
        var globalFrames: [CGRect] = []
        var globalXByID: [String: Double] = [:]
        var items: [MenuBarItemSnapshot] = []
        items.reserveCapacity(raw.count)
        globalFrames.reserveCapacity(raw.count)
        for entry in raw {
            let ordinal = counters[entry.bundleID, default: 0]
            counters[entry.bundleID] = ordinal + 1
            let id = MenuBarItemIdentity.make(
                bundleID: entry.bundleID,
                identifier: entry.identifier,
                ordinal: ordinal
            )
            globalFrames.append(entry.frame)
            globalXByID[id] = Double(entry.frame.minX)
            let observed: MenuBarItemGroup? = {
                guard let arrowRelativeX else { return nil }
                return MenuBarItemIdentity.classify(x: entry.relativeX, arrowMinX: arrowRelativeX)
            }()
            items.append(MenuBarItemSnapshot(
                id: id,
                bundleID: entry.bundleID,
                appName: entry.kind == .system
                    ? (entry.detail.isEmpty ? "控制中心" : entry.detail)
                    : entry.appName,
                title: entry.kind == .system ? "" : entry.title,
                detail: entry.kind == .system ? entry.identifier : entry.detail,
                kind: entry.kind,
                x: entry.relativeX,
                y: entry.frame.minY,
                width: entry.frame.width,
                observedGroup: observed,
                group: entry.kind == .system ? .visible : .hidden
            ))
        }

        return MenuBarCatalogScan(
            axTrusted: true,
            items: items,
            globalFrames: globalFrames,
            globalXByID: globalXByID,
            pids: raw.map(\.pid),
            elements: raw.map(\.element),
            launchDates: raw.map(\.launchDate),
            timedOutApps: timedOutApps,
            failedApps: failedApps,
            unreadableItems: unreadableItems,
            arrowMinX: arrowRelativeX,
            collapsed: collapsed,
            scannedApps: apps.count,
            durationMs: Date().timeIntervalSince(started) * 1000
        )
    }

    // MARK: - Accessibility plumbing

    /// Re-reads the extras trees and re-finds the one real item the panel
    /// showed, using a fingerprint instead of an id string.
    ///
    /// Ordinal ids and missing accessibility identifiers are no longer a
    /// reason to refuse: most app extras never expose an identifier. The
    /// bundle plus the stored global frame is the identity; text fields only
    /// add evidence when both sides carry one.
    ///
    /// Fails closed: zero or several matching candidates never resolve. This
    /// is a read-only walk; it does not move anything.
    func resolveTarget(
        for fingerprint: MenuBarItemFingerprint,
        tolerance: CGFloat = 2
    ) -> MenuBarTargetResolution {
        guard AXIsProcessTrusted() else {
            return .blocked(L10n.t(
                "辅助功能权限不可用，未执行",
                "Accessibility is unavailable; not executed"
            ))
        }

        let ownPID = getpid()
        let apps = NSWorkspace.shared.runningApplications.filter {
            guard $0.processIdentifier != ownPID,
                  $0.activationPolicy != .prohibited,
                  let url = $0.bundleURL else { return false }
            let path = url.path
            if path.hasSuffix(".xpc") { return false }
            if path.contains(".app/Contents/") { return false }
            return true
        }

        var candidates: [MenuBarItemFingerprint] = []
        var elements: [AXUIElement] = []
        for app in apps {
            let pid = app.processIdentifier
            // System extras belong to Control Center and are never shown as
            // actionable panel rows; skipping them also avoids its slow host.
            guard app.bundleIdentifier != Self.systemBundleID else { continue }
            let (extras, _) = extrasMenuBar(for: pid)
            guard let extras else { continue }
            let bundleID = app.bundleIdentifier ?? "pid:\(pid)"

            for element in children(of: extras) {
                guard Self.string(element, kAXRoleAttribute) == (kAXMenuBarItemRole as String),
                      let frame = Self.frame(of: element),
                      frame.width > 2, frame.height > 2 else { continue }
                candidates.append(MenuBarItemFingerprint(
                    bundleID: bundleID,
                    frame: frame,
                    title: Self.string(element, kAXTitleAttribute),
                    detail: Self.string(element, kAXDescriptionAttribute),
                    // Normalize the same way the scan built the snapshot id,
                    // so a multi-line identifier still compares equal.
                    identifier: MenuBarItemIdentity.sanitize(
                        Self.string(element, kAXIdentifierAttribute)
                    )
                ))
                elements.append(element)
            }
        }

        switch MenuBarTargetMatcher.match(
            snapshot: fingerprint,
            candidates: candidates,
            tolerance: tolerance
        ) {
        case .unique(let index):
            let candidate = candidates[index]
            return .resolved(
                elements[index],
                MenuBarTargetIdentity(
                    bundleID: candidate.bundleID,
                    identifier: candidate.identifier,
                    frame: candidate.frame
                )
            )
        case .ambiguous:
            return .blocked(L10n.t(
                "同一 App 有多个无法区分的图标，未执行",
                "This app has multiple indistinguishable icons; not executed"
            ))
        case .none:
            return .blocked(L10n.t(
                "图标位置已变化，请重新打开面板",
                "The icon moved; reopen the panel"
            ))
        }
    }

    private struct RawItem {
        var pid: pid_t
        var bundleID: String
        var kind: MenuBarItemKind
        var identifier: String
        var title: String
        var detail: String
        var appName: String
        var frame: CGRect
        var relativeX: Double
        var element: AXUIElement
        var launchDate: Date?
    }

    enum ProcessInstanceStatus: Sendable, Equatable {
        case same
        case exited
        case unknown
    }

    nonisolated static func processInstanceStatus(
        pid: Int32,
        bundleID: String,
        launchDate: Date?
    ) -> ProcessInstanceStatus {
        guard pid > 0, let app = NSRunningApplication(processIdentifier: pid),
              !app.isTerminated,
              (app.bundleIdentifier ?? "pid:\(pid)") == bundleID else {
            return .exited
        }
        return launchDateMatch(recorded: launchDate, current: app.launchDate)
    }

    /// Compares the launch date recorded by a scan with the live process.
    ///
    /// A missing launch date on both sides is not evidence of a replacement:
    /// the pid and bundle id already matched, and agent-style status items
    /// (TextInputMenuAgent, LaunchServices helpers, a second OneDrive instance)
    /// report `nil` for their whole lifetime. Treating that as `.unknown` made
    /// every snapshot containing one of them look permanently stale, so the
    /// panel locked itself right after a successful read.
    nonisolated static func launchDateMatch(
        recorded: Date?,
        current: Date?
    ) -> ProcessInstanceStatus {
        switch (recorded, current) {
        case (nil, nil):
            return .same
        case let (recorded?, current?):
            return abs(current.timeIntervalSince(recorded)) < 0.5 ? .same : .exited
        default:
            return .unknown
        }
    }

    /// One menu bar item re-read from a pinned process.
    struct MenuBarExtraTarget: @unchecked Sendable {
        var pid: Int32
        var bundleID: String
        var identifier: String
        var title: String
        var detail: String
        var frame: CGRect
        var element: AXUIElement
    }

    enum MenuBarPinnedExtras {
        case items([MenuBarExtraTarget])
        case processMissing
        case permissionDenied
        case unavailable
    }

    func pinnedExtras(bundleID: String, pid: Int32) -> MenuBarPinnedExtras {
        guard AXIsProcessTrusted() else { return .permissionDenied }
        guard let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated,
              (app.bundleIdentifier ?? "pid:\(pid)") == bundleID else {
            return .processMissing
        }
        let (extras, error) = extrasMenuBar(for: pid, timeout: 0.15)
        guard let extras else {
            switch error {
            case .apiDisabled: return .permissionDenied
            case .noValue, .attributeUnsupported: return .items([])
            default: return .unavailable
            }
        }
        AXUIElementSetMessagingTimeout(extras, 0.15)
        guard let children = childrenResult(of: extras) else { return .unavailable }
        var targets: [MenuBarExtraTarget] = []
        for element in children {
            guard Self.string(element, kAXRoleAttribute) == (kAXMenuBarItemRole as String),
                  let frame = Self.frame(of: element),
                  frame.width > 2, frame.height > 2 else { continue }
            targets.append(MenuBarExtraTarget(
                pid: pid,
                bundleID: bundleID,
                identifier: MenuBarItemIdentity.sanitize(Self.string(element, kAXIdentifierAttribute)),
                title: Self.string(element, kAXTitleAttribute).trimmingCharacters(in: .whitespacesAndNewlines),
                detail: Self.string(element, kAXDescriptionAttribute).trimmingCharacters(in: .whitespacesAndNewlines),
                frame: frame,
                element: element
            ))
        }
        return .items(targets)
    }

    private func extrasMenuBar(for pid: pid_t, timeout: Float? = nil) -> (AXUIElement?, AXError) {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, timeout ?? messagingTimeout)
        var raw: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(app, "AXExtrasMenuBar" as CFString, &raw)
        guard error == .success, let raw else { return (nil, error) }
        return ((raw as! AXUIElement), error)
    }

    /// Probes every candidate app once, off the main thread, right after launch.
    ///
    /// The first accessibility call to a process costs 40–200 ms while the system
    /// establishes the connection; repeat calls cost ~0.3 ms. Warming here keeps
    /// the settings page and `barfold items list` from freezing on their first use.
    nonisolated static func warmUp() {
        DispatchQueue.global(qos: .utility).async {
            guard AXIsProcessTrusted() else { return }
            let ownPID = getpid()
            for app in NSWorkspace.shared.runningApplications {
                let pid = app.processIdentifier
                guard pid != ownPID,
                      app.activationPolicy != .prohibited,
                      let url = app.bundleURL else { continue }
                let path = url.path
                if path.hasSuffix(".xpc") || path.contains(".app/Contents/") { continue }
                let element = AXUIElementCreateApplication(pid)
                AXUIElementSetMessagingTimeout(element, 0.1)
                var raw: CFTypeRef?
                _ = AXUIElementCopyAttributeValue(element, "AXExtrasMenuBar" as CFString, &raw)
            }
        }
    }

    private func children(of element: AXUIElement) -> [AXUIElement] {
        childrenResult(of: element) ?? []
    }

    private func childrenResult(of element: AXUIElement) -> [AXUIElement]? {
        var raw: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &raw)
        guard error == .success else { return nil }
        guard let raw, let children = raw as? [AXUIElement] else { return nil }
        return children
    }

    private static func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
        return value
    }

    private static func string(_ element: AXUIElement, _ key: String) -> String {
        guard let raw = attribute(element, key), CFGetTypeID(raw) == CFStringGetTypeID() else { return "" }
        return (raw as! CFString) as String
    }

    /// Role/identifier reads need to distinguish "empty string" from "unreadable".
    private static func stringResult(_ element: AXUIElement, _ key: String) -> String? {
        guard let raw = attribute(element, key), CFGetTypeID(raw) == CFStringGetTypeID() else { return nil }
        return (raw as! CFString) as String
    }

    private static func frame(of element: AXUIElement) -> CGRect? {
        guard let position = point(element, kAXPositionAttribute),
              let size = size(element, kAXSizeAttribute) else { return nil }
        return CGRect(origin: position, size: size)
    }

    private static func point(_ element: AXUIElement, _ key: String) -> CGPoint? {
        guard let raw = attribute(element, key), CFGetTypeID(raw) == AXValueGetTypeID() else { return nil }
        var value = CGPoint.zero
        guard AXValueGetValue(raw as! AXValue, .cgPoint, &value) else { return nil }
        return value
    }

    private static func size(_ element: AXUIElement, _ key: String) -> CGSize? {
        guard let raw = attribute(element, key), CFGetTypeID(raw) == AXValueGetTypeID() else { return nil }
        var value = CGSize.zero
        guard AXValueGetValue(raw as! AXValue, .cgSize, &value) else { return nil }
        return value
    }
}
