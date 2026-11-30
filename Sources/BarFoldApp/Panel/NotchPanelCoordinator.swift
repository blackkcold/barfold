import AppKit
import BarFoldProtocol

@MainActor
final class NotchPanelCoordinator {
    private let settings: SettingsStore
    private let statusItems: StatusItemController
    private let eventLog: EventLog
    private let controller = NotchPanelController()

    init(settings: SettingsStore, statusItems: StatusItemController, eventLog: EventLog) {
        self.settings = settings
        self.statusItems = statusItems
        self.eventLog = eventLog
    }

    var isVisible: Bool { controller.isActive }

    /// Called after the user expanded the bar by hovering. Launch restore, CLI
    /// expand, settings-triggered expansion, click and hotkey expansion never
    /// reach this method with a matching reason.
    func presentAfterExpansion(reason: String) {
        guard settings.panelEnabled,
              reason == "hover",
              AXIsProcessTrusted(),
              !statusItems.isCollapsed,
              let toggle = statusItems.toggleFrame else {
            return
        }

        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }),
              let metrics = NotchScreenReader.metrics(for: screen) else {
            return
        }

        let anchor = NotchScreenReader.panelFrame(for: metrics, on: screen)
        let notch = NotchScreenReader.notchRect(metrics)
        let screens = ScreenMapping.descriptors.map(\.frame)
        let targetScreen = Rect(
            x: Double(screen.frame.minX),
            y: Double(screen.frame.minY),
            width: Double(screen.frame.width),
            height: Double(screen.frame.height)
        )
        controller.isCollapsed = { [weak self] in self?.statusItems.isCollapsed ?? false }
        controller.present(
            anchor: anchor,
            notch: notch,
            arrowMinX: Double(toggle.minX),
            screens: screens,
            targetScreen: targetScreen
        )
        eventLog.log("panel_requested", ["reason": .string(reason)])
    }

    func close(reason: String) {
        controller.close(reason: reason)
    }
}
