import AppKit
import BarFoldProtocol
import Combine

enum FoldRequestResult: Sendable, Equatable {
    case applied
    case blockedByPendingAction
    case engineUnavailable
    case failed
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var settings: SettingsStore!
    private var statusItems: StatusItemController!
    private var menuController: MenuController!
    private var eventLog: EventLog!
    private var capability: CapabilityReport!
    private var probe: ProbeService!
    private var router: CommandRouter!
    private var controlServer: ControlServer!
    private var hoverMonitor: HoverMonitor!
    private var autoCollapse: AutoCollapseController!
    private var hotkeyManager: HotkeyManager!
    private var hotkeyError: String?
    private var updateController: UpdateController!
    private var launchStabilizer: LaunchStabilizer?
    private var notchPanel: FoldedPanelCoordinator!
    private var panelHotkeyManager: HotkeyManager!
    private var panelHotkeyError: String?
    private var panelSettingCancellable: AnyCancellable?
    private var panelSyntheticSettingCancellable: AnyCancellable?
    private var lockDescriptor: Int32 = -1
    private var safeMode = false
    private let startedAt = Date()
    private var engineDegradedReason: String?
    private var settingsWindowController: SettingsWindowController?
    private var onboardingWindowController: OnboardingWindowController?
    private let loginItemManager = LoginItemManager()
    private var isFinishingOnboarding = false

    private var testMode: Bool {
        ProcessInfo.processInfo.environment["BARFOLD_TEST_MODE"] == "1"
            || CommandLine.arguments.contains("--test-mode")
    }

    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0"
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSLog("BarFold: willFinishLaunching pid=%d bundle=%@", getpid(), Bundle.main.bundleIdentifier ?? "nil")
        NSApp.setActivationPolicy(.accessory)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSLog("BarFold: didFinishLaunching start")
        let acquired = acquireSingleInstanceLock()
        NSLog("BarFold: lock acquired=%d", acquired ? 1 : 0)
        guard acquired else {
            activateExistingInstanceAndExit()
            return
        }

        try? BarFoldPaths.ensureSupportDirectory()
        eventLog = EventLog()
        // The dispatch barrier's own stale-validating report, written before any
        // controller exists. It carries only an 8-character token prefix and an
        // elapsed duration; never a target, process or window identifier.
        AXDispatchBarrier.shared.onStaleValidating = { [weak self] tokenPrefix, elapsed in
            self?.eventLog?.log("barrier_stale_validating", [
                "token": .string(tokenPrefix),
                "elapsed": .number(elapsed),
            ])
        }
        settings = SettingsStore()
        capability = CapabilityDetector.detect(override: settings.engineOverride)
        safeMode = ProcessInfo.processInfo.environment["BARFOLD_SAFE_MODE"] == "1"
            || NSEvent.modifierFlags.contains(.option)

        updateController = UpdateController()
        updateController.setAutomaticallyChecks(settings.updateAutomatically)
        updateController.onStatusChange = { [weak self] in
            self?.writeState()
        }

        statusItems = StatusItemController(capability: capability, testMode: testMode)
        notchPanel = FoldedPanelCoordinator(
            settings: settings,
            statusItems: statusItems,
            eventLog: eventLog
        )
        notchPanel.isSafeMode = { [weak self] in self?.safeMode ?? true }
        panelSettingCancellable = settings.$panelEnabled
            .dropFirst()
            .sink { [weak self] enabled in
                guard let self else { return }
                if enabled {
                    self.notchPanel?.setDisplayEnabled(true)
                } else {
                    // Suppression is part of disabling: a late observation must
                    // never re-show a panel the user turned off. The arrow-menu
                    // recovery entry stays because the handoff/restore state is
                    // untouched here.
                    self.notchPanel?.setDisplayEnabled(false)
                }
                self.applyPanelHotkey(panelEnabled: enabled)
            }
        panelSyntheticSettingCancellable = settings.$panelSyntheticRightClickEnabled
            .dropFirst()
            .sink { [weak self] enabled in
                self?.notchPanel?.setSyntheticRightClickEnabled(enabled)
            }
        notchPanel.setTemporaryCollapsed = { [weak self] collapsed in
            guard let self, let statusItems = self.statusItems,
                  statusItems.engine.isAvailable else { return false }
            self.setCollapsed(collapsed, reason: "panel-transaction")
            return self.statusItems.isCollapsed == collapsed
        }
        notchPanel.onKeepExpanded = { [weak self] in
            self?.setCollapsed(false, reason: "panel-keep-expanded")
        }
        notchPanel.onUnavailable = { [weak self] message in
            self?.showPanelUnavailable(message)
        }
        // Apply the expanded geometry immediately. A separator left visible at
        // launch would keep its ~24 pt hole until the first toggle.
        if !(settings.hasCompletedOnboarding && settings.lastCollapsed && !safeMode) {
            try? statusItems.engine.expand()
        }
        menuController = MenuController(settings: settings)
        wireMenu()

        // The first accessibility call to each app costs 40–200 ms; warm the
        // connections after launch so the item list is instant on first use.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            MenuBarItemCatalog.warmUp()
        }

        statusItems.onToggle = { [weak self] in
            self?.toggle(reason: "click")
        }
        statusItems.onMenu = { [weak self] item in
            self?.menuController.show(from: item)
        }

        hoverMonitor = HoverMonitor(settings: settings)
        hoverMonitor.isCollapsed = { [weak self] in self?.statusItems.isCollapsed ?? true }
        hoverMonitor.isEnabled = { [weak self] in !(self?.safeMode ?? true) }
        hoverMonitor.toggleFrame = { [weak self] in
            guard let frame = self?.statusItems.toggleFrame else { return nil }
            return Rect(
                x: Double(frame.origin.x),
                y: Double(frame.origin.y),
                width: Double(frame.width),
                height: Double(frame.height)
            )
        }
        hoverMonitor.onHover = { [weak self] in
            guard let self, self.notchPanel?.isHoldingExpansion != true else { return }
            self.setCollapsed(false, reason: "hover")
        }
        hoverMonitor.start()

        autoCollapse = AutoCollapseController(settings: settings)
        autoCollapse.isCollapsed = { [weak self] in self?.statusItems.isCollapsed ?? true }
        autoCollapse.isEnabled = { [weak self] in !(self?.safeMode ?? true) }
        autoCollapse.isHeld = { [weak self] in self?.notchPanel?.holdsAutoCollapse ?? false }
        autoCollapse.onCollapse = { [weak self] in
            self?.setCollapsed(true, reason: "auto")
        }
        autoCollapse.start()
        // Releasing an unconfirmed hold keeps the bar expanded even after the
        // panel closes. A dedicated disarm callback is required: the panel's
        // transaction path can re-arm auto-collapse on its own.
        notchPanel.onPreserveExpandedAfterUnconfirmedRelease = { [weak self] in
            self?.autoCollapse?.disarm()
        }
        // The panel's single explicit surface-hold state drives arming: a hold
        // that begins while the bar is already expanded must disarm immediately
        // (there is no fold-state change for the policy to see), and a read may
        // restore only the snapshot it took itself.
        notchPanel.autoCollapseArmed = { [weak self] in self?.autoCollapse?.isArmed ?? false }
        notchPanel.onRestoreArming = { [weak self] armed in
            guard let self, let autoCollapse = self.autoCollapse else { return }
            if armed, self.notchPanel?.hasSurfaceHold == true {
                autoCollapse.disarm()
            } else if armed {
                autoCollapse.arm()
            } else {
                autoCollapse.disarm()
            }
        }
        notchPanel.onSurfaceHoldChanged = { [weak self] pending, reason in
            guard let self else { return }
            if pending { self.autoCollapse?.disarm() }
            self.eventLog?.log("panel_surface_hold", [
                "state": .string(pending ? "pendingUnproven" : "cleared"),
                "reason": .string(reason),
            ])
        }

        hotkeyManager = HotkeyManager { [weak self] in
            self?.toggle(reason: "hotkey")
        }
        panelHotkeyManager = HotkeyManager(identifier: 2, signature: 0x4246706E) { // 'BFpn'
            [weak self] in
            self?.presentPanelFromHotkey()
        }

        probe = ProbeService(
            statusItems: statusItems,
            settings: settings,
            capability: capability,
            startedAt: startedAt,
            testMode: testMode
        )
        probe.safeMode = { [weak self] in self?.safeMode ?? false }
        probe.version = { [weak self] in self?.appVersion ?? "0.1.0" }
        probe.socketPath = BarFoldPaths.socketURL.path
        probe.hotkeyError = { [weak self] in self?.hotkeyError }
        probe.loginItemStatus = { [weak self] in self?.loginItemManager.status().json }
        probe.updateStatus = { [weak self] in self?.updateController.status }
        probe.panelDiagnostics = { [weak self] in self?.notchPanel?.diagnosticJSON() }

        router = CommandRouter(
            settings: settings,
            statusItems: statusItems,
            probe: probe,
            eventLog: eventLog,
            capability: capability,
            startedAt: startedAt,
            version: appVersion,
            testMode: testMode
        )
        router.onSetCollapsed = { [weak self] collapsed, reason in
            self?.setCollapsed(collapsed, reason: reason) ?? .engineUnavailable
        }
        router.onToggle = { [weak self] reason in
            self?.toggle(reason: reason) ?? .engineUnavailable
        }
        router.onQuit = { NSApp.terminate(nil) }
        router.isSafeMode = { [weak self] in self?.safeMode ?? true }
        router.isMenuOpen = { [weak self] in self?.menuController?.isMenuOpen ?? false }
        notchPanel.openAccessibilitySettings = { [weak self] in
            self?.router.openAccessibilitySettings()
        }
        router.onOpenSettings = { [weak self] tab in
            let resolved = SettingsTab(rawValue: tab ?? "") ?? .general
            self?.openSettings(tab: resolved)
        }
        router.onHotkeyChanged = { [weak self] in self?.applyHotkey() }
        router.onHoverSimulate = { [weak self] durationMs in self?.simulateHover(durationMs) }
        router.onPanelPresent = { [weak self] in
            guard let self, let panel = self.notchPanel else { return nil }
            panel.present(trigger: .command, silent: true)
            return panel.diagnosticJSON()
        }
        router.onPanelClose = { [weak self] in
            guard let self, let panel = self.notchPanel else { return nil }
            panel.close(reason: "cli")
            return panel.diagnosticJSON()
        }
        router.onPanelItems = { [weak self] in
            guard let panel = self?.notchPanel else {
                return .failure(ControlError(
                    code: ControlErrorCode.unsupported,
                    message: "Panel is unavailable"
                ))
            }
            return panel.controlItemsJSON()
        }
        router.onPanelActivate = { [weak self] itemID, intent, requestID in
            guard let panel = self?.notchPanel else {
                return .failure(ControlError(
                    code: ControlErrorCode.unsupported,
                    message: "Panel is unavailable"
                ))
            }
            return panel.controlActivate(itemID: itemID, intent: intent, requestID: requestID)
        }
        router.onPanelActionStatus = { [weak self] requestID in
            self?.notchPanel?.controlActionJSON(requestID: requestID) ?? .object([:])
        }
        router.onPanelHold = { [weak self] in
            self?.notchPanel?.controlHoldJSON() ?? .object([:])
        }
        router.updateStatus = { [weak self] in
            self?.updateController.status ?? .object([:])
        }
        router.onUpdateCheck = { [weak self] in
            guard let self else { return .object(["configured": false]) }
            if self.updateController.checkForUpdates() {
                return .object(["started": true, "configured": true])
            }
            return .object([
                "configured": false,
                "reason": "Sparkle is not configured in this build",
            ])
        }
        router.loginItemStatus = { [weak self] in
            self?.loginItemManager.status().json ?? .object([:])
        }
        router.onLoginItemChange = { [weak self] enabled in
            guard let self else {
                return .failure(NSError(
                    domain: "BarFold",
                    code: -1,
                    userInfo: [NSLocalizedDescriptionKey: "BarFold is shutting down"]
                ))
            }
            switch self.setLoginItem(enabled) {
            case .success(let snapshot): return .success(snapshot.json)
            case .failure(let error): return .failure(error)
            }
        }

        controlServer = ControlServer { [weak self] request in
            guard let self, let router = self.router else {
                return .failure(
                    id: request.id,
                    command: request.command,
                    code: ControlErrorCode.internalError,
                    message: "BarFold is shutting down"
                )
            }
            return MainActor.assumeIsolated {
                router.handle(request)
            }
        }
        do {
            try controlServer.start()
            eventLog.log("control_server_started", [
                "socket": .string(BarFoldPaths.socketURL.path),
            ])
        } catch {
            eventLog.log("control_server_failed", [
                "message": .string(error.localizedDescription),
            ])
        }

        eventLog.log("launch", [
            "version": .string(appVersion),
            "os": .string(capability.osVersion),
            "engine": .string(capability.kind.rawValue),
            "engineAvailable": .bool(capability.kind == .lengthSpacer),
            "testMode": .bool(testMode),
            "safeMode": .bool(safeMode),
        ])
        applyHotkey()
        writeState()
        NSLog("BarFold: launch complete engine=%@ toggleFrame=%@", capability.kind.rawValue,
              statusItems.toggleFrame.map { NSStringFromRect($0) } ?? "nil")

        // The status item windows are placed after the first run-loop turn.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.writeState()
        }

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screenParametersChanged),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(workspaceWillSleep),
            name: NSWorkspace.willSleepNotification,
            object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(workspaceDidWake),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(workspaceDidLaunchApp),
            name: NSWorkspace.didLaunchApplicationNotification,
            object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(workspaceActiveSpaceDidChange),
            name: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil
        )
        router.startNewItemWatcher()

        if !safeMode, settings.hasCompletedOnboarding, settings.lastCollapsed {
            startLaunchStabilizer(reason: "launch")
        }

        if !testMode, !safeMode, !settings.hasCompletedOnboarding {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                self?.showOnboarding()
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationWillTerminate(_ notification: Notification) {
        NSLog("BarFold: willTerminate")
        launchStabilizer?.cancel()
        notchPanel?.close(reason: "quit")
        hoverMonitor?.stop()
        autoCollapse?.stop()
        hotkeyManager?.unregister()
        panelHotkeyManager?.unregister()
        // Never leave the user's menu bar folded after BarFold is gone.
        if let statusItems, statusItems.engine.isAvailable, statusItems.isCollapsed {
            try? statusItems.engine.expand()
        }
        controlServer?.stop()
        eventLog?.log("terminate", ["version": .string(appVersion)])
        releaseSingleInstanceLock()
    }

    // MARK: - Actions

    @discardableResult
    func toggle(reason: String) -> FoldRequestResult {
        if ["click", "menu", "cli"].contains(reason) {
            launchStabilizer?.cancel()
        }
        return setCollapsed(!statusItems.isCollapsed, reason: reason)
    }

    @discardableResult
    func setCollapsed(_ collapsed: Bool, reason: String) -> FoldRequestResult {
        let isPanelTransaction = reason == "panel-transaction"
        guard let statusItems, statusItems.engine.isAvailable else {
            eventLog?.log("collapse_refused", ["reason": .string(capability.detail)])
            return .engineUnavailable
        }

        if collapsed, AXDispatchBarrier.shared.foldDecision() == .blocked {
            // The independent AX gate outlives UI handoff/generation. Every
            // actual collapse path (manual, CLI, auto, launch/wake restore,
            // screen-delay and toggle) reaches this one point before the engine
            // call, so none can fold while a token is validating or claimed.
            let message = L10n.t(
                "图标动作正在处理，完成前不能折叠；请稍候。",
                "The icon action is still being processed; folding is unavailable until it finishes."
            )
            eventLog?.log("collapse_blocked", [
                "reason": .string(reason),
                "message": .string("AX dispatch gate is busy"),
            ])
            statusItems.toggleItem.button?.toolTip = message
            if notchPanel?.isVisible == true {
                notchPanel?.showStatusMessage(message)
            } else if ["click", "hotkey", "menu"].contains(reason) {
                NSSound.beep()
            }
            return .blockedByPendingAction
        }

        if collapsed, !isPanelTransaction {
            notchPanel?.close(reason: "collapse")
        }

        if ["click", "menu", "cli", "safe-mode"].contains(reason) {
            launchStabilizer?.cancel()
        }

        do {
            if collapsed {
                try statusItems.engine.collapse()
            } else {
                try statusItems.engine.expand()
            }
            statusItems.refreshIcon()
            if !isPanelTransaction {
                settings.lastCollapsed = collapsed
            }
            let origin = ExpansionOrigin.resolve(reason: reason)
            if collapsed, !isPanelTransaction,
               origin == .userInitiated || origin == .cli {
                // Clear condition (b): the user's own fold actually reached the
                // engine. A failed fold never gets here, so the surface hold
                // survives it.
                notchPanel?.userFoldDidApply(reason: reason)
            }
            switch AutoCollapseArmingPolicy.action(
                collapsed: collapsed,
                origin: origin,
                unprovenSurfaceHold: notchPanel?.hasSurfaceHold ?? false
            ) {
            case .arm:
                autoCollapse?.arm()
            case .disarm:
                autoCollapse?.disarm()
            case .unchanged:
                break
            }
            writeState()
            eventLog.log(collapsed ? "collapse" : "expand", ["reason": .string(reason)])
            NotificationCenter.default.post(name: .barFoldStateDidChange, object: nil)
            if !collapsed {
                notchPanel?.presentAfterExpansion(reason: reason)
            }

            if collapsed {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                    self?.verifyCollapsedState()
                }
            }
        } catch {
            eventLog.log("engine_error", ["message": .string(error.localizedDescription)])
            try? statusItems.engine.expand()
            statusItems.refreshIcon()
            showError(error.localizedDescription)
            return .failed
        }
        return .applied
    }

    private func verifyCollapsedState() {
        guard statusItems.isCollapsed else { return }
        let verification = statusItems.engine.verify()
        eventLog.log("engine_verification", [
            "ok": .bool(verification.ok),
            "checks": .array(verification.checks.map { check in
                .object([
                    "name": .string(check.name),
                    "status": .string(check.status),
                    "detail": .string(check.detail),
                ])
            }),
        ])
        guard !verification.ok else {
            engineDegradedReason = nil
            return
        }

        let message = verification.checks
            .filter { $0.status == "fail" }
            .map { "\($0.name): \($0.detail)" }
            .joined(separator: "; ")
        engineDegradedReason = message
        eventLog.log("engine_degraded", ["message": .string(message)])
        notchPanel?.close(reason: "engine")
        try? statusItems.engine.expand()
        statusItems.refreshIcon()
        settings.lastCollapsed = false
        writeState()
    }

    private func startLaunchStabilizer(reason: String) {
        launchStabilizer?.cancel()
        let stabilizer = LaunchStabilizer()
        launchStabilizer = stabilizer
        stabilizer.start { [weak self] stable in
            guard let self, self.settings.lastCollapsed else { return }
            self.eventLog.log("layout_stable", [
                "stable": .bool(stable),
                "reason": .string(reason),
            ])
            self.setCollapsed(true, reason: "restore")
        }
    }

    private func applyHotkey() {
        guard let hotkeyManager else { return }
        let combo = settings.hotkey
        if let combo, combo == settings.panelHotkey {
            panelHotkeyManager?.unregister()
        }
        switch hotkeyManager.register(combo) {
        case .success:
            hotkeyError = nil
            eventLog?.log("hotkey_registered", [
                "combo": .string(combo?.displayString ?? "none"),
            ])
        case .failure(let error):
            hotkeyError = error.localizedDescription
            eventLog?.log("hotkey_failed", [
                "combo": .string(combo?.displayString ?? "none"),
                "message": .string(error.localizedDescription),
            ])
        }
        applyPanelHotkey()
    }

    private func applyPanelHotkey(panelEnabled: Bool? = nil) {
        guard let panelHotkeyManager else { return }
        guard panelEnabled ?? settings.panelEnabled else {
            panelHotkeyManager.unregister()
            panelHotkeyError = nil
            return
        }
        let combo = settings.panelHotkey
        if let combo, let fold = settings.hotkey, combo == fold {
            panelHotkeyManager.unregister()
            panelHotkeyError = L10n.t(
                "不能与折叠快捷键相同：\(combo.displayString)",
                "Must differ from the fold shortcut: \(combo.displayString)"
            )
            return
        }
        switch panelHotkeyManager.register(combo) {
        case .success:
            panelHotkeyError = nil
        case .failure(let error):
            panelHotkeyError = error.localizedDescription
        }
    }

    private func presentPanelFromHotkey() {
        guard settings.panelEnabled else {
            eventLog?.log("panel_unavailable", FoldedPanelDiagnostics.eventDetails(
                reason: "panelDisabled",
                stage: "hotkey",
                displayID: nil,
                menuBarDisplayID: nil
            ))
            showPanelUnavailable(L10n.t(
                "刘海下方面板未开启；可在设置 > 菜单栏中开启。",
                "The notch panel is off. Enable it in Settings > Menu Bar."
            ))
            return
        }
        notchPanel?.present(trigger: .hotkey)
    }

    private func presentPanelFromMenu() {
        guard settings.panelEnabled else { return }
        let origin = NSEvent.mouseLocation
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            self?.notchPanel?.present(trigger: .menu, origin: origin)
        }
    }

    private func showPanelUnavailable(_ message: String) {
        // The coordinator already logged the reason code and display ids
        // before calling this. The user-facing sentence is not written to the
        // event log: it may name a display and must stay out of diagnostics.
        statusItems.toggleItem.button?.toolTip = message
        NSSound.beep()
        let alert = NSAlert()
        alert.messageText = L10n.t("无法打开隐藏图标面板", "Cannot open the hidden icons panel")
        alert.informativeText = message
        alert.alertStyle = .informational
        alert.addButton(withTitle: L10n.t("好", "OK"))
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    private func simulateHover(_ durationMs: Int) {
        launchStabilizer?.cancel()
        setCollapsed(false, reason: "hover-simulate")
        autoCollapse.simulateHover(duration: Double(durationMs) / 1000)
        eventLog.log("hover_simulate", [
            "durationMs": .number(Double(durationMs)),
        ])
    }

    @objc private func workspaceActiveSpaceDidChange() {
        guard let notchPanel, notchPanel.isVisible else { return }
        notchPanel.close(reason: "space")
    }

    @objc private func screenParametersChanged() {        guard let statusItems, statusItems.engine.isAvailable else { return }
        notchPanel?.close(reason: "screen")
        let wasCollapsed = statusItems.isCollapsed
        if wasCollapsed {
            try? statusItems.engine.expand()
        }
        if let engine = statusItems.engine as? LengthSpacerEngine {
            engine.updateCollapsedLength(
                CGFloat(MenuBarGeometry.collapsedLength(for: ScreenMapping.descriptors))
            )
        }
        if wasCollapsed {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                self?.setCollapsed(true, reason: "screen-change")
            }
        }
        writeState()
    }

    @objc private func workspaceWillSleep() {
        notchPanel?.close(reason: "sleep")
        if statusItems.isCollapsed {
            setCollapsed(false, reason: "sleep")
        }
    }

    @objc private func workspaceDidLaunchApp() {
        router.handleAppLaunched()
    }

    @objc private func workspaceDidWake() {
        guard settings.hasCompletedOnboarding, settings.lastCollapsed, !safeMode else { return }
        startLaunchStabilizer(reason: "wake")
    }

    private func wireMenu() {
        menuController.isCollapsed = { [weak self] in self?.statusItems.isCollapsed ?? false }
        menuController.engineAvailable = { [weak self] in self?.statusItems.engine.isAvailable ?? false }
        menuController.safeModeActive = { [weak self] in self?.safeMode ?? false }
        menuController.onToggle = { [weak self] in self?.toggle(reason: "menu") }
        menuController.onOpenSettings = { [weak self] in self?.openSettings(tab: .general) }
        menuController.onToggleSafeMode = { [weak self] in self?.toggleSafeMode() }
        menuController.onCheckForUpdates = { [weak self] in self?.showUpdates() }
        menuController.onAbout = { [weak self] in self?.openSettings(tab: .about) }
        menuController.onQuit = { NSApp.terminate(nil) }
        menuController.newItemHintCount = { [weak self] in self?.router.pendingNewItemCount ?? 0 }
        menuController.newItemHintTitles = { [weak self] in self?.router.pendingNewItemTitles ?? [] }
        menuController.panelAvailable = { [weak self] in
            guard let self else { return false }
            return self.settings.panelEnabled && self.statusItems.engine.isAvailable
        }
        menuController.panelHotkey = { [weak self] in self?.settings.panelHotkey }
        menuController.onShowPanel = { [weak self] in self?.presentPanelFromMenu() }
        menuController.canReturnToPanel = { [weak self] in
            self?.notchPanel?.canReturnToPanel ?? false
        }
        menuController.onReturnToPanel = { [weak self] in
            self?.notchPanel?.returnToPanel()
        }
        menuController.canRestoreFold = { [weak self] in
            self?.notchPanel?.canRestoreFold ?? false
        }
        menuController.onRestoreFold = { [weak self] in
            guard let self else { return }
            self.notchPanel?.restoreFold()
            self.writeState()
        }
        menuController.canDeclareSurfaceClosed = { [weak self] in
            self?.notchPanel?.hasSurfaceHold ?? false
        }
        menuController.onDeclareSurfaceClosed = { [weak self] in
            self?.notchPanel?.declareNativeSurfaceClosed()
        }
        menuController.onMoveNewItems = { [weak self] in
            guard let self else { return }
            if self.router.movePendingNewItems(menuInitiated: true) == nil {
                self.eventLog.log("new_item_move_refused")
            }
        }
        menuController.onDismissNewItems = { [weak self] in
            self?.router.dismissPendingNewItems()
        }
    }

    private func toggleSafeMode() {
        safeMode.toggle()
        if safeMode {
            notchPanel?.close(reason: "safe-mode")
            setCollapsed(false, reason: "safe-mode")
        }
        eventLog.log("safe_mode", ["enabled": .bool(safeMode)])
    }

    private func openSettings(tab: SettingsTab = .general) {
        if settingsWindowController == nil {
            settingsWindowController = SettingsWindowController(
                settings: settings,
                actions: makeSettingsActions()
            )
        }
        settingsWindowController?.show(tab: tab)
    }

    private func makeSettingsActions() -> SettingsActions {
        SettingsActions(
            isCollapsed: { [weak self] in self?.statusItems.isCollapsed ?? false },
            toggleCollapsed: { [weak self] in self?.toggle(reason: "menu") },
            expand: { [weak self] in self?.setCollapsed(false, reason: "settings") },
            doctor: { [weak self] in self?.probe.doctorData() ?? .null },
            selfTest: { [weak self] in self?.router.selfTestData() ?? .null },
            screens: { ScreenMapping.descriptors },
            engineDescription: { [weak self] in self?.capability.detail ?? "" },
            hotkeyError: { [weak self] in self?.hotkeyError },
            setHotkey: { [weak self] combo in self?.updateHotkey(combo) },
            panelHotkeyError: { [weak self] in self?.panelHotkeyError },
            setPanelHotkey: { [weak self] combo in self?.updatePanelHotkey(combo) },
            loginItemStatus: { [weak self] in self?.loginItemManager.status() ?? .disabled },
            setLoginItem: { [weak self] enabled in
                self?.setLoginItem(enabled)
                    ?? .failure(NSError(
                        domain: "BarFold",
                        code: -1,
                        userInfo: [NSLocalizedDescriptionKey: "BarFold is shutting down"]
                    ))
            },
            openLoginItemSettings: { [weak self] in self?.loginItemManager.openSystemSettings() },
            checkForUpdates: { [weak self] in self?.showUpdates() },
            setAutomaticUpdates: { [weak self] enabled in
                self?.updateController?.setAutomaticallyChecks(enabled)
            },
            quit: { NSApp.terminate(nil) },
            resetOnboarding: { [weak self] in self?.resetOnboarding() },
            arrowFrame: { [weak self] in self?.arrowFrameString ?? "—" },
            socketPath: { BarFoldPaths.socketURL.path },
            itemsTrusted: { [weak self] in self?.router.itemsTrusted ?? false },
            refreshItems: { [weak self] completion in self?.router.refreshItems(completion) },
            moveItems: { [weak self] ids, group, before in
                self?.router.startItemMove(ids: ids, group: group, before: before, index: 0) != nil
            },
            undoItems: { [weak self] in self?.router.undoItems() != nil },
            currentMoveJob: { [weak self] in self?.router.currentMoveJob },
            canUndoItems: { [weak self] in self?.router.canUndoItems ?? false },
            openAccessibilitySettings: { [weak self] in self?.router.openAccessibilitySettings() },
            panelStatus: { [weak self] in self?.notchPanel?.diagnosticJSON() }
        )
    }

    private func updateHotkey(_ combo: KeyCombo?) {
        settings.hotkey = combo
        applyHotkey()
    }

    private func updatePanelHotkey(_ combo: KeyCombo?) {
        settings.panelHotkey = combo
        applyPanelHotkey()
    }

    private func setLoginItem(_ enabled: Bool) -> Result<LoginItemSnapshot, Error> {
        do {
            let snapshot = try loginItemManager.setEnabled(enabled)
            eventLog.log("login_item", [
                "enabled": .bool(snapshot.enabled),
                "backend": .string(snapshot.backend),
            ])
            return .success(snapshot)
        } catch {
            eventLog.log("login_item_failed", [
                "message": .string(error.localizedDescription),
            ])
            return .failure(error)
        }
    }

    private func showOnboarding() {
        if let onboardingWindowController {
            onboardingWindowController.show()
            return
        }
        let actions = OnboardingActions(
            complete: { [weak self] in self?.finishOnboarding() },
            setLoginItem: { [weak self] enabled in
                self?.setLoginItem(enabled)
                    ?? .failure(NSError(
                        domain: "BarFold",
                        code: -1,
                        userInfo: [NSLocalizedDescriptionKey: "BarFold is shutting down"]
                    ))
            },
            loginItemStatus: { [weak self] in self?.loginItemManager.status() ?? .disabled }
        )
        onboardingWindowController = OnboardingWindowController(actions: actions)
        onboardingWindowController?.show()
        eventLog.log("onboarding_shown")
    }

    private func finishOnboarding() {
        guard !isFinishingOnboarding else { return }
        isFinishingOnboarding = true
        settings.hasCompletedOnboarding = true
        onboardingWindowController?.close()
        onboardingWindowController = nil
        eventLog.log("onboarding_completed")
        if settings.lastCollapsed {
            startLaunchStabilizer(reason: "onboarding")
        }
        isFinishingOnboarding = false
    }

    private func resetOnboarding() {
        settings.hasCompletedOnboarding = false
        settingsWindowController?.close()
        showOnboarding()
    }

    private var arrowFrameString: String {
        guard let frame = statusItems.toggleFrame else { return "—" }
        return "x=\(Int(frame.origin.x)) y=\(Int(frame.origin.y)) \(Int(frame.width))×\(Int(frame.height))"
    }

    private func showUpdates() {
        if updateController.checkForUpdates() {
            return
        }
        let alert = NSAlert()
        alert.messageText = L10n.checkForUpdates
        alert.informativeText = L10n.t(
            "更新检查尚未配置：需要固定签名与 Sparkle EdDSA 公钥。",
            "Update checks are not configured: the fixed signature and Sparkle EdDSA public key are required."
        )
        alert.alertStyle = .informational
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    private func showError(_ message: String) {
        let alert = NSAlert()
        alert.messageText = L10n.t("BarFold 遇到问题", "BarFold hit a problem")
        alert.informativeText = message + "\n\n" + L10n.t("已自动恢复为展开状态，菜单栏不会留在异常状态。",
                                                          "BarFold expanded the bar automatically so it is not left in a broken state.")
        alert.alertStyle = .warning
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    // MARK: - State

    private func writeState() {
        var state: [String: Any] = [
            "version": appVersion,
            "pid": getpid(),
            "updatedAt": ISO8601DateFormatter().string(from: Date()),
            "collapsed": statusItems.isCollapsed,
            "engine": statusItems.engine.kind.rawValue,
            "engineAvailable": statusItems.engine.isAvailable,
            "engineDegradedReason": engineDegradedReason ?? "",
            "testMode": testMode,
            "safeMode": safeMode,
            "osVersion": capability.osVersion,
            "capability": capability.detail,
            "socketPath": BarFoldPaths.socketURL.path,
            "updateConfigured": updateController?.isConfigured ?? false,
            "updateAvailable": updateController?.updateAvailable ?? false,
            "screens": ScreenMapping.descriptors.map { screen -> [String: Any] in
                [
                    "name": screen.name,
                    "frame": ["x": screen.frame.x, "y": screen.frame.y,
                              "width": screen.frame.width, "height": screen.frame.height],
                    "visibleFrame": ["x": screen.visibleFrame.x, "y": screen.visibleFrame.y,
                                     "width": screen.visibleFrame.width, "height": screen.visibleFrame.height],
                    "safeAreaTop": screen.safeAreaTop,
                    "isMain": screen.isMain,
                ]
            },
        ]
        if let frame = statusItems.toggleFrame {
            state["toggleFrame"] = ["x": frame.origin.x, "y": frame.origin.y,
                                    "width": frame.width, "height": frame.height]
        }
        if let frame = statusItems.separatorFrame {
            state["separatorFrame"] = ["x": frame.origin.x, "y": frame.origin.y,
                                       "width": frame.width, "height": frame.height]
        }
        state["separatorLength"] = statusItems.separatorLength

        guard let data = try? JSONSerialization.data(withJSONObject: state, options: [.prettyPrinted, .sortedKeys]) else {
            return
        }
        try? data.write(to: BarFoldPaths.stateURL, options: [.atomic])
        _ = chmod(BarFoldPaths.stateURL.path, 0o600)
    }

    // MARK: - Single instance

    private func acquireSingleInstanceLock() -> Bool {
        try? BarFoldPaths.ensureSupportDirectory()
        let descriptor = open(BarFoldPaths.lockURL.path, O_CREAT | O_RDWR, 0o600)
        guard descriptor >= 0 else { return true }
        if flock(descriptor, LOCK_EX | LOCK_NB) != 0 {
            close(descriptor)
            return false
        }
        lockDescriptor = descriptor
        ftruncate(descriptor, 0)
        let pid = "\(getpid())\n"
        _ = pid.withCString { write(descriptor, $0, strlen($0)) }
        return true
    }

    private func releaseSingleInstanceLock() {
        guard lockDescriptor >= 0 else { return }
        flock(lockDescriptor, LOCK_UN)
        close(lockDescriptor)
        lockDescriptor = -1
    }

    private func activateExistingInstanceAndExit() {
        NSLog("BarFold: existing instance found, exiting")
        if let app = NSRunningApplication
            .runningApplications(withBundleIdentifier: BarFoldPaths.bundleIdentifier)
            .first(where: { $0.processIdentifier != getpid() }) {
            app.activate(options: [.activateIgnoringOtherApps])
        }
        exit(0)
    }
}
