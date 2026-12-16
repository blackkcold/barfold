import AppKit
import ApplicationServices
import BarFoldProtocol

@MainActor
final class FoldedPanelCoordinator {
    private let settings: SettingsStore
    private let statusItems: StatusItemController
    private let eventLog: EventLog
    private let controller = FoldedPanelController()
    private var selectedDisplayID: CGDirectDisplayID?
    private var selectedBandDisplayID: CGDirectDisplayID?
    private var screenSelection: String?
    private var source: FoldedPanelTrigger?
    private var lastPresent: FoldedPanelPresentRecord?
    private var lastCloseReason: String?

    var openAccessibilitySettings: () -> Void = {}
    var onKeepExpanded: () -> Void = {}
    var onUnavailable: (String) -> Void = { _ in }
    var onPreserveExpandedAfterUnconfirmedRelease: () -> Void = {}
    var setTemporaryCollapsed: (Bool) -> Bool = { _ in false }
    var isSafeMode: () -> Bool = { true }
    /// The app's live auto-collapse arming, for the panel's read snapshot.
    var autoCollapseArmed: () -> Bool = { false }
    var onRestoreArming: ((Bool) -> Void)?
    var onSurfaceHoldChanged: ((Bool, String) -> Void)?

    init(settings: SettingsStore, statusItems: StatusItemController, eventLog: EventLog) {
        self.settings = settings
        self.statusItems = statusItems
        self.eventLog = eventLog
        controller.context = { [weak self] in self?.currentContext() }
        controller.setTemporaryCollapsed = { [weak self] collapsed in
            self?.setTemporaryCollapsed(collapsed) ?? false
        }
        controller.isAutoCollapseArmed = { [weak self] in
            self?.autoCollapseArmed() ?? false
        }
        controller.isSyntheticRightClickEnabled = { [weak self] in
            self?.settings.panelSyntheticRightClickEnabled ?? false
        }
        // Seed the background-safe mirror with the persisted value; the
        // AppDelegate's Combine sink updates it on every later change.
        controller.setSyntheticRightClickEnabled(settings.panelSyntheticRightClickEnabled)
        controller.onRestoreAutoCollapseArming = { [weak self] armed in
            self?.onRestoreArming?(armed)
        }
        controller.onSurfaceHoldChanged = { [weak self] pending, reason in
            self?.onSurfaceHoldChanged?(pending, reason)
        }
        controller.onPanelEvent = { [weak self] event, code in
            self?.logPanelEvent(event: event, code: code, stage: "runtime")
        }
        controller.onReadEvent = { [weak self] event, details in
            self?.eventLog.log(event, details)
        }
        controller.onPanelDiagnostic = { [weak self] event, details in
            self?.eventLog.log(event, details)
        }
        controller.onOpenAccessibilitySettings = { [weak self] in self?.openAccessibilitySettings() }
        controller.onKeepExpanded = { [weak self] in self?.onKeepExpanded() }
        controller.onPreserveExpandedAfterUnconfirmedRelease = { [weak self] in
            self?.onPreserveExpandedAfterUnconfirmedRelease()
        }
        controller.onActivation = { [weak self] reason in
            self?.eventLog.log(FoldedPanelDiagnostics.activationEndEvent, ["reason": .string(reason)])
        }
        controller.onWindowLifecycle = { [weak self] event, reason, size in
            self?.logWindowEvent(event: event, reason: reason, size: size)
        }
    }

    var isHoldingExpansion: Bool { controller.isHoldingExpansion }
    var hasPendingRestoration: Bool { controller.hasPendingRestoration }
    /// The panel's single explicit "native surface may still be open" state.
    /// Refreshed first so a changed/exited target clears the hold by rule (d).
    var hasSurfaceHold: Bool {
        controller.refreshSurfaceHold()
        return controller.hasSurfaceHold
    }
    var isVisible: Bool { controller.hasPanel }
    var isWindowVisible: Bool { controller.isWindowVisible }
    var holdsAutoCollapse: Bool {
        FoldedPanelAutoCollapsePolicy.shouldHold(
            panelVisible: controller.isWindowVisible,
            handoffActive: controller.hasActiveHandoff,
            reading: controller.isReadingItems,
            surfaceHold: controller.hasSurfaceHold
        )
    }
    var canReturnToPanel: Bool {
        settings.panelEnabled && controller.canRevealShelf
    }
    var canRestoreFold: Bool {
        controller.hasPendingRestoration
    }

    func returnToPanel() {
        guard settings.panelEnabled else { return }
        _ = controller.revealShelf()
    }

    /// Opens the shelf for browsing only. It never changes the fold state.
    /// `silent` is used by the automatic entry points: a refusal is logged for
    /// diagnostics but never raises an alert or steals focus with a dialog.
    func present(trigger: FoldedPanelTrigger, origin: CGPoint? = nil, silent: Bool = false) {
        guard settings.panelEnabled else {
            recordPresent(
                trigger: trigger,
                stage: .present,
                outcome: .unavailable,
                code: "panelDisabled",
                includesPanelSize: false
            )
            return
        }
        source = trigger
        if controller.canRevealShelf {
            let revealed = controller.revealShelf()
            recordPresent(
                trigger: trigger,
                stage: revealed ? .opened : .window,
                outcome: revealed ? .revealed : .unavailable,
                code: revealed ? nil : "revealFailed"
            )
            if !revealed {
                if !silent {
                    onUnavailable(L10n.t(
                        "面板窗口不在屏幕上；请重新打开。",
                        "The shelf window is not on screen; open it again."
                    ))
                }
            }
            return
        }
        if hasPendingRestoration {
            reportPresentUnavailable(
                trigger: trigger,
                code: "handoffPending",
                message: L10n.t(
                    "菜单交接尚未结束。可在箭头菜单中恢复折叠。",
                    "The menu handoff is still pending. Restore folding from the arrow menu."
                ),
                stage: .present,
                silent: silent
            )
            return
        }
        source = trigger
        selectedDisplayID = nil
        selectedBandDisplayID = nil
        screenSelection = nil
        let notchCount = notchScreenCount
        guard let (screen, reason, displayID) = chooseScreen(trigger: trigger, origin: origin) else {
            reportPresentUnavailable(
                trigger: trigger,
                code: notchCount == 0 ? "noNotchScreen" : "ambiguousNotchScreen",
                message: notchCount == 0
                    ? L10n.t(
                        "没有检测到刘海屏；面板只显示在刘海屏下方。",
                        "No notched display was found; the shelf only appears under a notch."
                    )
                    : L10n.t(
                        "有多块刘海屏，无法唯一确定面板位置；请把指针移到目标屏幕或使用快捷键。",
                        "Several notched displays are available; move the pointer to the target screen or use the shortcut."
                    ),
                stage: .screen,
                silent: silent
            )
            return
        }
        selectedDisplayID = displayID
        screenSelection = reason
        guard let geometry = Self.geometry(screen) else {
            reportPresentUnavailable(
                trigger: trigger,
                code: "noGeometry",
                message: L10n.t(
                    "无法读取刘海屏的可用空间，未打开面板。",
                    "The notched display's usable space could not be read; the shelf was not opened."
                ),
                stage: .geometry,
                silent: silent
            )
            return
        }
        guard let context = currentContext() else {
            reportPresentUnavailable(
                trigger: trigger,
                code: "noContext",
                message: L10n.t(
                    "找不到菜单栏箭头或主屏几何，未打开面板。",
                    "The menu bar arrow or the primary display geometry is unavailable; the shelf was not opened."
                ),
                stage: .context,
                silent: silent
            )
            return
        }
        selectedBandDisplayID = context.menuBarDisplayID
        let refusal = controller.present(geometry: geometry, context: context)
        if let refusal {
            recordPresent(
                trigger: trigger,
                stage: refusal.stage,
                outcome: .unavailable,
                code: refusal.code
            )
            if controller.hasPanel {
                controller.model.setMessage(refusal.message)
            } else if !silent {
                onUnavailable(refusal.message)
            }
        } else {
            recordPresent(
                trigger: trigger,
                stage: .opened,
                outcome: .opened,
                code: nil
            )
        }
    }

    /// Restored automatic entry: an ordinary expansion by hover, arrow click or
    /// the fold shortcut may bring the shelf up. Every other reason is refused
    /// with a stable code so diagnostics can distinguish "not supposed to open"
    /// from "broken".
    func presentAfterExpansion(reason: String) {
        let decision = FoldedPanelAutoPresentation.decide(
            reason: reason,
            panelEnabled: settings.panelEnabled,
            engineAvailable: statusItems.engine.isAvailable,
            safeMode: isSafeMode(),
            pendingRestoration: hasPendingRestoration,
            menuOpen: MenuBarProbe.hasOpenMenu(),
            alreadyVisible: controller.canRevealShelf,
            surfaceHoldPending: controller.hasSurfaceHold
        )
        switch decision {
        case .present(let trigger):
            present(trigger: trigger, silent: true)
        case .reveal:
            guard let trigger = FoldedPanelAutoPresentation.trigger(for: reason) else { return }
            present(trigger: trigger, silent: true)
        case .suppress(let code):
            var details = FoldedPanelDiagnostics.eventDetails(
                reason: code,
                stage: "auto",
                displayID: selectedDisplayID,
                menuBarDisplayID: selectedBandDisplayID
            )
            details["trigger"] = .string(reason)
            eventLog.log("panel_auto_suppressed", details)
        }
    }

    func close(reason: String) {
        controller.close(reason: reason)
    }

    func showStatusMessage(_ message: String) {
        controller.model.setMessage(message)
    }

    func setDisplayEnabled(_ enabled: Bool) {
        controller.setDisplayEnabled(enabled)
    }

    /// The independent synthetic right-click setting changed. Turning it off
    /// only hides the explicit permission entry; it never sends or requests.
    func setSyntheticRightClickEnabled(_ enabled: Bool) {
        controller.setSyntheticRightClickEnabled(enabled)
    }

    func restoreFold() {
        controller.restoreFold()
    }

    /// Clear condition (b) passthrough: the app's fold actually reached the
    /// engine, so an explicit user fold is confirmed.
    func userFoldDidApply(reason: String) {
        controller.userFoldDidApply(reason: reason)
    }

    /// Clear condition (c) passthrough: the user explicitly states the native
    /// surface is closed. The arrow menu and the shelf footer share exactly
    /// this entry, so neither can fold or resend.
    func declareNativeSurfaceClosed() {
        controller.declareNativeSurfaceClosed()
    }

    // MARK: - Control surface (CLI)

    /// Read-only item list for the open shelf. When the panel is closed the
    /// caller gets a stable refusal instead of an empty list.
    func controlItemsJSON() -> Result<JSONValue, ControlError> {
        guard controller.hasPanel else {
            return .failure(ControlError(
                code: "panelNotOpen",
                message: L10n.t(
                    "面板未打开；先运行 barfold panel present。",
                    "The panel is not open; run barfold panel present first."
                )
            ))
        }
        return controller.controlItemsResult()
    }

    func controlHoldJSON() -> JSONValue {
        controller.controlHoldJSON(panelOpen: controller.hasPanel)
    }

    /// Starts one activation through the production `activate` path. An
    /// immediate refusal is returned here; otherwise `started` names the
    /// request id the client polls with `panel.action`.
    func controlActivate(
        itemID: String,
        intent: FoldedPanelActionIntent,
        requestID: String
    ) -> Result<JSONValue, ControlError> {
        guard controller.hasPanel else {
            return .failure(ControlError(
                code: "panelNotOpen",
                message: L10n.t(
                    "面板未打开；先运行 barfold panel present 并完成读取。",
                    "The panel is not open; run barfold panel present and finish a read first."
                )
            ))
        }
        let outcome = controller.controlActivate(
            itemID: itemID,
            intent: intent,
            requestID: requestID
        )
        if let outcome {
            switch outcome {
            case .refused(let code, let message):
                return .failure(ControlError(code: code, message: message))
            case .completed:
                // The send is asynchronous in production; this branch keeps a
                // synchronous completion honest if one ever occurs.
                return .success(.object([
                    "started": .bool(false),
                    "id": .string(requestID),
                    "itemID": .string(itemID),
                    "intent": .string(intent.controlName),
                    "result": FoldedPanelControlReport.resultJSON(outcome),
                ]))
            }
        }
        return .success(.object([
            "started": .bool(true),
            "id": .string(requestID),
            "itemID": .string(itemID),
            "intent": .string(intent.controlName),
        ]))
    }

    func controlActionJSON(requestID: String?) -> JSONValue {
        controller.controlActionStatusJSON(requestID: requestID)
    }

    func diagnosticJSON() -> JSONValue {
        // Report the current truth: a target that provably exited must not keep
        // doctor showing a stale pending hold.
        controller.refreshSurfaceHold()
        var object: [String: JSONValue] = [
            "enabled": .bool(settings.panelEnabled),
            "syntheticRightClickEnabled": .bool(settings.panelSyntheticRightClickEnabled),
            "axTrusted": .bool(AXIsProcessTrusted()),
            "eventSynthesisTrusted": controller.eventSynthesisDiagnostic(
                enabled: settings.panelSyntheticRightClickEnabled
            ),
            "notchScreenCount": .number(Double(notchScreenCount)),
            "bandCount": .number(Double(currentBands().count)),
            "trigger": source.map { .string($0.rawValue) } ?? .null,
            "screenSelection": screenSelection.map(JSONValue.string) ?? .null,
            "displayID": selectedDisplayID.map { .number(Double($0)) } ?? .null,
            "menuBarDisplayID": selectedBandDisplayID.map { .number(Double($0)) } ?? .null,
            "sameDisplay": .bool(
                selectedDisplayID != nil && selectedBandDisplayID == selectedDisplayID
            ),
            "holdingExpansion": .bool(controller.isHoldingExpansion),
            "pendingRestoration": .bool(controller.hasPendingRestoration),
            "surfaceHold": .string(controller.hasSurfaceHold ? "pendingUnproven" : "none"),
            "windowVisible": .bool(controller.isWindowVisible),
            "lastPresent": lastPresent?.json() ?? .null,
            "lastCloseReason": lastCloseReason.map { .string($0) } ?? .null,
            "surfaceObservation": .string(controller.surfaceObservationDiagnostic),
            "synthetic": .string(controller.lastSyntheticDiagnostic ?? "none"),
            "lastLoad": controller.lastReadDiagnosticsJSON ?? .null,
        ]
        if source != nil {
            object["last"] = .object([
                "outcome": .string(controller.diagnosticOutcome),
                "itemCount": .number(Double(controller.model.items.count)),
                "axTrusted": .bool(AXIsProcessTrusted()),
            ])
        }
        return .object(object)
    }

    private var selectedScreen: NSScreen? {
        guard let selectedDisplayID else { return nil }
        return NSScreen.screens.first { $0.barFoldDisplayID == selectedDisplayID }
    }

    private var notchScreenCount: Int {
        NSScreen.screens.filter { NotchScreenReader.metrics(for: $0) != nil }.count
    }

    private func chooseScreen(
        trigger: FoldedPanelTrigger,
        origin: CGPoint?
    ) -> (NSScreen, String, CGDirectDisplayID)? {
        let candidates = NSScreen.screens.filter { NotchScreenReader.metrics(for: $0) != nil }
        guard !candidates.isEmpty else { return nil }
        let pointer = origin ?? NSEvent.mouseLocation
        let pointerIndex = candidates.firstIndex { $0.frame.contains(pointer) }
        let arrowIndex = statusItems.toggleFrame.flatMap { arrow in
            candidates.firstIndex { $0.frame.contains(arrow) }
        }
        let primaryIndex = candidates.firstIndex { $0.barFoldDisplayID == CGMainDisplayID() }
        let selection = FoldedPanelScreenSelection.choose(
            trigger: trigger,
            candidates: FoldedPanelScreenCandidates(
                notchCount: candidates.count,
                pointerIndex: pointerIndex,
                arrowIndex: arrowIndex,
                primaryIndex: primaryIndex
            )
        )
        switch selection {
        case .menuOrigin(let index): return (candidates[index], "menuOrigin", candidates[index].barFoldDisplayID ?? 0)
        case .arrow(let index): return (candidates[index], "arrow", candidates[index].barFoldDisplayID ?? 0)
        case .primary(let index): return (candidates[index], "primary", candidates[index].barFoldDisplayID ?? 0)
        case .unique(let index): return (candidates[index], "unique", candidates[index].barFoldDisplayID ?? 0)
        case .none: return nil
        }
    }

    private func currentContext() -> FoldedPanelRequest? {
        guard let screen = selectedScreen,
              let metrics = NotchScreenReader.metrics(for: screen),
              let arrow = statusItems.toggleFrame,
              let primary = ScreenMapping.primaryScreen,
              let selectedDisplayID
        else { return nil }
        let primaryTop = primary.frame.maxY
        let bands = Self.menuBarBands(primaryTop: primaryTop)
        // The shelf display must still have a known band; otherwise the
        // geometry is from a stale screen list and must fail closed.
        guard bands.contains(where: { $0.displayID == selectedDisplayID }) else {
            return nil
        }
        func ax(_ frame: NSRect) -> CGRect {
            NotchPanelTargetGeometry.axFrame(fromAppKit: frame, primaryTop: primaryTop)
        }
        let screens = NSScreen.screens.sorted {
            ($0.barFoldDisplayID ?? 0) < ($1.barFoldDisplayID ?? 0)
        }
        return FoldedPanelRequest(
            screens: screens.map { Self.rect(ax($0.frame)) },
            bands: bands,
            screen: Self.rect(ax(screen.frame)),
            screenName: screen.localizedName,
            selectedDisplayID: selectedDisplayID,
            notch: ax(NotchScreenReader.notchRect(metrics)),
            arrow: ax(arrow),
            separator: statusItems.separatorFrame.map(ax),
            collapsed: statusItems.isCollapsed
        )
    }

    private func currentBands() -> [MenuBarBand] {
        let primaryTop = ScreenMapping.primaryScreen?.frame.maxY ?? 0
        return Self.menuBarBands(primaryTop: primaryTop)
    }

    /// One first-class band per display, in global AX coordinates. The notch
    /// display and the band that owns the separator may be different screens.
    private static func menuBarBands(primaryTop: CGFloat) -> [MenuBarBand] {
        let thickness = Double(NSStatusBar.system.thickness)
        return NSScreen.screens.compactMap { screen in
            guard let displayID = screen.barFoldDisplayID else { return nil }
            let descriptor = screen.barFoldDescriptor
            let band = MenuBarGeometry.menuBarBand(
                for: descriptor,
                systemThickness: thickness
            )
            let bandAX = NotchPanelTargetGeometry.axFrame(
                fromAppKit: NSRect(x: band.x, y: band.y, width: band.width, height: band.height),
                primaryTop: primaryTop
            )
            let screenAX = NotchPanelTargetGeometry.axFrame(
                fromAppKit: screen.frame,
                primaryTop: primaryTop
            )
            let notchAX = NotchScreenReader.metrics(for: screen).map { metrics in
                NotchPanelTargetGeometry.axFrame(
                    fromAppKit: NotchScreenReader.notchRect(metrics),
                    primaryTop: primaryTop
                )
            }
            return MenuBarBand(
                displayID: displayID,
                displayName: screen.localizedName,
                displayRect: Self.rect(screenAX),
                bandRect: Self.rect(bandAX),
                notchRect: notchAX.map(Self.rect)
            )
        }
    }

    private static func geometry(_ screen: NSScreen) -> NotchPanelGeometry? {
        guard let metrics = NotchScreenReader.metrics(for: screen) else { return nil }
        return NotchPanelGeometry(
            metrics: metrics,
            notchRect: NotchScreenReader.notchRect(metrics),
            screenFrame: screen.frame,
            usableFrame: screen.visibleFrame,
            availableContentSize: NotchScreenReader.availableContentSize(for: metrics, on: screen)
        )
    }

    private static func rect(_ frame: CGRect) -> Rect {
        Rect(x: frame.minX, y: frame.minY, width: frame.width, height: frame.height)
    }

    // MARK: - Diagnostics

    private func attemptDetails(
        trigger: FoldedPanelTrigger,
        outcome: String,
        code: String?
    ) -> [String: JSONValue] {
        var details = FoldedPanelDiagnostics.eventDetails(
            reason: trigger.rawValue,
            stage: "attempt",
            displayID: selectedDisplayID,
            menuBarDisplayID: selectedBandDisplayID
        )
        details["outcome"] = .string(outcome)
        details["collapsed"] = .bool(statusItems.isCollapsed)
        details["axTrusted"] = .bool(AXIsProcessTrusted())
        details["bandCount"] = .number(Double(currentBands().count))
        if let code { details["code"] = .string(code) }
        return details
    }

    /// Records one present attempt and its attempt event. Outcome raw values are
    /// the stable event strings (`opened`, `revealed`, `unavailable`).
    ///
    /// `includesPanelSize` is false only for the pre-open `panelDisabled`
    /// record: that record never carried a window size, and a disabled panel
    /// must not inherit one from a stale/other window.
    private func recordPresent(
        trigger: FoldedPanelTrigger,
        stage: FoldedPanelPresentStage,
        outcome: FoldedPanelPresentOutcome,
        code: String?,
        includesPanelSize: Bool = true
    ) {
        let panelSize = includesPanelSize ? controller.panelSize : nil
        lastPresent = FoldedPanelPresentRecord(
            stage: stage,
            outcome: outcome,
            code: code,
            displayID: selectedDisplayID,
            panelWidth: panelSize.map { Double($0.width) },
            panelHeight: panelSize.map { Double($0.height) }
        )
        eventLog.log(FoldedPanelDiagnostics.attemptEvent, attemptDetails(
            trigger: trigger,
            outcome: outcome.rawValue,
            code: code
        ))
    }

    private func reportPresentUnavailable(
        trigger: FoldedPanelTrigger,
        code: String,
        message: String,
        stage: FoldedPanelPresentStage,
        silent: Bool
    ) {
        recordPresent(
            trigger: trigger,
            stage: stage,
            outcome: .unavailable,
            code: code
        )
        if !silent {
            onUnavailable(message)
        }
    }

    private func logWindowEvent(event: String, reason: String, size: CGSize?) {
        if event == FoldedPanelDiagnostics.windowClosedEvent {
            lastCloseReason = reason
        }
        eventLog.log(event, FoldedPanelDiagnostics.windowDetails(
            trigger: source?.rawValue ?? "none",
            reason: reason,
            displayID: selectedDisplayID,
            sameDisplay: selectedDisplayID != nil && selectedBandDisplayID == selectedDisplayID,
            bandCount: currentBands().count,
            collapsed: statusItems.isCollapsed,
            panelWidth: size.map { Double($0.width) },
            panelHeight: size.map { Double($0.height) }
        ))
    }

    private func logPanelEvent(event: String, code: String, stage: String) {
        eventLog.log(event, FoldedPanelDiagnostics.eventDetails(
            reason: code,
            stage: stage,
            displayID: selectedDisplayID,
            menuBarDisplayID: selectedBandDisplayID
        ))
    }
}
