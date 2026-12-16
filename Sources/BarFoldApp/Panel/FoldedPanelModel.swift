import AppKit
import ApplicationServices
import BarFoldProtocol

struct FoldedPanelItem: Identifiable, Sendable, Equatable {
    let id: String
    let hostPID: Int32
    let launchDate: Date?
    /// Whether the host process could be confirmed as the same live instance.
    /// A nil launch date on both sides is confirmed by process identity; an
    /// exited or unprovable process is not.
    let identityConfirmed: Bool
    let anchor: FoldedPanelElementIdentity?
    let bundleID: String
    let appName: String
    let title: String
    let detail: String
    /// Prediction from the folded snapshot, not a live measurement. The action
    /// service replaces it with a fresh `FoldedPanelTargetPolicy.check` after
    /// the temporary expansion.
    let isUnderNotch: Bool
    let isDuplicateID: Bool
    let bundleOrdinal: Int
    let bundleCount: Int
    let canOpenDirectly: Bool
    let opensAfterExpansion: Bool
    /// Predicted notch only. A complete physical right-click may enter the
    /// shared temporary-expansion/live-verification path; this is not a claim
    /// that the expanded target is reachable.
    var canVerifyWithPhysicalRightClick: Bool = false
    /// The menu bar band this icon belongs to. Nil means the AX frame could not
    /// be assigned to any display's bar; the row stays visible but read-only.
    let bandDisplayID: UInt32?
    let capturedAt: Date
    let topology: String
    let generation: Int

    var canRequestOpen: Bool {
        canOpenDirectly || opensAfterExpansion
    }

    /// The one activation entry policy. Direct/left/keyboard/CLI/retry entries
    /// keep using `canRequestOpen`; only a complete physical right-click may use
    /// the predicted-notch verification entry.
    func allowsActivation(
        intent: FoldedPanelActionIntent,
        origin: FoldedPanelActionOrigin
    ) -> Bool {
        if canRequestOpen { return true }
        guard canVerifyWithPhysicalRightClick else { return false }
        return intent == .showMenu && origin == .tilePhysicalRightClick
    }

    var canActReasonCode: String {
        if !identityConfirmed { return "identityUnreliable" }
        if isDuplicateID { return "duplicateIdentity" }
        if canVerifyWithPhysicalRightClick { return "predictedNotchRightClickOnly" }
        if isUnderNotch { return "targetUnderNotch" }
        if bandDisplayID == nil { return "targetBandUnassigned" }
        return "notActionable"
    }

    var unavailableReason: String? {
        if !identityConfirmed {
            return L10n.t(
                "无法确认该图标的进程身份；只读显示",
                "The icon's process identity could not be confirmed; read-only"
            )
        }
        if isDuplicateID {
            return L10n.t(
                "同一 App 有多个无法区分的图标",
                "This app has multiple indistinguishable icons"
            )
        }
        if canVerifyWithPhysicalRightClick {
            return L10n.t(
                "预判遮挡未实测；仅右键可检查，左键不会发送",
                "Predicted coverage is unmeasured; only a right-click can check it, a left click sends nothing"
            )
        }
        if isUnderNotch {
            return L10n.t("图标被刘海遮挡", "The icon is covered by the notch")
        }
        if bandDisplayID == nil {
            return L10n.t(
                "无法确定图标所在的菜单栏带",
                "The icon's menu bar band could not be determined"
            )
        }
        return nil
    }

    var caption: String {
        let base = title.isEmpty ? appName : title
        guard bundleCount > 1 else { return base }
        return "\(base) \(bundleOrdinal)"
    }
}

/// The top summary priority and the one-row lockout must be pure so the UI
/// cannot regress into "18 unavailable" for a single unconfirmed action.
enum FoldedPanelCapacitySummary: Equatable {
    case hidden(Int)
    case unresolved(Int)
    case restricted(Int)
    case total(Int)

    static func kind(
        hiddenCount: Int,
        unresolvedCount: Int,
        restrictedCount: Int,
        itemCount: Int
    ) -> FoldedPanelCapacitySummary {
        if hiddenCount > 0 { return .hidden(hiddenCount) }
        if unresolvedCount > 0 { return .unresolved(unresolvedCount) }
        if restrictedCount > 0 { return .restricted(restrictedCount) }
        return .total(itemCount)
    }
}

enum FoldedPanelActivationPolicy {
    static func canSupersedeUnresolved(
        unresolvedItemID: String?,
        awaitsUserResolution: Bool,
        targetItemID: String
    ) -> Bool {
        guard awaitsUserResolution, let unresolvedItemID else { return false }
        return unresolvedItemID != targetItemID
    }
}

/// The corner badge is the non-color signal that distinguishes a row whose
/// action is unconfirmed from a normal expandable row.
enum FoldedPanelItemBadge: Equatable {
    case locked
    case unresolved
    case disabled
    case expands
    case none

    static func kind(
        canRequestOpen: Bool,
        isUnresolved: Bool,
        acceptsActions: Bool,
        opensAfterExpansion: Bool
    ) -> FoldedPanelItemBadge {
        if isUnresolved { return .unresolved }
        if !canRequestOpen { return .locked }
        if !acceptsActions { return .disabled }
        if opensAfterExpansion { return .expands }
        return .none
    }

    var systemImage: String {
        switch self {
        case .locked: return "lock"
        case .unresolved: return "exclamationmark.circle.fill"
        case .disabled: return "arrow.clockwise"
        case .expands: return "chevron.up"
        case .none: return ""
        }
    }
}

struct FoldedPanelRequest: Sendable, Equatable {
    var screens: [Rect]
    /// One menu bar band per display, in global AX coordinates.
    var bands: [MenuBarBand]
    var screen: Rect
    /// User-facing display name for the shelf. Never written to diagnostics.
    var screenName: String
    var selectedDisplayID: UInt32
    var notch: CGRect
    var arrow: CGRect
    var separator: CGRect?
    var collapsed: Bool
}

extension FoldedPanelRequest {
    /// The band that owns the fold separator (falling back to the arrow's
    /// band). This is the band hidden icons are read from; it may be on a
    /// different display than the shelf.
    var menuBarDisplayID: UInt32? {
        if let separator,
           let band = MenuBarBandLocator.locateBoundary(separator, among: bands) {
            return band.displayID
        }
        return MenuBarBandLocator.locate(arrow, among: bands)?.displayID
    }

    var hiddenBoundary: CGRect? {
        HiddenBoundaryPolicy.boundary(
            separator: separator,
            arrow: arrow,
            bands: bands,
            collapsed: collapsed
        )
    }

    var hiddenBoundaryFailure: HiddenBoundaryFailure? {
        HiddenBoundaryPolicy.failure(
            separator: separator,
            arrow: arrow,
            bands: bands,
            collapsed: collapsed
        )
    }
}

struct FoldedPanelSnapshot: Sendable {
    var rows: [FoldedPanelRow]
    var capturedAt: Date
    var topology: String
    var generation: Int
    /// Stable notice carried across the post-read re-projection. A limited
    /// read must not silently turn into a clean "ready" panel.
    var notice: String?
    var noticeCode: String?
}

/// Counts-only diagnostics for one two-read load. Never contains app names,
/// titles, AX identifiers, coordinates or menu content.
struct FoldedPanelReadDiagnostics: Sendable, Equatable {
    var scannedApps: Int
    var timedOutApps: Int
    var failedApps: Int
    var unreadableItems: Int
    var hiddenItems: Int
    var offscreenItems: Int
    var underNotchItems: Int
    var duplicateItems: Int
    var unassignedItems: Int
    var bandCount: Int
    var selectedDisplayID: UInt32
    var menuBarDisplayID: UInt32?
    var displayMatchesMenuBar: Bool
    var structurallyComplete: Bool
    var integrityComplete: Bool
    var verdict: String

    func json() -> JSONValue {
        .object([
            "scannedApps": .number(Double(scannedApps)),
            "timedOutApps": .number(Double(timedOutApps)),
            "failedApps": .number(Double(failedApps)),
            "unreadableItems": .number(Double(unreadableItems)),
            "hiddenItems": .number(Double(hiddenItems)),
            "offscreenItems": .number(Double(offscreenItems)),
            "underNotchItems": .number(Double(underNotchItems)),
            "duplicateItems": .number(Double(duplicateItems)),
            "unassignedItems": .number(Double(unassignedItems)),
            "bandCount": .number(Double(bandCount)),
            "displayID": .number(Double(selectedDisplayID)),
            "menuBarDisplayID": menuBarDisplayID.map { .number(Double($0)) } ?? .null,
            "sameDisplay": .bool(displayMatchesMenuBar),
            "structurallyComplete": .bool(structurallyComplete),
            "integrityComplete": .bool(integrityComplete),
            "verdict": .string(verdict),
        ])
    }
}

struct FoldedPanelRow: Sendable, Equatable {
    var sourceID: String
    var hostPID: Int32
    var launchDate: Date?
    var anchor: FoldedPanelElementIdentity
    var bundleID: String
    var appName: String
    var title: String
    var detail: String
    var globalFrame: CGRect
    var identifier: String
    var isDuplicateID: Bool
    var isOnScreen: Bool
    var isUnderNotch: Bool
    var bandDisplayID: UInt32?
    var bundleOrdinal: Int
    var bundleCount: Int
    var sourceOrdinal: Int
}

@MainActor
final class FoldedPanelModel: ObservableObject {
    enum State: Equatable {
        case idle
        case loading
        case ready
        case needsSnapshot
        case permissionDenied
        case failed(String)
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var items: [FoldedPanelItem] = []
    @Published var message: String?
    /// Stable reason code for the current message. The view uses it to pick a
    /// short headline and the correct next step; it never contains names,
    /// titles, identifiers, coordinates or menu content.
    @Published private(set) var messageCode: String?
    @Published var isWorking = false
    @Published var canKeepExpanded = false
    @Published var canRestoreFold = false
    /// True while an unproven native surface may still be open. The footer
    /// offers the explicit "I closed the native surface" entry (clear
    /// condition c) so reading and folding can be restored deliberately.
    @Published var canDeclareSurfaceClosed = false
    /// True after a physical right-click was refused solely because event
    /// synthesis permission is missing. The footer offers the explicit request
    /// button; nothing requests permission on its own.
    @Published var canRequestEventSynthesisPermission = false
    @Published var focusRevision = 0
    @Published var activeItemID: String?
    @Published private(set) var acceptsActions = true
    @Published private(set) var awaitsUserResolution = false
    /// The one row whose last action was invoked but could not be confirmed.
    /// `awaitsUserResolution` may still hold the bar expanded; this id scopes
    /// the lockout to that row instead of the whole grid.
    @Published private(set) var unresolvedItemID: String?
    /// The action the user asked for on `unresolvedItemID`. A retry must reuse
    /// this intent instead of guessing (a context-menu request must not become
    /// a plain press).
    @Published private(set) var unresolvedIntent: FoldedPanelActionIntent?

    var onChange: (() -> Void)?
    var onReadComplete: (() -> Void)?
    /// Counts-only read diagnostics. Only stable event names and enum/count
    /// fields are emitted; never names, titles, identifiers or coordinates.
    var onEvent: ((String, [String: JSONValue]) -> Void)?
    /// Injected trust check. Production keeps the real permission read; tests
    /// replace it so no panel decision touches the system.
    var isAXTrusted: () -> Bool = { AXIsProcessTrusted() }
    /// Injected process-instance check. Production keeps the real catalog query;
    /// tests replace it with an explicit in-memory identity.
    var processStatus: (Int32, String, Date?) -> MenuBarItemCatalog.ProcessInstanceStatus = {
        pid, bundleID, launchDate in
        MenuBarItemCatalog.processInstanceStatus(
            pid: pid,
            bundleID: bundleID,
            launchDate: launchDate
        )
    }

    private let catalog = MenuBarItemCatalog()
    private var loadToken = UUID()
    private var readGeneration = 0
    private var displayedGeneration = 0
    private var snapshot: FoldedPanelSnapshot?
    private var lastRequest: FoldedPanelRequest?
    private(set) var lastReadDiagnostics: FoldedPanelReadDiagnostics?
    private let snapshotMaxAge: TimeInterval = 180

    /// Clears the projection shared by every read teardown. The three callers
    /// keep their distinct panel flags and state values; only these fields are
    /// identical in all of them.
    private func clearReadPresentation() {
        items = []
        message = nil
        messageCode = nil
        isWorking = false
        awaitsUserResolution = false
        unresolvedItemID = nil
        unresolvedIntent = nil
        canRequestEventSynthesisPermission = false
        displayedGeneration = 0
    }

    func reset() {
        loadToken = UUID()
        state = .idle
        canKeepExpanded = false
        canRestoreFold = false
        canDeclareSurfaceClosed = false
        activeItemID = nil
        acceptsActions = true
        clearReadPresentation()
        onChange?()
    }

    func invalidateSnapshot() {
        loadToken = UUID()
        snapshot = nil
        state = .needsSnapshot
        acceptsActions = false
        clearReadPresentation()
        onChange?()
    }

    func setPermissionDenied() {
        loadToken = UUID()
        snapshot = nil
        state = .permissionDenied
        acceptsActions = false
        clearReadPresentation()
        onChange?()
    }

    func setAwaitingUserResolution(_ awaiting: Bool) {
        awaitsUserResolution = awaiting
        if awaiting {
            if unresolvedItemID == nil { acceptsActions = false }
        } else {
            unresolvedItemID = nil
            unresolvedIntent = nil
        }
    }

    func setActionsEnabled(_ enabled: Bool) {
        acceptsActions = enabled
    }

    /// Only this row is unconfirmed. A pending native surface independently
    /// pauses all sends without changing the other icons' capabilities.
    func setScopedUnresolved(itemID: String?, intent: FoldedPanelActionIntent) {
        unresolvedItemID = itemID
        unresolvedIntent = itemID == nil ? nil : intent
        awaitsUserResolution = itemID != nil
        if itemID != nil { acceptsActions = true }
        onChange?()
    }

    func clearUnresolvedItem() {
        unresolvedItemID = nil
        unresolvedIntent = nil
        awaitsUserResolution = false
        canRestoreFold = false
        canKeepExpanded = false
        canRequestEventSynthesisPermission = false
        acceptsActions = true
        onChange?()
    }

    func intentForRetry(itemID: String) -> FoldedPanelActionIntent? {
        guard !canDeclareSurfaceClosed, unresolvedItemID == itemID else { return nil }
        return unresolvedIntent
    }

    func hasUndisplayedUnresolvedItem(displayed: [FoldedPanelItem]) -> Bool {
        guard let unresolvedItemID else { return false }
        return !displayed.contains { $0.id == unresolvedItemID }
    }

    func isItemAwaitingResolution(_ item: FoldedPanelItem) -> Bool {
        unresolvedItemID == item.id
    }

    func isRowEnabled(_ item: FoldedPanelItem) -> Bool {
        acceptsActions && !canDeclareSurfaceClosed && !isItemAwaitingResolution(item)
    }

    func unresolvedCount(in items: [FoldedPanelItem]) -> Int {
        items.filter(isItemAwaitingResolution).count
    }

    func restrictedCount(in items: [FoldedPanelItem]) -> Int {
        items.filter { item in
            !isItemAwaitingResolution(item) && (!item.canRequestOpen || !acceptsActions)
        }.count
    }

    /// A per-item action failure (menu open, target moved, boundary refused)
    /// must not invalidate the rest of the snapshot. It reports the failure but
    /// leaves every other row actionable.
    func setActionFailure(_ message: String, code: String? = nil) {
        self.message = message
        messageCode = code
        acceptsActions = true
        onChange?()
    }

    func setFailure(_ message: String, code: String? = nil) {
        state = .failed(message)
        self.message = message
        messageCode = code
        acceptsActions = false
        onChange?()
    }

    /// Opening a folded shelf is cache-only. It never expands the bar.
    func present(request: FoldedPanelRequest) {
        lastRequest = request
        guard isAXTrusted() else {
            setPermissionDenied()
            return
        }
        let topology = Self.topologyKey(request)
        guard let snapshot, snapshot.topology == topology else {
            self.snapshot = nil
            items = []
            displayedGeneration = 0
            state = .needsSnapshot
            acceptsActions = false
            message = Self.noSnapshotMessage(request)
            messageCode = nil
            isWorking = false
            onChange?()
            return
        }

        // A stale cache stays visible with its grid and focus, but every tile
        // is locked until a fresh read proves the list is still current.
        let fresh = Date().timeIntervalSince(snapshot.capturedAt) <= snapshotMaxAge
        let instancesSame = snapshotInstancesSame(snapshot)
        items = makeItems(
            snapshot.rows,
            generation: snapshot.generation,
            capturedAt: snapshot.capturedAt,
            topology: snapshot.topology,
            folded: request.collapsed
        )
        displayedGeneration = snapshot.generation
        isWorking = false
        if items.isEmpty {
            state = .needsSnapshot
            acceptsActions = false
            message = L10n.t(
                "上次快照没有可显示的隐藏图标（快照 \(snapshot.rows.count) 项；\(Self.requestContext(request))）。请重新读取。",
                "The last snapshot had no displayable hidden icons (snapshot rows: \(snapshot.rows.count); \(Self.requestContext(request))). Read again."
            )
            messageCode = nil
        } else if fresh && instancesSame {
            state = .ready
            acceptsActions = true
            // A limited read keeps its explanation across the post-read
            // re-projection; it must not look like a complete fresh list.
            message = snapshot.notice
            messageCode = snapshot.noticeCode
        } else {
            state = .needsSnapshot
            acceptsActions = false
            message = L10n.t(
                "缓存已过期或目标进程已改变；图标仍可见，但需要重新读取才能打开。",
                "The cache is stale or a target process changed; icons stay visible but require a fresh read before opening."
            )
            messageCode = nil
        }
        onChange?()
    }

    /// Reads the hidden group in the folded state. The fold is what makes the
    /// hidden group observable: expanded icons are all right of the arrow, so
    /// classification there structurally returns no hidden rows. Expansion is
    /// only used later by the action path, after the user picks a row.
    func readHiddenGroup(request: FoldedPanelRequest) {
        guard isAXTrusted() else {
            onEvent?(
                FoldedPanelDiagnostics.readFinishedEvent,
                FoldedPanelDiagnostics.readDetails(
                    verdict: "notStarted",
                    reason: "permissionDenied",
                    bandCount: request.bands.count
                )
            )
            setPermissionDenied()
            onReadComplete?()
            return
        }
        let token = UUID()
        loadToken = token
        lastRequest = request
        isWorking = true
        state = .loading
        message = L10n.t("正在读取隐藏图标…", "Reading hidden icons…")
        messageCode = nil
        onChange?()
        onEvent?(
            FoldedPanelDiagnostics.readStartedEvent,
            FoldedPanelDiagnostics.readDetails(
                verdict: "started",
                bandCount: request.bands.count
            )
        )

        let catalog = self.catalog
        let topology = Self.topologyKey(request)
        Task.detached(priority: .userInitiated) {
            let scan1 = catalog.scan(
                arrowMinX: Double(request.arrow.minX),
                collapsed: request.collapsed,
                screens: request.screens
            )
            try? await Task.sleep(for: .milliseconds(90))
            let scan2 = catalog.scan(
                arrowMinX: Double(request.arrow.minX),
                collapsed: request.collapsed,
                screens: request.screens
            )
            let first = Self.candidates(from: scan1, request: request)
            let second = Self.candidates(from: scan2, request: request)
            let integrity = FoldedPanelScanIntegrity.combine(
                Self.integrity(of: scan1),
                Self.integrity(of: scan2)
            )
            let structurallyComplete = Self.scanComplete(scan1, request: request)
                && Self.scanComplete(scan2, request: request)
            let outcome = FoldedPanelReadPolicy.evaluate(
                first: first.compactMap(\.candidate),
                second: second.compactMap(\.candidate),
                integrity: integrity,
                structurallyComplete: structurallyComplete
            )
            let rows = second.compactMap(\.row)
            let menuBarDisplayID = request.menuBarDisplayID
            let diagnostics = FoldedPanelReadDiagnostics(
                scannedApps: scan2.scannedApps,
                timedOutApps: scan1.timedOutApps + scan2.timedOutApps,
                failedApps: scan1.failedApps + scan2.failedApps,
                unreadableItems: scan1.unreadableItems + scan2.unreadableItems,
                hiddenItems: rows.count,
                offscreenItems: rows.filter {
                    !Self.isOnScreen($0.globalFrame, screens: request.screens)
                }.count,
                underNotchItems: rows.filter(\.isUnderNotch).count,
                duplicateItems: rows.filter(\.isDuplicateID).count,
                unassignedItems: rows.filter {
                    MenuBarBandLocator.locate($0.globalFrame, among: request.bands) == nil
                }.count,
                bandCount: request.bands.count,
                selectedDisplayID: request.selectedDisplayID,
                menuBarDisplayID: menuBarDisplayID,
                displayMatchesMenuBar: menuBarDisplayID == request.selectedDisplayID,
                structurallyComplete: structurallyComplete,
                integrityComplete: integrity.isComplete,
                verdict: outcome.verdictName
            )
            let eventDetails = FoldedPanelDiagnostics.readDetails(
                verdict: outcome.verdictName,
                reason: nil,
                scannedApps: diagnostics.scannedApps,
                timedOut: diagnostics.timedOutApps,
                failed: diagnostics.failedApps,
                unreadable: diagnostics.unreadableItems,
                hidden: diagnostics.hiddenItems,
                offscreen: diagnostics.offscreenItems,
                bandCount: diagnostics.bandCount,
                structurallyComplete: diagnostics.structurallyComplete,
                integrityComplete: diagnostics.integrityComplete
            )
            await MainActor.run { [weak self] in
                guard let self, self.loadToken == token else { return }
                self.isWorking = false
                self.lastReadDiagnostics = diagnostics
                self.onEvent?(FoldedPanelDiagnostics.readFinishedEvent, eventDetails)
                switch outcome {
                case .complete:
                    self.install(rows: rows, request: request, topology: topology)
                    self.state = .ready
                    self.message = nil
                    self.messageCode = nil
                    self.acceptsActions = true
                case .completeLimited:
                    self.install(
                        rows: rows,
                        request: request,
                        topology: topology,
                        notice: Self.limitedMessage(diagnostics),
                        noticeCode: outcome.reasonCode
                    )
                    self.state = .ready
                    self.message = Self.limitedMessage(diagnostics)
                    self.messageCode = outcome.reasonCode
                    self.acceptsActions = true
                case .emptyUnconfirmed, .unstable, .identityChanged:
                    self.preserveOldRows(
                        message: Self.readFailureMessage(
                            outcome,
                            request: request,
                            diagnostics: diagnostics
                        ),
                        code: outcome.reasonCode
                    )
                }
                self.onChange?()
                self.onReadComplete?()
            }
        }
    }

    private func install(
        rows: [FoldedPanelRow],
        request: FoldedPanelRequest,
        topology: String,
        notice: String? = nil,
        noticeCode: String? = nil
    ) {
        let snapshot = FoldedPanelSnapshot(
            rows: rows,
            capturedAt: Date(),
            topology: topology,
            generation: nextGeneration(),
            notice: notice,
            noticeCode: noticeCode
        )
        self.snapshot = snapshot
        self.items = makeItems(
            rows,
            generation: snapshot.generation,
            capturedAt: snapshot.capturedAt,
            topology: snapshot.topology,
            folded: request.collapsed
        )
        self.displayedGeneration = snapshot.generation
    }

    private func nextGeneration() -> Int {
        readGeneration += 1
        return readGeneration
    }

    private nonisolated static func bandText(_ displayID: UInt32?) -> String {
        displayID.map { L10n.t("display \($0)", "display \($0)") }
            ?? L10n.t("未知", "unknown")
    }

    private nonisolated static func requestContext(_ request: FoldedPanelRequest) -> String {
        L10n.t(
            "面板屏「\(request.screenName)」display \(request.selectedDisplayID)；分隔符带 \(bandText(request.menuBarDisplayID))；共 \(request.bands.count) 条菜单栏带",
            "shelf \"\(request.screenName)\" display \(request.selectedDisplayID); separator band \(bandText(request.menuBarDisplayID)); \(request.bands.count) menu bar band(s)"
        )
    }

    private nonisolated static func noSnapshotMessage(_ request: FoldedPanelRequest) -> String {
        L10n.t(
            "还没有读取快照。\(requestContext(request))。读取在折叠态完成，不会展开菜单栏；只有点击图标时才会短暂展开。",
            "No snapshot yet. \(requestContext(request)). Reading completes in the folded state and does not expand the bar; only opening a row expands it briefly."
        )
    }

    private nonisolated static func readFailureMessage(
        _ outcome: FoldedPanelReadOutcome,
        request: FoldedPanelRequest,
        diagnostics: FoldedPanelReadDiagnostics
    ) -> String {
        let context = requestContext(request)
        let counts = countLine(diagnostics)
        switch outcome {
        case .complete, .completeLimited:
            return L10n.t("读取完成。", "Read complete.")
        case .emptyUnconfirmed:
            return L10n.t(
                "读取没有找到隐藏图标：\(context)。\(counts) 结论 emptyUnconfirmed；无法证明隐藏组为空。请重试。",
                "The read found no hidden icons: \(context). \(counts) Verdict emptyUnconfirmed; emptiness cannot be proven. Try again."
            )
        case .unstable:
            return L10n.t(
                "两次读取结果不一致：\(context)。\(counts) 结论 incomplete。请重试。",
                "The two reads disagreed: \(context). \(counts) Verdict incomplete. Try again."
            )
        case .identityChanged:
            return L10n.t(
                "两次读取的图标身份不一致：\(context)。\(counts) 请重新读取。",
                "The icon identity changed between the two reads: \(context). \(counts) Read again."
            )
        }
    }

    private nonisolated static func limitedMessage(
        _ diagnostics: FoldedPanelReadDiagnostics
    ) -> String {
        L10n.t(
            "读取完成，但隐藏列表可能不完整：\(countLine(diagnostics)) 结论 completeLimited。列表只显示两次读取都确认存在的图标。",
            "The read completed with a possibly incomplete hidden list: \(countLine(diagnostics)) Verdict completeLimited. Only icons confirmed by both reads are listed."
        )
    }

    /// One stable counts-only line shared by every read message and the event
    /// log. It never contains app names, titles, identifiers or coordinates.
    private nonisolated static func countLine(_ diagnostics: FoldedPanelReadDiagnostics) -> String {
        L10n.t(
            "扫描 \(diagnostics.scannedApps) 个 App；超时 \(diagnostics.timedOutApps)、失败 \(diagnostics.failedApps)、不可读 \(diagnostics.unreadableItems)；隐藏 \(diagnostics.hiddenItems)、屏外 \(diagnostics.offscreenItems)；共 \(diagnostics.bandCount) 条菜单栏带。",
            "Scanned \(diagnostics.scannedApps) apps; timed out \(diagnostics.timedOutApps), failed \(diagnostics.failedApps), unreadable \(diagnostics.unreadableItems); hidden \(diagnostics.hiddenItems), offscreen \(diagnostics.offscreenItems); \(diagnostics.bandCount) menu bar band(s)."
        )
    }

    private func preserveOldRows(message: String, code: String?) {
        guard let snapshot, !snapshot.rows.isEmpty else {
            items = []
            displayedGeneration = 0
            state = .needsSnapshot
            self.message = message
            messageCode = code
            acceptsActions = false
            return
        }
        items = makeItems(
            snapshot.rows,
            generation: snapshot.generation,
            capturedAt: snapshot.capturedAt,
            topology: snapshot.topology,
            folded: lastRequest?.collapsed == true
        )
        displayedGeneration = snapshot.generation
        state = .needsSnapshot
        self.message = message
        messageCode = code
        acceptsActions = false
    }

    func setMessage(_ message: String?, code: String? = nil) {
        self.message = message
        messageCode = code
        onChange?()
    }

    var canRetryRead: Bool {
        guard !canDeclareSurfaceClosed else { return false }
        if case .failed = state { return true }
        return state == .needsSnapshot || messageCode == "readLimited"
    }

    func isCurrentSnapshot(_ item: FoldedPanelItem) -> Bool {
        item.generation > 0 && item.generation == displayedGeneration
            && Date().timeIntervalSince(item.capturedAt) <= snapshotMaxAge
            && items.contains(item)
    }

    func canAct(_ item: FoldedPanelItem, request: FoldedPanelRequest) -> Bool {
        isRowEnabled(item) && isAXTrusted() && isCurrentSnapshot(item)
            && item.topology == Self.topologyKey(request)
            && processStatus(item.hostPID, item.bundleID, item.launchDate) == .same
    }

    /// One read-only reason code for the control (CLI) item list.
    ///
    /// It applies the same rules `canAct` applies, minus the live trust probe
    /// (the report carries `axTrusted` separately) and minus side effects: the
    /// listing must never mark the model stale or change a message.
    func controlBlockReason(for item: FoldedPanelItem) -> String? {
        if !item.canRequestOpen { return item.canActReasonCode }
        if !acceptsActions { return "actionsDisabled" }
        if isItemAwaitingResolution(item) { return "awaitingResolution" }
        if item.generation <= 0 || item.generation != displayedGeneration { return "stale" }
        if let lastRequest, item.topology != Self.topologyKey(lastRequest) { return "stale" }
        if Date().timeIntervalSince(item.capturedAt) > snapshotMaxAge { return "stale" }
        if processStatus(item.hostPID, item.bundleID, item.launchDate) != .same {
            return "processChanged"
        }
        return nil
    }

    #if DEBUG
    /// Test seam: installs displayable rows without a real AX read so the
    /// control refusal paths can be driven without a panel window. Release
    /// builds never compile this; production items only come from a read.
    func installItemsForTesting(_ items: [FoldedPanelItem]) {
        self.items = items
        displayedGeneration = items.first?.generation ?? 0
        acceptsActions = true
        onChange?()
    }

    /// Test seam: installs a memory snapshot so the real `present` cache path
    /// (topology reuse + `makeItems` projection) can be exercised without a
    /// scan. Release builds never compile this.
    func installSnapshotForTesting(_ snapshot: FoldedPanelSnapshot) {
        self.snapshot = snapshot
        displayedGeneration = snapshot.generation
        state = .ready
        acceptsActions = true
        onChange?()
    }
    #endif

    func markStale(_ message: String, code: String? = nil) {
        state = .needsSnapshot
        self.message = message
        messageCode = code
        acceptsActions = false
        onChange?()
    }

    nonisolated static func hasConfirmedIdentity(
        pid: Int32,
        bundleID: String,
        launchDate: Date?
    ) -> Bool {
        MenuBarItemCatalog.processInstanceStatus(
            pid: pid,
            bundleID: bundleID,
            launchDate: launchDate
        ) == .same
    }

    /// The one production row projection. It uses the injected process check;
    /// tests build their items from `FoldedPanelItemAccess` directly.
    private func makeItems(
        _ rows: [FoldedPanelRow],
        generation: Int,
        capturedAt: Date,
        topology: String,
        folded: Bool
    ) -> [FoldedPanelItem] {
        // Every hidden row stays in the list, even when it belongs to another
        // display's bar or cannot be assigned to a band. Dropping rows by the
        // shelf's display rectangle was what made the multi-screen panel empty.
        rows.map { row in
            let identityConfirmed = processStatus(
                row.hostPID,
                row.bundleID,
                row.launchDate
            ) == .same
            let access = FoldedPanelItemAccess(
                isDuplicate: row.isDuplicateID,
                isUnderNotch: row.isUnderNotch,
                hasBand: row.bandDisplayID != nil,
                hasIdentity: identityConfirmed,
                folded: folded
            )
            return FoldedPanelItem(
                id: "\(row.sourceID)#display:\(row.sourceOrdinal)",
                hostPID: row.hostPID,
                launchDate: row.launchDate,
                identityConfirmed: identityConfirmed,
                anchor: row.anchor,
                bundleID: row.bundleID,
                appName: row.appName,
                title: row.title,
                detail: row.detail,
                isUnderNotch: row.isUnderNotch,
                isDuplicateID: row.isDuplicateID,
                bundleOrdinal: row.bundleOrdinal,
                bundleCount: row.bundleCount,
                canOpenDirectly: access.canOpenDirectly,
                opensAfterExpansion: access.opensAfterExpansion,
                canVerifyWithPhysicalRightClick: access.canVerifyWithPhysicalRightClick,
                bandDisplayID: row.bandDisplayID,
                capturedAt: capturedAt,
                topology: topology,
                generation: generation
            )
        }
    }

    // MARK: - Scan conversion

    private struct CandidateRow {
        var candidate: FoldedPanelCandidate?
        var row: FoldedPanelRow?
    }

    private nonisolated static func candidates(
        from scan: MenuBarCatalogScan,
        request: FoldedPanelRequest
    ) -> [CandidateRow] {
        var rows: [FoldedPanelRow] = []
        for (index, item) in scan.items.enumerated() {
            guard item.kind == .app,
                  scan.globalFrames.indices.contains(index),
                  scan.pids.indices.contains(index),
                  scan.elements.indices.contains(index),
                  scan.launchDates.indices.contains(index) else { continue }
            let frame = scan.globalFrames[index]
            // Classify by the separator's global right edge, never by a
            // display-relative x against an arrow that may live on another
            // display. The boundary is the hidden group's real edge in both
            // collapsed and expanded layouts.
            guard FoldedPanelClassification.isHidden(
                frame: frame,
                separator: request.separator,
                arrow: request.arrow,
                screens: request.screens
            ) else { continue }
            // The folded layout parks every hidden item left of the separator.
            // Project it back to the expanded layout before assigning a band
            // and testing the notch; otherwise every parked frame sits off
            // screen and the row falsely looks actionable while the gate
            // refuses the real, expanded frame.
            let band = FoldedPanelExpandedGeometry.band(
                folded: frame,
                separator: request.separator,
                collapsed: request.collapsed,
                bands: request.bands
            )
            let underNotch = FoldedPanelExpandedGeometry.isUnderNotch(
                folded: frame,
                separator: request.separator,
                collapsed: request.collapsed,
                bands: request.bands
            )
            let row = FoldedPanelRow(
                sourceID: item.id,
                hostPID: scan.pids[index],
                launchDate: scan.launchDates[index],
                anchor: FoldedPanelElementIdentity(scan.elements[index]),
                bundleID: item.bundleID,
                appName: item.appName.isEmpty ? item.bundleID : item.appName,
                title: item.title,
                detail: item.detail,
                globalFrame: frame,
                identifier: MenuBarItemIdentity.identifier(from: item.id),
                isDuplicateID: false,
                isOnScreen: band != nil,
                isUnderNotch: underNotch,
                bandDisplayID: band?.displayID,
                bundleOrdinal: 1,
                bundleCount: 1,
                sourceOrdinal: 1
            )
            rows.append(row)
        }
        let fingerprintKey: (FoldedPanelRow) -> String = { row in
            let frame = row.globalFrame
            return "\(row.bundleID)|\(Int(frame.minX.rounded()))|\(Int(frame.minY.rounded()))|"
                + "\(Int(frame.width.rounded()))|\(Int(frame.height.rounded()))|\(row.title)|\(row.identifier)"
        }
        let counts = Dictionary(grouping: rows, by: fingerprintKey).mapValues(\.count)
        let bundleCounts = Dictionary(grouping: rows, by: \.bundleID).mapValues(\.count)
        var sourceOrdinals: [String: Int] = [:]
        var bundleOrdinals: [String: Int] = [:]
        rows = rows.map { row in
            var row = row
            row.isDuplicateID = (counts[fingerprintKey(row)] ?? 1) > 1
            row.sourceOrdinal = (sourceOrdinals[row.sourceID] ?? 0) + 1
            sourceOrdinals[row.sourceID, default: 0] = row.sourceOrdinal
            row.bundleOrdinal = (bundleOrdinals[row.bundleID] ?? 0) + 1
            bundleOrdinals[row.bundleID] = row.bundleOrdinal
            row.bundleCount = bundleCounts[row.bundleID] ?? 1
            return row
        }
        // Keep row/candidate alignment by index.
        return rows.map { row in
            CandidateRow(
                candidate: FoldedPanelCandidate(
                    bundleID: row.bundleID,
                    pid: row.hostPID,
                    launchDate: row.launchDate,
                    frame: row.globalFrame,
                    identifier: row.identifier,
                    element: row.anchor,
                    isHidden: true,
                    isOnScreen: row.isOnScreen
                ),
                row: row
            )
        }
    }

    private nonisolated static func scanComplete(
        _ scan: MenuBarCatalogScan,
        request: FoldedPanelRequest
    ) -> Bool {
        guard scan.axTrusted,
              scan.scannedApps > 0,
              scan.timedOutApps == 0,
              scan.failedApps == 0,
              scan.unreadableItems == 0,
              scan.globalFrames.count == scan.items.count,
              scan.pids.count == scan.items.count,
              scan.elements.count == scan.items.count,
              scan.launchDates.count == scan.items.count else { return false }
        for index in scan.items.indices where scan.items[index].kind == .app {
            let frame = scan.globalFrames[index]
            guard FoldedPanelClassification.isHidden(
                frame: frame,
                separator: request.separator,
                arrow: request.arrow,
                screens: request.screens
            ) else { continue }
            // Per-item geometry is a property of that icon (under the notch,
            // off-screen), not a reason to distrust the whole read. Only
            // unreadable frames and changed process instances are fatal.
            guard frame.width > 2, frame.height > 2,
                  frame.minX.isFinite, frame.minY.isFinite,
                  frame.width.isFinite, frame.height.isFinite,
                  scan.launchDates[index] != nil else { return false }
            guard MenuBarItemCatalog.processInstanceStatus(
                pid: scan.pids[index],
                bundleID: scan.items[index].bundleID,
                launchDate: scan.launchDates[index]
            ) == .same else { return false }
        }
        return true
    }

    private nonisolated static func integrity(of scan: MenuBarCatalogScan) -> FoldedPanelScanIntegrity {
        FoldedPanelScanIntegrity(
            timedOutApps: scan.timedOutApps,
            failedApps: scan.failedApps,
            unreadableItems: scan.unreadableItems
        )
    }

    // MARK: - Snapshot validity

    nonisolated static func topologyKey(_ request: FoldedPanelRequest) -> String {
        var parts = request.screens
            .map { "\(Int($0.x.rounded())),\(Int($0.y.rounded())),\(Int($0.width.rounded())),\(Int($0.height.rounded()))" }
            .sorted()
        parts.append("target:\(Int(request.screen.x.rounded())),\(Int(request.screen.y.rounded())),\(Int(request.screen.width.rounded())),\(Int(request.screen.height.rounded()))")
        parts.append("selected:\(request.selectedDisplayID)")
        parts.append("bands:" + request.bands.map { band in
            "\(band.displayID),\(Int(band.bandRect.x.rounded())),"
                + "\(Int(band.bandRect.y.rounded())),"
                + "\(Int(band.bandRect.height.rounded()))"
        }.sorted().joined(separator: ";"))
        // The hidden group is the set left of this separator boundary. When the
        // mirrored strip switches the active display, the same row ids describe
        // a different physical group; the snapshot must not survive that change.
        parts.append("foldBand:" + (request.menuBarDisplayID.map(String.init) ?? "nil"))
        return parts.joined(separator: "|")
    }

    private func snapshotInstancesSame(_ snapshot: FoldedPanelSnapshot) -> Bool {
        snapshot.rows.allSatisfy { row in
            processStatus(row.hostPID, row.bundleID, row.launchDate) == .same
        }
    }

    // MARK: - Geometry

    nonisolated static func isOnScreen(_ frame: CGRect, screens: [Rect]) -> Bool {
        screens.contains { screen in
            frame.minX >= screen.x - 2 && frame.maxX <= screen.x + screen.width + 2
                && frame.minY >= screen.y - 2 && frame.maxY <= screen.y + screen.height + 2
        }
    }
}
