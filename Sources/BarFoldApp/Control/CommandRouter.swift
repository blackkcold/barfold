import AppKit
import BarFoldProtocol

@MainActor
final class CommandRouter {
    private let settings: SettingsStore
    private let statusItems: StatusItemController
    private let probe: ProbeService
    private let eventLog: EventLog
    private let capability: CapabilityReport
    private let startedAt: Date
    private let version: String
    private let testMode: Bool
    private let itemCatalog = MenuBarItemCatalog()
    private let layoutStore = MenuBarLayoutStore()
    private lazy var mover = MenuBarItemMover(catalog: itemCatalog)
    private var moveJob: MenuBarMoveJob?
    private var undoStack = MenuBarUndoStack()
    private var newItemDetector = MenuBarNewItemDetector()
    /// Ids seen once and waiting for the confirmation scan.
    private var newItemCandidateCounts: [String: Int] = [:]
    /// New visible-group icons awaiting an explicit move or dismissal.
    private var pendingNewItemIDs: Set<String> = []
    private var dismissedNewItemIDs: Set<String> = []
    private var newItemTitlesByID: [String: String] = [:]
    private var newItemXByID: [String: Double] = [:]
    private var newItemAnchorID: String?
    private var newItemScanInFlight = false

    var currentMoveJob: MenuBarMoveJob? { moveJob }
    var canUndoItems: Bool { undoStack.canUndo }
    var itemsTrusted: Bool { AXIsProcessTrusted() }

    var pendingNewItemCount: Int { pendingNewItemIDs.count }
    var pendingNewItemTitles: [String] {
        pendingNewItemIDs
            .sorted {
                let left = newItemXByID[$0] ?? 0
                let right = newItemXByID[$1] ?? 0
                return left == right ? $0 < $1 : left < right
            }
            .map { newItemTitlesByID[$0] ?? $0 }
    }

    /// Injected by AppDelegate. Moves are refused while safe mode is active.
    var isSafeMode: () -> Bool = { false }
    /// Injected by MenuController. A still-tracked menu must never overlap a drag.
    var isMenuOpen: () -> Bool = { false }

    var onSetCollapsed: ((Bool, String) -> FoldRequestResult)?
    var onToggle: ((String) -> FoldRequestResult)?
    var onQuit: (() -> Void)?
    var onHotkeyChanged: (() -> Void)?
    var onHoverSimulate: ((Int) -> Void)?
    /// Explicit shelf entry for the CLI. Returns the coordinator diagnostic
    /// snapshot (counts and stable codes only).
    var onPanelPresent: (() -> JSONValue?)?
    var onPanelClose: (() -> JSONValue?)?
    /// Read-only open-panel snapshot for `panel.items`.
    var onPanelItems: (() -> Result<JSONValue, ControlError>)?
    /// Starts one production-path activation; the request id identifies the
    /// result record the client polls with `panel.action`.
    var onPanelActivate: ((String, FoldedPanelActionIntent, String) -> Result<JSONValue, ControlError>)?
    var onPanelActionStatus: ((String?) -> JSONValue)?
    var onPanelHold: (() -> JSONValue)?
    var onOpenSettings: ((String?) -> Void)?
    var loginItemStatus: (() -> JSONValue)?
    var onLoginItemChange: ((Bool) -> Result<JSONValue, Error>)?
    var updateStatus: (() -> JSONValue)?
    var onUpdateCheck: (() -> JSONValue)?
    var onUpdateInstall: (() -> JSONValue)?

    init(
        settings: SettingsStore,
        statusItems: StatusItemController,
        probe: ProbeService,
        eventLog: EventLog,
        capability: CapabilityReport,
        startedAt: Date,
        version: String,
        testMode: Bool
    ) {
        self.settings = settings
        self.statusItems = statusItems
        self.probe = probe
        self.eventLog = eventLog
        self.capability = capability
        self.startedAt = startedAt
        self.version = version
        self.testMode = testMode
    }

    func handle(_ request: ControlRequest) -> ControlResponse {
        let start = Date()
        var response = route(request)
        response.durationMs = Date().timeIntervalSince(start) * 1000
        return response
    }

    /// Synchronous entry point for the in-app diagnostics UI.
    func selfTestData() -> JSONValue {
        selfTest(id: "ui", command: ControlCommand.selfTest).data ?? .null
    }

    private func route(_ request: ControlRequest) -> ControlResponse {
        let id = request.id
        let command = request.command

        switch command {
        case ControlCommand.ping:
            return success(id, command, .object([
                "pong": .bool(true),
                "protocol": .number(Double(ControlProtocol.version)),
                "pid": .number(Double(getpid())),
            ]))

        case ControlCommand.status:
            return success(id, command, probe.statusData())

        case ControlCommand.collapse:
            guard statusItems.engine.isAvailable else {
                return failure(id, command, ControlErrorCode.engineUnavailable, capability.detail)
            }
            return foldResponse(
                id,
                command,
                onSetCollapsed?(true, "cli") ?? .failed
            )

        case ControlCommand.expand:
            guard statusItems.engine.isAvailable else {
                return failure(id, command, ControlErrorCode.engineUnavailable, capability.detail)
            }
            return foldResponse(
                id,
                command,
                onSetCollapsed?(false, "cli") ?? .failed
            )

        case ControlCommand.toggle:
            guard statusItems.engine.isAvailable else {
                return failure(id, command, ControlErrorCode.engineUnavailable, capability.detail)
            }
            return foldResponse(
                id,
                command,
                onToggle?("cli") ?? .failed
            )

        case ControlCommand.probe:
            return success(id, command, probe.probeData())

        case ControlCommand.hoverSimulate:
            guard let onHoverSimulate else {
                return failure(id, command, ControlErrorCode.unsupported, "Hover simulation is unavailable")
            }
            let duration = max(0, min(5000, request.arguments?["durationMs"]?.intValue ?? 400))
            onHoverSimulate(duration)
            return success(id, command, probe.statusData())

        case ControlCommand.panelPresent:
            guard let onPanelPresent else {
                return failure(id, command, ControlErrorCode.unsupported, "Panel is unavailable")
            }
            return success(id, command, onPanelPresent() ?? .object([:]))

        case ControlCommand.panelClose:
            guard let onPanelClose else {
                return failure(id, command, ControlErrorCode.unsupported, "Panel is unavailable")
            }
            return success(id, command, onPanelClose() ?? .object([:]))

        case ControlCommand.panelItems:
            guard let onPanelItems else {
                return failure(id, command, ControlErrorCode.unsupported, "Panel is unavailable")
            }
            switch onPanelItems() {
            case .success(let data):
                return success(id, command, data)
            case .failure(let error):
                return failure(id, command, error.code, error.message)
            }

        case ControlCommand.panelActivate:
            guard let onPanelActivate else {
                return failure(id, command, ControlErrorCode.unsupported, "Panel is unavailable")
            }
            let arguments = request.arguments?.objectValue
            guard let itemID = arguments?["item"]?.stringValue, !itemID.isEmpty else {
                return failure(
                    id, command,
                    ControlErrorCode.invalidArgument,
                    "panel.activate needs an item id from panel.items"
                )
            }
            let rawIntent = arguments?["intent"]?.stringValue
                ?? FoldedPanelControlIntent.press.rawValue
            guard let intent = FoldedPanelControlIntent(rawValue: rawIntent)?.actionIntent else {
                return failure(
                    id, command,
                    ControlErrorCode.invalidArgument,
                    "panel.activate intent must be press or showMenu"
                )
            }
            switch onPanelActivate(itemID, intent, id) {
            case .success(let data):
                return success(id, command, data)
            case .failure(let error):
                return failure(id, command, error.code, error.message)
            }

        case ControlCommand.panelAction:
            guard let onPanelActionStatus else {
                return failure(id, command, ControlErrorCode.unsupported, "Panel is unavailable")
            }
            return success(id, command, onPanelActionStatus(request.arguments?["id"]?.stringValue))

        case ControlCommand.panelHold:
            guard let onPanelHold else {
                return failure(id, command, ControlErrorCode.unsupported, "Panel is unavailable")
            }
            return success(id, command, onPanelHold())

        case ControlCommand.settingsGet:
            return success(id, command, settings.snapshot)

        case ControlCommand.settingsSet:
            guard let patch = settingsPatch(from: request.arguments) else {
                return failure(id, command, ControlErrorCode.invalidArgument, "settings.set needs a patch object")
            }
            do {
                let changed = try settings.apply(patch: patch)
                if changed.contains("hotkey") { onHotkeyChanged?() }
                return success(id, command, .object([
                    "changed": .array(changed.map { .string($0) }),
                    "settings": settings.snapshot,
                ]))
            } catch {
                return failure(id, command, ControlErrorCode.invalidArgument, error.localizedDescription)
            }

        case ControlCommand.hotkeyGet:
            return success(id, command, hotkeyData())

        case ControlCommand.hotkeySet:
            guard let arguments = request.arguments?.objectValue,
                  let value = arguments["hotkey"] else {
                return failure(id, command, ControlErrorCode.invalidArgument, "hotkey.set needs a hotkey value")
            }
            do {
                _ = try settings.apply(patch: .object(["hotkey": value]))
                onHotkeyChanged?()
                return success(id, command, hotkeyData())
            } catch {
                return failure(id, command, ControlErrorCode.invalidArgument, error.localizedDescription)
            }

        case ControlCommand.engineList:
            return success(id, command, .object([
                "current": .string(capability.kind.rawValue),
                "available": .array([
                    .object(["name": .string(EngineKind.lengthSpacer.rawValue), "available": .bool(true)]),
                    .object(["name": .string(EngineKind.unsupported.rawValue), "available": .bool(true)]),
                ]),
                "override": .string(settings.engineOverride),
                "detail": .string(capability.detail),
            ]))

        case ControlCommand.engineSelect:
            guard let engine = request.arguments?["engine"]?.stringValue,
                  ["auto", "lengthSpacer", "unsupported"].contains(engine) else {
                return failure(id, command, ControlErrorCode.invalidArgument, "engine.select needs auto, lengthSpacer, or unsupported")
            }
            do {
                _ = try settings.apply(patch: .object(["engineOverride": .string(engine)]))
                return success(id, command, .object([
                    "selected": .string(engine),
                    "restartRequired": .bool(true),
                    "detail": .string("The engine is selected at launch; restart BarFold to apply this override."),
                ]))
            } catch {
                return failure(id, command, ControlErrorCode.invalidArgument, error.localizedDescription)
            }

        case ControlCommand.doctor:
            return success(id, command, probe.doctorData())

        case ControlCommand.loginItemStatus:
            if let loginItemStatus {
                return success(id, command, loginItemStatus())
            }
            return success(id, command, .object([
                "enabled": .bool(false),
                "backend": .string("not_configured"),
                "detail": .string("Login item wiring lands in the settings milestone."),
            ]))

        case ControlCommand.loginItemEnable, ControlCommand.loginItemDisable:
            let enable = command == ControlCommand.loginItemEnable
            guard let onLoginItemChange else {
                return failure(id, command, ControlErrorCode.unsupported, "Login item wiring lands in the settings milestone.")
            }
            switch onLoginItemChange(enable) {
            case .success(let data):
                return success(id, command, data)
            case .failure(let error):
                return failure(id, command, ControlErrorCode.internalError, error.localizedDescription)
            }

        case ControlCommand.updateStatus:
            if let updateStatus {
                return success(id, command, updateStatus())
            }
            return success(id, command, .object([
                "configured": .bool(false),
                "reason": .string("Sparkle is not configured in this build."),
            ]))

        case ControlCommand.updateCheck:
            if let onUpdateCheck {
                return success(id, command, onUpdateCheck())
            }
            return failure(id, command, ControlErrorCode.unsupported, "Sparkle is not configured in this build.")

        case ControlCommand.updateInstall:
            if let onUpdateInstall {
                return success(id, command, onUpdateInstall())
            }
            return failure(id, command, ControlErrorCode.unsupported, "Sparkle is not configured in this build.")

        case ControlCommand.selfTest:
            return selfTest(id: id, command: command)

        case ControlCommand.logsTail:
            let lines = max(1, min(500, request.arguments?["lines"]?.intValue ?? 50))
            return success(id, command, .object([
                "path": .string(BarFoldPaths.eventsURL.path),
                "lines": .array(eventLog.tail(lines).map { .string($0) }),
            ]))

        case ControlCommand.appQuit:
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                self?.onQuit?()
            }
            return success(id, command, .object(["quitting": .bool(true)]))

        case ControlCommand.appSettings:
            onOpenSettings?(request.arguments?["tab"]?.stringValue)
            return success(id, command, .object(["opened": .bool(true)]))

        case ControlCommand.permissionsStatus:
            return success(id, command, .object(itemCatalog.permissionStatus()))

        case ControlCommand.itemsList:
            guard AXIsProcessTrusted() else {
                return failure(
                    id, command,
                    ControlErrorCode.permissionDenied,
                    "菜单栏图标管理需要辅助功能权限；折叠、悬停、热键仍然零权限。"
                )
            }
            let scan = scanItems()
            return success(id, command, itemsData(scan))

        case ControlCommand.layoutGet:
            return success(id, command, layoutStore.json())

        case ControlCommand.layoutSnapshot:
            guard AXIsProcessTrusted() else {
                return failure(
                    id, command,
                    ControlErrorCode.permissionDenied,
                    "菜单栏图标管理需要辅助功能权限；折叠、悬停、热键仍然零权限。"
                )
            }
            let scan = scanItems()
            _ = layoutStore.snapshot(from: scan.items)
            return success(id, command, .object([
                "layout": layoutStore.json(),
                "managedCount": .number(Double(scan.items.filter(\.isManaged).count)),
                "systemCount": .number(Double(scan.items.filter { $0.kind == .system }.count)),
            ]))

        case ControlCommand.itemsMove:
            guard AXIsProcessTrusted() else {
                return failure(
                    id, command,
                    ControlErrorCode.permissionDenied,
                    "菜单栏图标管理需要辅助功能权限；折叠、悬停、热键仍然零权限。"
                )
            }
            guard let arguments = request.arguments?.objectValue,
                  let rawGroup = arguments["group"]?.stringValue,
                  let group = MenuBarItemGroup(rawValue: rawGroup) else {
                return failure(id, command, ControlErrorCode.invalidArgument, "items.move 需要 ids 与 group (visible|hidden)")
            }
            let ids = arguments["ids"]?.arrayValue?.compactMap(\.stringValue)
                ?? arguments["id"]?.stringValue.map { [$0] }
                ?? []
            guard !ids.isEmpty else {
                return failure(id, command, ControlErrorCode.invalidArgument, "items.move 需要至少一个 id")
            }
            let index = max(0, arguments["index"]?.intValue ?? 0)
            let before = arguments["before"]?.stringValue
            guard let job = startItemMove(ids: ids, group: group, before: before, index: index) else {
                return failure(id, command, ControlErrorCode.conflict, "已有移动任务在执行，或引擎不可用")
            }
            return success(id, command, .object([
                "job": job.json(),
                "started": .bool(true),
            ]))

        case ControlCommand.itemsUndo:
            guard AXIsProcessTrusted() else {
                return failure(id, command, ControlErrorCode.permissionDenied,
                               "菜单栏图标管理需要辅助功能权限。")
            }
            guard let job = undoItems() else {
                return failure(id, command, ControlErrorCode.unsupported, "没有可撤销的操作")
            }
            return success(id, command, .object([
                "job": job.json(),
                "started": .bool(true),
            ]))

        case ControlCommand.itemsJob:
            guard let job = moveJob else {
                return success(id, command, .object(["job": .null, "running": .bool(false)]))
            }
            if let wanted = request.arguments?["id"]?.stringValue, wanted != job.id {
                return failure(id, command, ControlErrorCode.invalidArgument, "未知任务：\(wanted)")
            }
            return success(id, command, .object([
                "job": job.json(),
                "running": .bool(job.isRunning),
            ]))

        default:
            return failure(id, command, ControlErrorCode.usage, "Unknown command: \(command)")
        }
    }

    // MARK: - Helpers

    private func success(_ id: String, _ command: String, _ data: JSONValue? = nil) -> ControlResponse {
        .success(id: id, command: command, data: data)
    }

    private func failure(_ id: String, _ command: String, _ code: String, _ message: String) -> ControlResponse {
        .failure(id: id, command: command, code: code, message: message)
    }

    private func foldResponse(
        _ id: String,
        _ command: String,
        _ result: FoldRequestResult
    ) -> ControlResponse {
        switch result {
        case .applied:
            return success(id, command, probe.statusData())
        case .blockedByPendingAction:
            return failure(
                id,
                command,
                ControlErrorCode.conflict,
                L10n.t(
                    "图标动作正在处理，完成前不能折叠。",
                    "The icon action is still being processed; folding is unavailable until it finishes."
                )
            )
        case .engineUnavailable:
            return failure(id, command, ControlErrorCode.engineUnavailable, capability.detail)
        case .failed:
            return failure(
                id,
                command,
                ControlErrorCode.internalError,
                L10n.t("折叠/展开操作失败", "The fold/expand operation failed")
            )
        }
    }

    private func settingsPatch(from arguments: JSONValue?) -> JSONValue? {
        guard let object = arguments?.objectValue else { return nil }
        if let patch = object["patch"] { return patch }
        return .object(object)
    }

    private func hotkeyData() -> JSONValue {
        .object([
            "hotkey": settings.hotkey.map { .string($0.displayString) } ?? .null,
            "keyCode": settings.hotkey.map { .number(Double($0.keyCode)) } ?? .null,
            "modifiers": settings.hotkey.map { .number(Double($0.modifiers)) } ?? .null,
        ])
    }

    // MARK: - Menu bar items

    /// Single entry point for every move: the CLI command and the settings page
    /// both call this, so undo snapshots and job coordination cannot diverge.
    @discardableResult
    func startItemMove(
        ids: [String],
        group: MenuBarItemGroup,
        before: String?,
        index: Int,
        steps: [MenuBarBatchStep]? = nil,
        menuInitiated: Bool = false
    ) -> MenuBarMoveJob? {
        if let running = moveJob, running.isRunning { return nil }
        guard statusItems.engine.isAvailable else { return nil }
        guard !isSafeMode() else {
            eventLog.log("item_move_refused", ["reason": .string("safe_mode")])
            return nil
        }
        guard NSEvent.pressedMouseButtons == 0 else {
            eventLog.log("item_move_refused", ["reason": .string("mouse_button_down")])
            return nil
        }
        // A menu action necessarily fires while its own menu is still tracking;
        // that is the one case allowed here, and startMove re-checks before the
        // drag actually begins.
        guard menuInitiated || !isMenuOpen() else {
            eventLog.log("item_move_refused", ["reason": .string("menu_open")])
            return nil
        }
        if steps == nil {
            undoStack.push(MenuBarUndoEntry(layout: layoutStore.layout, ids: ids))
        }
        let wasCollapsed = statusItems.isCollapsed
        let job = MenuBarMoveJob(ids: ids, group: group, index: index, before: before, steps: steps)
        moveJob = job
        _ = onSetCollapsed?(false, "items.move")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.startMove(job: job, wasCollapsed: wasCollapsed)
        }
        return job
    }

    /// Replays the previous layout for the items the last operation touched.
    @discardableResult
    func undoItems() -> MenuBarMoveJob? {
        guard let entry = undoStack.pop() else { return nil }
        let steps = MenuBarUndoPlanner.plan(entry: entry)
        guard !steps.isEmpty else { return nil }
        let group = steps.last?.group ?? .hidden
        guard let job = startItemMove(ids: entry.ids, group: group, before: nil, index: 0, steps: steps) else {
            // Refused (safe mode, pointer down, menu open): keep the undo entry so
            // the user can retry instead of silently losing it.
            undoStack.push(entry)
            return nil
        }
        return job
    }

    /// Loads the item list off the main thread. The first accessibility call to
    /// each app costs tens of milliseconds, so this never runs on the UI thread.
    func refreshItems(
        _ completion: @escaping ([MenuBarItemSnapshot], MenuBarCapacity) -> Void
    ) {
        let arrowMinX = statusItems.toggleFrame.map { Double($0.minX) }
        let arrowWidth = statusItems.toggleFrame.map { Double($0.width) } ?? 26
        let screens = ScreenMapping.descriptors
        let catalog = itemCatalog
        let store = layoutStore
        Task.detached(priority: .userInitiated) {
            let scan = catalog.scan(
                arrowMinX: arrowMinX,
                collapsed: false,
                screens: screens.map(\.frame)
            )
            let barWidth = Self.menuBarWidth(arrowMinX: arrowMinX, screens: screens)
            let capacity = MenuBarCapacityCalculator.evaluate(
                items: scan.items,
                arrowWidth: arrowWidth,
                menuBarWidth: barWidth
            )
            await MainActor.run {
                let managed = scan.items.filter(\.isManaged).sorted { $0.x < $1.x }
                store.adopt(liveIDs: managed.map(\.id), observedGroups: Self.observedGroups(in: scan.items))
                let reported = MenuBarItemReport.apply(layout: store.layout, live: scan.items)
                completion(reported, capacity)
            }
        }
    }

    func openAccessibilitySettings() {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
        if let url { NSWorkspace.shared.open(url) }
    }

    /// Called when a new app launches. It only refreshes the non-blocking hint;
    /// no move is ever started from this path.
    func handleAppLaunched() {
        guard AXIsProcessTrusted() else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            self?.scanNewItems()
        }
        // A single scan can miss an extra while its app is still finishing launch,
        // so confirm once ~1.5 s later. Still no periodic polling.
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.0) { [weak self] in
            self?.scanNewItems()
        }
    }

    /// Seeds the detector at launch. Only establishes the baseline: icons that
    /// existed before BarFold started are never reported as new.
    func startNewItemWatcher() {
        guard AXIsProcessTrusted() else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
            self?.scanNewItems()
        }
    }

    /// Dismisses the current hint. The ids stay suppressed while the icons remain
    /// visible, so the same menu entry does not reappear on the next scan.
    func dismissPendingNewItems() {
        guard !pendingNewItemIDs.isEmpty else { return }
        let ids = pendingNewItemIDs
        dismissedNewItemIDs.formUnion(ids)
        pendingNewItemIDs.removeAll()
        newItemCandidateCounts.removeAll()
        eventLog.log("new_item_hint_dismissed", [
            "ids": .array(ids.sorted().map { .string($0) }),
        ])
    }

    /// The only path that moves new icons. The caller is a menu action or an
    /// explicit API call; nothing schedules this automatically.
    @discardableResult
    func movePendingNewItems(menuInitiated: Bool = false) -> MenuBarMoveJob? {
        let ids = pendingNewItemIDs
            .sorted {
                let left = newItemXByID[$0] ?? 0
                let right = newItemXByID[$1] ?? 0
                return left == right ? $0 < $1 : left < right
            }
        guard !ids.isEmpty else { return nil }
        guard let job = startItemMove(
            ids: ids,
            group: .hidden,
            before: newItemAnchorID,
            index: 0,
            menuInitiated: menuInitiated
        ) else { return nil }
        eventLog.log("new_item_move_started", [
            "ids": .array(ids.map { .string($0) }),
        ])
        return job
    }

    private func consumePendingNewItems(_ ids: [String]) {
        let finished = Set(ids)
        guard !pendingNewItemIDs.isDisjoint(with: finished) else { return }
        pendingNewItemIDs.subtract(finished)
        newItemCandidateCounts = newItemCandidateCounts.filter { !finished.contains($0.key) }
    }

    private func scanNewItems() {
        guard AXIsProcessTrusted() else { return }
        guard !newItemScanInFlight else { return }
        guard let arrowFrame = statusItems.toggleFrame else { return }
        newItemScanInFlight = true
        let arrowMinX = Double(arrowFrame.minX)
        let screens = ScreenMapping.descriptors.map(\.frame)
        let catalog = itemCatalog
        Task.detached(priority: .utility) {
            let scan = catalog.scan(arrowMinX: arrowMinX, collapsed: false, screens: screens)
            await MainActor.run { [weak self] in
                self?.ingestNewItemScan(scan)
            }
        }
    }

    private func ingestNewItemScan(_ scan: MenuBarCatalogScan) {
        newItemScanInFlight = false
        guard scan.axTrusted, let arrowRelativeX = scan.arrowMinX else { return }
        let managed = scan.items.filter(\.isManaged)
        let liveManagedIDs = Set(managed.map(\.id))

        func observedGroup(_ item: MenuBarItemSnapshot) -> MenuBarItemGroup {
            item.observedGroup
                ?? MenuBarItemIdentity.classify(x: item.x, arrowMinX: arrowRelativeX)
        }

        // Only the currently visible group can be "newly installed and not yet
        // hidden"; hidden-group items are already where BarFold keeps them.
        let visibleManaged = managed.filter { observedGroup($0) == .visible }
        let visibleIDs = Set(visibleManaged.map(\.id))
        newItemTitlesByID = Dictionary(
            visibleManaged.map { ($0.id, $0.displayName) },
            uniquingKeysWith: { first, _ in first }
        )
        newItemXByID = Dictionary(
            visibleManaged.map { ($0.id, $0.x) },
            uniquingKeysWith: { first, _ in first }
        )
        newItemAnchorID = managed
            .filter { observedGroup($0) == .hidden }
            .sorted { $0.x < $1.x }
            .first?.id

        let fresh = newItemDetector.observe(managed)
        let freshVisibleIDs = Set(fresh.map(\.id).filter { visibleIDs.contains($0) })

        dismissedNewItemIDs.formIntersection(visibleIDs)
        pendingNewItemIDs.formIntersection(visibleIDs)
        let hadPending = pendingNewItemIDs

        for id in Array(newItemCandidateCounts.keys) {
            guard liveManagedIDs.contains(id), visibleIDs.contains(id),
                  !pendingNewItemIDs.contains(id) else {
                newItemCandidateCounts[id] = nil
                continue
            }
            // The appearance scan already counted this id once.
            if freshVisibleIDs.contains(id) { continue }
            let count = (newItemCandidateCounts[id] ?? 0) + 1
            if count >= 2, !dismissedNewItemIDs.contains(id) {
                pendingNewItemIDs.insert(id)
                newItemCandidateCounts[id] = nil
            } else {
                newItemCandidateCounts[id] = count
            }
        }

        for id in freshVisibleIDs where !dismissedNewItemIDs.contains(id) {
            newItemCandidateCounts[id] = max(newItemCandidateCounts[id] ?? 0, 1)
        }

        if pendingNewItemIDs != hadPending, !pendingNewItemIDs.isEmpty {
            eventLog.log("new_item_hint", [
                "count": .number(Double(pendingNewItemIDs.count)),
                "ids": .array(pendingNewItemIDs.sorted().map { .string($0) }),
            ])
        }
    }

    private nonisolated static func observedGroups(in items: [MenuBarItemSnapshot]) -> [String: MenuBarItemGroup] {
        var result: [String: MenuBarItemGroup] = [:]
        for item in items where item.isManaged {
            if let group = item.observedGroup { result[item.id] = group }
        }
        return result
    }

    private func observedGroups(in items: [MenuBarItemSnapshot]) -> [String: MenuBarItemGroup] {
        Self.observedGroups(in: items)
    }

    private nonisolated static func menuBarWidth(arrowMinX: Double?, screens: [ScreenDescriptor]) -> Double {
        if let arrowMinX,
           let host = screens.first(where: { arrowMinX >= $0.frame.x && arrowMinX <= $0.frame.x + $0.frame.width }) {
            return host.frame.width
        }
        return screens.map(\.frame.width).max() ?? 1920
    }

    private func startMove(job: MenuBarMoveJob, wasCollapsed: Bool) {
        guard !isSafeMode() else {
            job.fail(code: ControlErrorCode.conflict, message: "安全模式已开启，未执行移动")
            restoreCollapse(wasCollapsed)
            return
        }
        guard NSEvent.pressedMouseButtons == 0 else {
            job.fail(code: ControlErrorCode.conflict, message: "鼠标键仍按下，未执行移动")
            restoreCollapse(wasCollapsed)
            return
        }
        guard !isMenuOpen() else {
            job.fail(code: ControlErrorCode.conflict, message: "菜单仍打开，未执行移动")
            restoreCollapse(wasCollapsed)
            return
        }
        guard let arrowFrame = statusItems.toggleFrame else {
            job.fail(code: ControlErrorCode.engineUnavailable, message: "菜单栏几何不可用")
            return
        }
        // The drag is about to run, so the hint has done its job. If a later
        // verification fails the move reports it; the hint does not need to stay.
        consumePendingNewItems(job.ids)
        let arrow = cgRect(arrowFrame)
        // The separator window normally exists; fall back to the arrow's left
        // edge if AppKit has not laid it out yet.
        let separator = statusItems.separatorFrame.map(cgRect)
            ?? Rect(x: arrow.x - 8, y: arrow.y, width: 2, height: arrow.height)
        let screens = ScreenMapping.descriptors.map(\.frame)
        let mover = self.mover
        let catalog = self.itemCatalog
        let requestedIDs = job.ids
        let group = job.group
        let index = job.requestedIndex
        let before = job.requestedBefore
        let router = self
        job.update("扫描菜单栏")
        Task.detached(priority: .userInitiated) {
            do {
                let scan = catalog.scan(arrowMinX: arrow.x, collapsed: false, screens: screens)
                if let preset = job.presetSteps {
                    for step in preset {
                        let stepIndex = step.before == nil
                            ? (step.index ?? (step.group == .visible ? 0 : Int.max))
                            : 0
                        let result = try mover.move(
                            id: step.id,
                            to: step.group,
                            before: step.before,
                            index: stepIndex,
                            arrow: arrow,
                            separator: separator,
                            screens: screens
                        )
                        await MainActor.run {
                            job.advance(result)
                            router.layoutStore.apply(result: result)
                        }
                    }
                    await MainActor.run {
                        router.succeedAndRestore(job, wasCollapsed: wasCollapsed)
                    }
                    return
                }

                // Re-check against the live scan: never drag an item that already
                // reached the target side (or disappeared) since the click.
                let liveByID = Dictionary(
                    scan.items.map { ($0.id, $0) },
                    uniquingKeysWith: { first, _ in first }
                )
                let boundary = scan.arrowMinX ?? arrow.x
                let ids = requestedIDs.filter { id in
                    guard let item = liveByID[id], item.isManaged else { return false }
                    let observed = item.observedGroup
                        ?? MenuBarItemIdentity.classify(x: item.x, arrowMinX: boundary)
                    return observed != group
                }
                if ids.isEmpty {
                    await MainActor.run {
                        job.fail(
                            code: ControlErrorCode.invalidArgument,
                            message: group == .hidden
                                ? "这些图标已不在未隐藏区域，未执行移动"
                                : "这些图标已不在隐藏区域，未执行移动"
                        )
                        router.restoreCollapse(wasCollapsed)
                    }
                    return
                }

                let anchor: String? = {
                    if let before { return before }
                    let peers = scan.items
                        .filter { $0.isManaged && !ids.contains($0.id) }
                        .filter { item in
                            (item.observedGroup
                                ?? MenuBarItemIdentity.classify(x: item.x, arrowMinX: arrow.x)) == group
                        }
                        .sorted { $0.x < $1.x }
                    return index < peers.count ? peers[index].id : nil
                }()
                let steps = MenuBarBatchPlanner.plan(ids: ids, group: group, before: anchor, live: scan.items)
                await MainActor.run { job.setSteps(steps) }
                if steps.isEmpty {
                    await MainActor.run {
                        router.succeedAndRestore(job, wasCollapsed: wasCollapsed)
                    }
                    return
                }
                for step in steps {
                    let result = try mover.move(
                        id: step.id,
                        to: group,
                        before: step.before,
                        index: index,
                        arrow: arrow,
                        separator: separator,
                        screens: screens
                    )
                    await MainActor.run {
                        job.advance(result)
                        router.layoutStore.apply(result: result)
                    }
                }
                await MainActor.run {
                    router.succeedAndRestore(job, wasCollapsed: wasCollapsed)
                }
            } catch {
                let code: String
                switch error as? MenuBarMoveError {
                case .permissionDenied:
                    code = ControlErrorCode.permissionDenied
                case .inputBusy:
                    code = ControlErrorCode.conflict
                case .itemMissing, .itemNotMovable, .itemOffScreen:
                    code = ControlErrorCode.invalidArgument
                case .verificationFailed, .none:
                    code = "move_failed"
                }
                await MainActor.run {
                    job.fail(code: code, message: error.localizedDescription)
                    router.restoreCollapse(wasCollapsed)
                }
            }
        }
    }

    @discardableResult
    private func restoreCollapse(_ wasCollapsed: Bool) -> FoldRequestResult {
        guard wasCollapsed else { return .applied }
        return onSetCollapsed?(true, "items.move.restore") ?? .engineUnavailable
    }

    /// A move is only fully successful if the bar also returns to its prior
    /// folded state. The AX dispatch gate may refuse that fold; the job must
    /// report the conflict instead of claiming an untouched success.
    private func succeedAndRestore(_ job: MenuBarMoveJob, wasCollapsed: Bool) {
        job.succeed()
        switch restoreCollapse(wasCollapsed) {
        case .applied:
            break
        case .blockedByPendingAction:
            job.fail(
                code: ControlErrorCode.conflict,
                message: "图标已移动，但图标动作仍在处理，菜单栏未恢复折叠"
            )
        case .engineUnavailable, .failed:
            job.fail(
                code: ControlErrorCode.engineUnavailable,
                message: "图标已移动，但菜单栏未能恢复折叠"
            )
        }
    }

    /// AppKit rectangles are bottom-left based; CGEvent and AX use top-left.
    /// The origin is the display returned by `CGMainDisplayID()`, which is not
    /// necessarily `NSScreen.screens.first` when window focus is elsewhere.
    private func cgRect(_ frame: NSRect) -> Rect {
        let primaryHeight = ScreenMapping.mainScreenHeight
        return Rect(
            x: Double(frame.minX),
            y: Double(primaryHeight - frame.maxY),
            width: Double(frame.width),
            height: Double(frame.height)
        )
    }

    /// One read-only scan, mirroring the observed order into the layout store so
    /// a manual `⌘`-drag in the bar is picked up on the next call.
    private func scanItems() -> MenuBarCatalogScan {
        let arrowMinX = statusItems.toggleFrame.map { Double($0.minX) }
        let screens = ScreenMapping.descriptors.map(\.frame)
        let scan = itemCatalog.scan(
            arrowMinX: arrowMinX,
            collapsed: statusItems.isCollapsed,
            screens: screens
        )
        let managed = scan.items.filter(\.isManaged).sorted { $0.x < $1.x }
        layoutStore.adopt(liveIDs: managed.map(\.id), observedGroups: observedGroups(in: scan.items))
        return scan
    }

    private func itemsData(_ scan: MenuBarCatalogScan) -> JSONValue {
        let reported = MenuBarItemReport.apply(layout: layoutStore.layout, live: scan.items)
        let managed = reported.filter(\.isManaged)
        return .object([
            "axTrusted": .bool(scan.axTrusted),
            "collapsed": .bool(scan.collapsed),
            "arrowMinX": scan.arrowMinX.map { .number($0) } ?? .null,
            "scannedApps": .number(Double(scan.scannedApps)),
            "durationMs": .number((scan.durationMs * 10).rounded() / 10),
            "counts": .object([
                "managed": .number(Double(managed.count)),
                "system": .number(Double(reported.filter { $0.kind == .system }.count)),
                "visible": .number(Double(managed.filter { $0.group == .visible }.count)),
                "hidden": .number(Double(managed.filter { $0.group == .hidden }.count)),
            ]),
            "items": .array(reported.map { itemJSON($0) }),
            "capacity": MenuBarCapacityCalculator.evaluate(
                items: reported,
                arrowWidth: Double(statusItems.toggleFrame?.width ?? 26),
                menuBarWidth: Self.menuBarWidth(
                    arrowMinX: scan.arrowMinX,
                    screens: ScreenMapping.descriptors
                )
            ).json(),
            "canUndo": .bool(undoStack.canUndo),
            "layout": layoutStore.json(),
        ])
    }

    private func itemJSON(_ item: MenuBarItemSnapshot) -> JSONValue {
        .object([
            "id": .string(item.id),
            "bundleID": .string(item.bundleID),
            "appName": .string(item.appName),
            "title": .string(item.title),
            "detail": .string(item.detail),
            "kind": .string(item.kind.rawValue),
            "x": .number((item.x * 10).rounded() / 10),
            "width": .number((item.width * 10).rounded() / 10),
            "group": .string(item.group.rawValue),
            "index": .number(Double(item.index)),
            "observedGroup": item.observedGroup.map { .string($0.rawValue) } ?? .null,
            "managed": .bool(item.isManaged),
        ])
    }

    private func selfTest(id: String, command: String) -> ControlResponse {
        guard statusItems.engine.isAvailable else {
            return failure(id, command, ControlErrorCode.engineUnavailable, capability.detail)
        }

        let original = statusItems.isCollapsed
        var checks: [EngineCheck] = []

        _ = onSetCollapsed?(true, "selftest")
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        checks.append(contentsOf: statusItems.engine.verify().checks)
        checks.append(EngineCheck(
            name: "collapsed",
            status: statusItems.isCollapsed ? "pass" : "fail",
            detail: "expected collapsed=true, actual=\(statusItems.isCollapsed)"
        ))

        _ = onSetCollapsed?(false, "selftest")
        RunLoop.main.run(until: Date().addingTimeInterval(0.25))
        checks.append(EngineCheck(
            name: "expanded",
            status: !statusItems.isCollapsed ? "pass" : "fail",
            detail: "expected collapsed=false, actual=\(statusItems.isCollapsed)"
        ))

        if original {
            _ = onSetCollapsed?(true, "selftest-restore")
        }

        let ok = !checks.contains { $0.status == "fail" }
        return success(id, command, .object([
            "ok": .bool(ok),
            "checks": .array(checks.map { check in
                .object([
                    "name": .string(check.name),
                    "status": .string(check.status),
                    "detail": .string(check.detail),
                ])
            }),
        ]))
    }
}
