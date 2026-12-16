import AppKit
import BarFoldProtocol

/// Stable, counts-only summary of the last read for the doctor panel check.
/// It must never contain app names, titles, identifiers or coordinates.
enum FoldedPanelDoctorSummary {
    static func lastLoadDetail(_ load: JSONValue) -> String? {
        guard !load.isNull, let verdict = load["verdict"]?.stringValue else {
            return nil
        }
        let hidden = load["hiddenItems"]?.intValue ?? 0
        let scanned = load["scannedApps"]?.intValue ?? 0
        let timedOut = load["timedOutApps"]?.intValue ?? 0
        let failed = load["failedApps"]?.intValue ?? 0
        let unreadable = load["unreadableItems"]?.intValue ?? 0
        return "lastLoad=\(verdict) hidden=\(hidden) scannedApps=\(scanned) timedOut=\(timedOut) failed=\(failed) unreadable=\(unreadable)"
    }

    /// One line for the single "native surface may still be open" state. A
    /// pending hold also names the entries that clear it, because the whole
    /// point of this state is that the app cannot clear it by itself.
    static func surfaceHoldDetail(_ panel: JSONValue) -> String? {
        guard let state = panel["surfaceHold"]?.stringValue, state != "none" else {
            return nil
        }
        guard state == "pendingUnproven" else {
            return "surfaceHold=\(state)"
        }
        return "surfaceHold=pendingUnproven; confirm the native surface is closed "
            + "from the shelf footer, the arrow menu, or by folding from the shelf"
    }
}

@MainActor
final class ProbeService {
    private let statusItems: StatusItemController
    private let settings: SettingsStore
    private let capability: CapabilityReport
    private let startedAt: Date
    private let testMode: Bool

    var safeMode: () -> Bool = { false }
    var version: () -> String = { "0.1.0" }
    var socketPath: String = BarFoldPaths.socketURL.path
    var hotkeyError: () -> String? = { nil }
    var loginItemStatus: () -> JSONValue? = { nil }
    var updateStatus: () -> JSONValue? = { nil }
    var panelDiagnostics: () -> JSONValue? = { nil }

    init(
        statusItems: StatusItemController,
        settings: SettingsStore,
        capability: CapabilityReport,
        startedAt: Date,
        testMode: Bool
    ) {
        self.statusItems = statusItems
        self.settings = settings
        self.capability = capability
        self.startedAt = startedAt
        self.testMode = testMode
    }

    func statusData() -> JSONValue {
        var data = statusItems.snapshotData()
        data["pid"] = .number(Double(getpid()))
        data["running"] = .bool(true)
        data["version"] = .string(version())
        data["uptimeSeconds"] = .number(Date().timeIntervalSince(startedAt))
        data["settings"] = settings.snapshot
        data["screens"] = .array(ScreenMapping.descriptors.map(Self.screenJSON))
        data["systemThickness"] = .number(ScreenMapping.systemThickness)
        data["menuBarBands"] = .array(ScreenMapping.descriptors.map { screen in
            let band = MenuBarGeometry.menuBarBand(for: screen, systemThickness: ScreenMapping.systemThickness)
            return Self.rectJSON(band)
        })
        let arrowVisible = toggleOnScreen
        data["toggleOnScreen"] = .bool(arrowVisible)
        data["statusWindowCount"] = .number(Double(MenuBarProbe.statusWindows().count))
        data["visibleStatusWindowCount"] = .number(Double(MenuBarProbe.visibleStatusWindowCount()))
        data["menuOpen"] = .bool(MenuBarProbe.hasOpenMenu())
        data["otherManagers"] = MenuBarProbe.runningManagerSummary()
        data["safeMode"] = .bool(safeMode())
        data["socketPath"] = .string(socketPath)
        data["hotkeyError"] = .string(hotkeyError() ?? "")

        // A state bool flips immediately, but the window server needs a run-loop
        // turn to move the icons. `wait` must observe the geometry, not the bool.
        let separatorWidth = statusItems.separatorFrame?.width ?? 0
        data["layoutSettled"] = .bool(MenuBarGeometry.isLayoutSettled(
            collapsed: statusItems.isCollapsed,
            separatorWindowWidth: Double(separatorWidth),
            toggleOnScreen: arrowVisible,
            canaryOnScreen: statusItems.canaryItem == nil ? nil : statusItems.canaryOnScreen
        ))
        data["separatorWindowWidth"] = .number(Double(separatorWidth))
        return .object(data)
    }

    func probeData() -> JSONValue {
        let status = statusData()
        var data = status.objectValue ?? [:]
        data["statusWindows"] = .array(MenuBarProbe.statusWindows().map(Self.statusWindowJSON))
        data["engineVerification"] = verificationJSON(statusItems.engine.verify())
        data["expandedLength"] = .number(MenuBarGeometry.expandedLength)
        data["collapsedLengthRequested"] = .number(
            MenuBarGeometry.collapsedLength(for: ScreenMapping.descriptors)
        )
        data["toggleFrame"] = statusItems.toggleFrame.map(Self.frameJSON) ?? .null
        data["separatorFrame"] = statusItems.separatorFrame.map(Self.frameJSON) ?? .null
        if let frame = statusItems.canaryFrame {
            data["canaryFrame"] = Self.frameJSON(frame)
            data["canaryOnScreen"] = .bool(statusItems.canaryOnScreen)
        }
        return .object(data)
    }

    func doctorData() -> JSONValue {
        var checks: [JSONValue] = []

        func add(_ name: String, _ status: String, _ detail: String) {
            checks.append(.object([
                "name": .string(name),
                "status": .string(status),
                "detail": .string(detail),
            ]))
        }

        add("app-running", "pass", "pid \(getpid()), uptime \(Int(Date().timeIntervalSince(startedAt)))s")
        add("engine", statusItems.engine.isAvailable ? "pass" : "fail", capability.detail)

        if let frame = statusItems.toggleFrame {
            let onScreen = MenuBarGeometry.isOnAnyScreen(
                Rect(x: frame.origin.x, y: frame.origin.y, width: frame.width, height: frame.height),
                screens: ScreenMapping.descriptors
            )
            add("arrow-on-screen", onScreen ? "pass" : "warn",
                "frame=\(NSStringFromRect(frame))")
        } else {
            add("arrow-on-screen", "fail", "arrow window is missing")
        }

        if let frame = statusItems.separatorFrame {
            let wideEnough = frame.width > 1000 || !statusItems.isCollapsed
            add("separator", wideEnough ? "pass" : "fail",
                "length=\(Int(statusItems.separatorLength)), window-width=\(Int(frame.width))")
        } else if capability.kind == .lengthSpacer {
            add("separator", "fail", "separator window is missing")
        } else {
            add("separator", "warn", "not used by this engine")
        }

        let managers = MenuBarProbe.otherManagerNames()
        add("other-managers", managers.isEmpty ? "pass" : "warn",
            managers.isEmpty ? "none detected" : "running: \(managers.joined(separator: ", "))")

        if let login = loginItemStatus() {
            let enabled = login["enabled"]?.boolValue ?? false
            add("login-item", enabled ? "pass" : "warn", login["detail"]?.stringValue ?? "")
        }

        if let update = updateStatus() {
            let configured = update["configured"]?.boolValue ?? false
            add("update", configured ? "pass" : "warn",
                configured
                    ? "Sparkle configured"
                    : "Sparkle not configured: fixed signature and EdDSA key required")
        }

        if let hotkeyErrorValue = hotkeyError(), !hotkeyErrorValue.isEmpty {
            add("hotkey", "warn", hotkeyErrorValue)
        } else {
            add("hotkey", "pass", settings.hotkey?.displayString ?? "none")
        }

        let screens = ScreenMapping.descriptors
        add("screens", "pass",
            "\(screens.count) screen(s), widest \(Int(MenuBarGeometry.widestScreenWidth(screens)))pt")

        let socketMode = socketPermissions()
        add("socket", FileManager.default.fileExists(atPath: socketPath) ? "pass" : "warn",
            "path=\(socketPath), mode=\(socketMode)")

        add("accessibility", "pass", "no Accessibility, Screen Recording or Input Monitoring permission requested")
        add("notifications", "pass", "no notification permission requested")

        if let panel = panelDiagnostics() {
            let enabled = panel["enabled"]?.boolValue ?? false
            let axTrusted = panel["axTrusted"]?.boolValue ?? false
            let notchScreens = panel["notchScreenCount"]?.intValue ?? 0
            var status = "pass"
            var detail = "disabled (default)"
            if enabled {
                detail = "enabled"
                if notchScreens == 0 {
                    status = "warn"
                    detail += "; no notched screen detected"
                } else if !axTrusted {
                    status = "warn"
                    detail += "; Accessibility not granted, panel cannot read hidden icons"
                }
                if let last = panel["last"], !last.isNull {
                    let outcome = last["outcome"]?.stringValue ?? "unknown"
                    let items = last["itemCount"]?.intValue ?? 0
                    detail += "; last=\(outcome) items=\(items)"
                    if ["empty", "timedOut", "failed", "permissionDenied"].contains(outcome) {
                        status = "warn"
                    }
                }
                if let load = panel["lastLoad"],
                   let summary = FoldedPanelDoctorSummary.lastLoadDetail(load) {
                    detail += "; \(summary)"
                }
                if let hold = FoldedPanelDoctorSummary.surfaceHoldDetail(panel) {
                    detail += "; \(hold)"
                    if panel["surfaceHold"]?.stringValue == "pendingUnproven" {
                        // The app cannot clear this by itself: the state exists
                        // because closure is unproven. Name it as a warning so
                        // doctor never reports a clean panel while the bar is
                        // being held expanded for safety.
                        status = "warn"
                    }
                }
                if let present = panel["lastPresent"], !present.isNull {
                    let stage = present["stage"]?.stringValue ?? "unknown"
                    let outcome = present["outcome"]?.stringValue ?? "unknown"
                    let code = present["code"]?.stringValue
                    var summary = "\(stage)/\(outcome)"
                    if let code { summary += "/\(code)" }
                    if let width = present["panelWidth"]?.doubleValue,
                       let height = present["panelHeight"]?.doubleValue {
                        summary += " \(Int(width.rounded()))x\(Int(height.rounded()))"
                    }
                    detail += "; lastPresent=\(summary)"
                    if outcome == "unavailable" { status = "warn" }
                } else {
                    detail += "; no attempt yet"
                }
                if panel["windowVisible"]?.boolValue == true {
                    detail += "; window=visible"
                }
                if let close = panel["lastCloseReason"]?.stringValue {
                    detail += "; lastClose=\(close)"
                }
            }
            add("panel", status, detail)
        } else {
            add("panel", "pass", "disabled (default)")
        }

        return .object([
            "ok": .bool(!checks.contains { check in
                check["status"]?.stringValue == "fail"
            }),
            "checks": .array(checks),
            "generatedAt": .string(ISO8601DateFormatter().string(from: Date())),
        ])
    }

    func verificationJSON(_ verification: EngineVerification) -> JSONValue {
        .object([
            "ok": .bool(verification.ok),
            "checks": .array(verification.checks.map { check in
                .object([
                    "name": .string(check.name),
                    "status": .string(check.status),
                    "detail": .string(check.detail),
                ])
            }),
        ])
    }

    var toggleOnScreen: Bool {
        guard let frame = statusItems.toggleFrame else { return false }
        return MenuBarGeometry.isOnAnyScreen(
            Rect(x: frame.origin.x, y: frame.origin.y, width: frame.width, height: frame.height),
            screens: ScreenMapping.descriptors
        )
    }

    private func socketPermissions() -> String {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: socketPath),
              let mode = attributes[.posixPermissions] as? NSNumber else {
            return "missing"
        }
        return String(format: "0o%03o", mode.intValue & 0o777)
    }

    private static func screenJSON(_ screen: ScreenDescriptor) -> JSONValue {
        .object([
            "name": .string(screen.name),
            "frame": rectJSON(screen.frame),
            "visibleFrame": rectJSON(screen.visibleFrame),
            "safeAreaTop": .number(screen.safeAreaTop),
            "isMain": .bool(screen.isMain),
            "backingScale": .number(screen.backingScale),
            "menuBarHeight": .number(MenuBarGeometry.menuBarHeight(
                for: screen,
                systemThickness: ScreenMapping.systemThickness
            )),
        ])
    }

    private static func statusWindowJSON(_ record: StatusWindowRecord) -> JSONValue {
        .object([
            "owner": .string(record.ownerName),
            "pid": .number(Double(record.ownerPID)),
            "window": .number(Double(record.windowNumber)),
            "layer": .number(Double(record.layer)),
            "onscreen": .bool(record.isOnscreen),
            "frame": rectJSON(record.frame),
        ])
    }

    private static func frameJSON(_ frame: NSRect) -> JSONValue {
        .object([
            "x": .number(Double(frame.origin.x)),
            "y": .number(Double(frame.origin.y)),
            "width": .number(Double(frame.width)),
            "height": .number(Double(frame.height)),
        ])
    }

    static func rectJSON(_ rect: Rect) -> JSONValue {
        .object([
            "x": .number(rect.x),
            "y": .number(rect.y),
            "width": .number(rect.width),
            "height": .number(rect.height),
        ])
    }
}
