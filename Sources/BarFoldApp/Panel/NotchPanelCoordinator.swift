import AppKit
import BarFoldProtocol

@MainActor
final class NotchPanelCoordinator {
    private static let allowedTriggers: Set<String> = ["hover", "click", "hotkey"]

    private let settings: SettingsStore
    private let statusItems: StatusItemController
    private let eventLog: EventLog
    private let controller = NotchPanelController()

    private(set) var lastDiagnostic: NotchPanelDiagnostic?
    var openAccessibilitySettings: () -> Void = {}

    init(settings: SettingsStore, statusItems: StatusItemController, eventLog: EventLog) {
        self.settings = settings
        self.statusItems = statusItems
        self.eventLog = eventLog
        controller.onOutcome = { [weak self] outcome, elapsed in
            self?.handle(outcome, elapsed: elapsed)
        }
        controller.onOpenAccessibilitySettings = { [weak self] in
            self?.openAccessibilitySettings()
        }
    }

    var isVisible: Bool { controller.isActive }

    /// Called after the user expands the bar. Only hover, clicking the arrow and
    /// the existing global hotkey reach the panel. Launch restore, CLI expand,
    /// settings-triggered expansion, menu expansion and the test hover hook do
    /// not.
    func presentAfterExpansion(reason: String) {
        guard settings.panelEnabled else { return }
        guard Self.allowedTriggers.contains(reason) else {
            record(.notUserExpansion, detail: reason)
            return
        }
        guard !statusItems.isCollapsed else {
            record(.collapsed)
            return
        }
        guard let toggle = statusItems.toggleFrame else {
            record(.noToggle)
            return
        }
        guard !MenuBarProbe.hasOpenMenu() else {
            record(.menuOpen)
            return
        }

        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }),
              let metrics = NotchScreenReader.metrics(for: screen) else {
            record(.noNotchScreen)
            return
        }

        // Accessibility is handled by the model so the panel can explain the
        // missing permission instead of disappearing silently.
        let geometry = NotchPanelGeometry(
            metrics: metrics,
            notchRect: NotchScreenReader.notchRect(metrics),
            screenFrame: screen.frame,
            usableFrame: screen.visibleFrame,
            availableContentSize: NotchScreenReader.availableContentSize(for: metrics, on: screen)
        )
        let screens = ScreenMapping.descriptors.map(\.frame)
        let targetScreen = Rect(
            x: Double(screen.frame.minX),
            y: Double(screen.frame.minY),
            width: Double(screen.frame.width),
            height: Double(screen.frame.height)
        )
        eventLog.log("panel_attempt", [
            "reason": .string(reason),
            "axTrusted": .bool(AXIsProcessTrusted()),
            "menuOpen": .bool(MenuBarProbe.hasOpenMenu()),
        ])
        controller.isCollapsed = { [weak self] in self?.statusItems.isCollapsed ?? false }
        controller.present(
            geometry: geometry,
            arrowMinX: Double(toggle.minX),
            screens: screens,
            targetScreen: targetScreen,
            trigger: reason
        )
    }

    func close(reason: String) {
        controller.close(reason: reason)
    }

    func diagnosticJSON() -> JSONValue {
        let notchScreens = NSScreen.screens.filter {
            NotchScreenReader.metrics(for: $0) != nil
        }.count
        return .object([
            "enabled": .bool(settings.panelEnabled),
            "axTrusted": .bool(AXIsProcessTrusted()),
            "notchScreenCount": .number(Double(notchScreens)),
            "otherManagers": .array(MenuBarProbe.otherManagerNames().map(JSONValue.string)),
            "last": lastDiagnostic?.json() ?? .null,
        ])
    }

    private func handle(_ outcome: NotchPanelLoadOutcome, elapsed: Int) {
        switch outcome {
        case .ready(let count):
            record(.ready, itemCount: count, elapsed: elapsed, log: true)
        case .empty:
            record(.empty, elapsed: elapsed, log: true)
        case .permissionDenied:
            record(.permissionDenied, elapsed: elapsed, log: true)
        case .timedOut(let milliseconds):
            record(.timedOut, elapsed: milliseconds, log: true)
        case .failed(let message):
            record(.failed, elapsed: elapsed, detail: message, log: true)
        }
    }

    private func record(
        _ outcome: NotchPanelDiagnostic.Outcome,
        itemCount: Int = 0,
        elapsed: Int = 0,
        detail: String? = nil,
        log: Bool = false
    ) {
        let diagnostic = NotchPanelDiagnostic(
            outcome: outcome,
            at: Date(),
            itemCount: itemCount,
            elapsedMilliseconds: elapsed,
            axTrusted: AXIsProcessTrusted(),
            menuOpen: MenuBarProbe.hasOpenMenu(),
            detail: detail
        )
        lastDiagnostic = diagnostic
        guard log, settings.panelEnabled else { return }
        eventLog.log("panel_result", [
            "outcome": .string(diagnostic.outcome.rawValue),
            "elapsedMs": .number(Double(diagnostic.elapsedMilliseconds)),
            "itemCount": .number(Double(diagnostic.itemCount)),
            "axTrusted": .bool(diagnostic.axTrusted),
            "menuOpen": .bool(diagnostic.menuOpen),
            "detail": diagnostic.detail.map(JSONValue.string) ?? .null,
        ])
    }
}
