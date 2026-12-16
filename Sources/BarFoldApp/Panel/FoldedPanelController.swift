import AppKit
import BarFoldProtocol
import SwiftUI

/// One automatic retry budget for the "fold did not settle" path.
///
/// A manual read (hover/click/reveal) resets the budget; the retry itself must
/// not. This keeps a slow temporary fold from becoming an infinite loop while
/// still giving one transient failure a second chance.
struct FoldedPanelFoldUnsettledRetry: Equatable {
    private var used = false

    mutating func takeAutomaticRetry() -> Bool {
        guard !used else { return false }
        used = true
        return true
    }

    mutating func resetForManualRead() {
        used = false
    }
}

// MARK: - Refusal expansion policy

/// What a refused action does with the expansion this transaction owns.
/// Keep the real menu bar available when it is the only remaining route.
enum FoldedPanelRefusalExpansion {
    struct Plan: Equatable {
        /// Keep the bar expanded instead of folding it back.
        var keepsExpanded: Bool
        /// Offer the footer's "keep expanded" entry.
        var offersKeepExpanded: Bool
    }

    static func plan(code: String, ownsExpansion: Bool) -> Plan {
        guard ownsExpansion else {
            // Nothing was folded for this request, so there is nothing to keep
            // open and the bar already stays as it was.
            return Plan(keepsExpanded: false, offersKeepExpanded: false)
        }
        switch code {
        case "showMenuUnsupported", "windowRouteUnverified":
            // These refusals' only next step is the real menu bar. Folding the
            // bar again would contradict the copy and take that step away.
            return Plan(keepsExpanded: true, offersKeepExpanded: true)
        case "targetOnAnotherDisplay":
            // The target lives in another display's bar; this display's bar may
            // fold again, and the footer keeps the manual entry.
            return Plan(keepsExpanded: false, offersKeepExpanded: true)
        default:
            return Plan(keepsExpanded: false, offersKeepExpanded: false)
        }
    }
}

// MARK: - Panel-local input routing

enum FoldedPanelInputEventKind: Equatable {
    case leftDown
    case leftUp
    case rightDown
    case rightUp
}

struct FoldedPanelInputEvent: Equatable {
    var kind: FoldedPanelInputEventKind
    var windowNumber: Int
    var controlPressed: Bool
    /// Only an unmodified, hardware-origin right button can carry this number.
    var physicalRightNumber: Int?

    static func physicalRightNumber(for event: NSEvent) -> Int? {
        guard event.type == .rightMouseDown || event.type == .rightMouseUp,
              event.buttonNumber == 1, event.eventNumber > 0,
              event.modifierFlags.intersection([.control, .command, .shift, .option, .function]).isEmpty,
              let cg = event.cgEvent,
              cg.getIntegerValueField(.eventSourceStateID) == Int64(CGEventSourceStateID.hidSystemState.rawValue),
              cg.getIntegerValueField(.eventSourceUnixProcessID) == 0 else { return nil }
        return event.eventNumber
    }
}

struct FoldedPanelInputHit: Equatable {
    var windowNumber: Int
    var panelVisible: Bool
    var busy: Bool
    var itemID: String?
    /// Control/left-button entry: the row's normal `canRequestOpen`.
    var itemEnabled: Bool
    /// Physical right-button entry: normal rows plus the folded predicted-notch
    /// verification entry. Right-clicking must never enable a Control-click or
    /// a left click on the same disabled row.
    var rightClickEnabled: Bool = false
}

enum FoldedPanelInputRouteTerminal: Equatable {
    case cancelled(String)
    case notStarted(String)
}

enum FoldedPanelInputAction: Equatable {
    case passThrough
    case consume
    /// The origin is produced only by this router: a complete right-button
    /// gesture becomes `.tilePhysicalRightClick`; a Control-click becomes
    /// `.tileControlClick`. The CLI and keyboard entries never construct this.
    case showMenu(itemID: String, origin: FoldedPanelActionOrigin)
}

// MARK: - Send settlement

/// How one send outcome settled once the AX result was recorded.
///
/// The surface hold is derived from the outcome itself, never from the UI
/// transaction's liveness: an AX call that was already claimed may have opened
/// a native surface even when the panel was closed (or the bar kept expanded)
/// while the call was in flight.
enum FoldedPanelSendSettlement: Equatable {
    /// `.notSent` while the transaction was still alive: the normal failure UI.
    case failedNotSent
    /// `.sent`/`.maybeSent` while alive: observe the native surface.
    case observing
    /// `.sent`/`.maybeSent` after the transaction ended: the hold and the
    /// unconfirmed notice are settled without touching the old handoff.
    case orphanedUnproven
    /// `.notSent` after the transaction ended: nothing to protect or show.
    case orphanedNotSent
}

/// Pure right-click / Control-click router for one panel window.
///
/// Only a complete gesture on the same enabled tile produces `showMenu`, and
/// the matched up does not depend on Control still being down. Everything else
/// (other windows, footer, empty space, disabled rows, ordinary left clicks)
/// passes through to SwiftUI unchanged.
struct FoldedPanelInputRouter: Equatable {
    private struct Pending: Equatable {
        var itemID: String
        var windowNumber: Int
        var physicalRightNumber: Int?
        var rightButton: Bool { physicalRightNumber != nil }
    }

    private var pending: Pending?

    /// Read-only view of the real pending right gesture. Diagnostics must use
    /// this instead of keeping a second pending copy.
    var pendingRightClickItemID: String? {
        guard let pending, pending.rightButton else { return nil }
        return pending.itemID
    }

    mutating func reset() {
        pending = nil
    }

    mutating func handle(
        _ event: FoldedPanelInputEvent,
        hit: FoldedPanelInputHit
    ) -> FoldedPanelInputAction {
        guard event.windowNumber == hit.windowNumber else {
            reset()
            return .passThrough
        }
        guard hit.panelVisible else {
            reset()
            return .passThrough
        }

        switch event.kind {
        case .rightDown:
            reset()
            guard !event.controlPressed, let number = event.physicalRightNumber, number > 0 else {
                return .passThrough
            }
            return begin(hit: hit, windowNumber: event.windowNumber, physicalRightNumber: number)
        case .leftDown:
            reset()
            guard event.controlPressed else { return .passThrough }
            return begin(hit: hit, windowNumber: event.windowNumber, physicalRightNumber: nil)
        case .rightUp:
            guard let current = pending, current.rightButton else { return .passThrough }
            pending = nil
            guard !event.controlPressed, event.physicalRightNumber == current.physicalRightNumber else {
                return .consume
            }
            return finish(current, hit: hit, windowNumber: event.windowNumber)
        case .leftUp:
            guard let current = pending, !current.rightButton else { return .passThrough }
            pending = nil
            return finish(current, hit: hit, windowNumber: event.windowNumber)
        }
    }

    private mutating func begin(
        hit: FoldedPanelInputHit,
        windowNumber: Int,
        physicalRightNumber: Int?
    ) -> FoldedPanelInputAction {
        guard !hit.busy, let itemID = hit.itemID, isEnabled(hit, rightButton: physicalRightNumber != nil) else {
            return .passThrough
        }
        pending = Pending(
            itemID: itemID,
            windowNumber: windowNumber,
            physicalRightNumber: physicalRightNumber
        )
        return .consume
    }

    /// Right-button uses the dedicated entry so a folded predicted-notch row can
    /// be verified without turning on Control-click or left-click. Existing
    /// callers that only set `itemEnabled` keep their previous right-click
    /// behavior through the fallback.
    private func isEnabled(_ hit: FoldedPanelInputHit, rightButton: Bool) -> Bool {
        rightButton ? (hit.rightClickEnabled || hit.itemEnabled) : hit.itemEnabled
    }

    private func finish(
        _ current: Pending,
        hit: FoldedPanelInputHit,
        windowNumber: Int
    ) -> FoldedPanelInputAction {
        guard current.windowNumber == windowNumber,
              !hit.busy,
              hit.itemID == current.itemID,
              isEnabled(hit, rightButton: current.rightButton) else {
            // The gesture left the tile, the row became invalid, or the panel
            // closed. The down was swallowed, so swallow the up too, but never
            // dispatch.
            return .consume
        }
        // Only the physical right-button path can select the synthetic
        // transport. A Control-click is still a showMenu intent, but its
        // origin excludes synthesized events.
        let origin: FoldedPanelActionOrigin = current.rightButton
            ? .tilePhysicalRightClick
            : .tileControlClick
        return .showMenu(itemID: current.itemID, origin: origin)
    }
}

/// Owns one AppKit local event monitor. It only sees events already delivered
/// to this application, so it never needs Input Monitoring permission.
@MainActor
final class FoldedPanelInputMonitor {
    private var token: Any?

    var isInstalled: Bool { token != nil }

    func install(_ handler: @escaping (NSEvent) -> NSEvent?) {
        remove()
        token = NSEvent.addLocalMonitorForEvents(
            matching: [.rightMouseDown, .rightMouseUp, .leftMouseDown, .leftMouseUp],
            handler: handler
        )
    }

    func remove() {
        if let token {
            NSEvent.removeMonitor(token)
        }
        token = nil
    }
}

@MainActor
final class FoldedPanelController: NSObject, NSWindowDelegate {
    struct PresentRefusal: Sendable, Equatable {
        var code: String
        var message: String
        var stage: FoldedPanelPresentStage = .present
    }

    private static let readBudget: Int = 15
    private static let sampleInterval: Duration = .milliseconds(55)
    private static let unconfirmedBudget: Duration = .milliseconds(1500)
    private static let confirmedWatchBudget: Duration = .seconds(60)

    let model = FoldedPanelModel()
    private let actionService: FoldedPanelActionService
    private var window: NotchPanelWindow?
    private var hostingView: NSHostingView<FoldedPanelView>?
    private var geometry: NotchPanelGeometry?
    /// The last frame this controller asked for. Used by the resize delegate to
    /// distinguish our own setFrame from AppKit/SwiftUI growing the window.
    private var lastProgrammaticFrame: NSRect?
    private var isApplyingFrame = false
    private var handoff = NotchPanelHandoff()
    /// The one explicit record of "an action left the app and its native
    /// surface is not proven closed". Every protective rule reads this state
    /// instead of re-deriving it from handoff phases at each call site.
    private(set) var surfaceHold: SurfaceHoldState = .none
    private var readTask: Task<Void, Never>?
    private var actionTask: Task<Void, Never>?
    private var isReading = false
    private var foldUnsettledRetry = FoldedPanelFoldUnsettledRetry()
    private var pendingFoldUnsettledRetry: DispatchWorkItem?
    private var framePinToken = 0
    /// Expansion state to restore after the read. Nil means the bar was
    /// already folded and must stay folded. The read itself runs folded; this
    /// flag only restores what the user had before pressing the button.
    private var readRestoreExpansion: Bool?
    /// The auto-collapse arming the user had before this read temporarily
    /// folded the bar. The temporary fold disarms; this snapshot is the only
    /// thing that may restore the user's own arming after the expansion — and
    /// only when nothing revoked it and no surface hold is pending.
    private var readArmingSnapshot: Bool?
    private var readArmingRevoked = false
    private var displaySuppressed = false
    private(set) var orderedAside = false
    private var suppressResign = false
    private var shownAt: ContinuousClock.Instant?
    private let clock = ContinuousClock()
    private var lastReportedWindowVisible = false
    private var dwellTimer: Timer?
    private var dwellPolicy = FoldedPanelDwellPolicy()
    private let tileRegistry = FoldedPanelTileRegistry()
    private var inputRouter = FoldedPanelInputRouter()
    /// Physical-right-click request tags keyed by the immutable handoff id.
    /// Non-physical activations have no entry and emit no new diagnostics.
    private var requestTags: [UUID: String] = [:]
    private let inputMonitor = FoldedPanelInputMonitor()

    var context: () -> FoldedPanelRequest? = { nil }
    var readSurfaceWindows: @MainActor (Int32) async -> SurfaceWindowSnapshot? = { pid in
        await Task.detached { MenuBarProbe.surfaceWindowSnapshot(forPID: pid) }.value
    }
    var setTemporaryCollapsed: (Bool) -> Bool = { _ in false }
    /// Accessibility trust is injected so the read refusal and arming-restore
    /// tests do not depend on the test runner's TCC state.
    var isAXTrusted: () -> Bool = { AXIsProcessTrusted() }
    /// The optional synthetic right-click setting. Default false: the app
    /// wires this to SettingsStore; without it a showMenu request on a target
    /// without AXShowMenu is refused exactly as before.
    var isSyntheticRightClickEnabled: () -> Bool = { false }
    /// Thread-safe mirror of the same setting, read by the sender on its
    /// background task at claim time. `SettingsStore` is main-actor state, so
    /// the coordinator mirrors every change here instead of reading it off-main.
    private var syntheticAuthorization = SyntheticRightClickAuthorization()
    /// Tokens of synthetic sends that have started and not yet settled.
    /// Turning the setting off revokes every token that is still unclaimed;
    /// a claimed token is never touched and settles through its worker.
    private(set) var pendingSyntheticTokens: Set<UUID> = []
    /// Process-instance check for clear condition (d). Injected because a unit
    /// test bundle is not always visible through NSRunningApplication.
    var processStatus: (SurfaceProcessIdentity) -> MenuBarItemCatalog.ProcessInstanceStatus = { identity in
        MenuBarItemCatalog.processInstanceStatus(
            pid: identity.pid,
            bundleID: identity.bundleID,
            launchDate: identity.launchDate
        )
    }
    /// The app's current auto-collapse arming, and the way to set it back.
    /// Only a read transaction may restore the snapshot it took; nothing else
    /// in the controller arms auto-collapse.
    var isAutoCollapseArmed: () -> Bool = { false }
    var onRestoreAutoCollapseArming: ((Bool) -> Void)?
    /// Fires on every surface-hold transition. `true` must disarm auto-collapse
    /// immediately: a hold can begin while the bar is already expanded and
    /// armed, with no fold-state change for the policy to see.
    var onSurfaceHoldChanged: ((Bool, String) -> Void)?
    /// Diagnostic event name plus a stable reason code. Never carries names,
    /// titles, identifiers, coordinates or menu content.
    var onPanelEvent: ((String, String) -> Void)?
    /// Counts-only read event (started/finished). The coordinator writes it to
    /// the event log without expanding it with user content.
    var onReadEvent: ((String, [String: JSONValue]) -> Void)?
    /// Structured geometry event. Only `panel_geometry_rejected` uses it; the
    /// payload is frames and display ids, never names or titles.
    var onPanelDiagnostic: ((String, [String: JSONValue]) -> Void)?
    var onOpenAccessibilitySettings: (() -> Void)?
    var onKeepExpanded: (() -> Void)?
    var onActivation: ((String) -> Void)?
    /// Called only by the explicit footer button. Startup, scanning and every
    /// send path use preflight only; this closure is the one place that may
    /// call `CGRequestPostEventAccess()`.
    var requestEventAccess: () -> Bool = {
        _ = CGRequestPostEventAccess()
        return CGPreflightPostEventAccess()
    }
    /// Injectable preflight used by the panel's tests and diagnostics.
    var isEventAccessTrusted: () -> Bool = { CGPreflightPostEventAccess() }
    /// Diagnostics-only event-synthesis state. Preflight is read only while the
    /// optional relay is enabled; with it off the answer is `notChecked` and no
    /// `CGPreflightPostEventAccess` call happens. The existing CGWindowList menu
    /// checks are unrelated safety behavior and are never skipped by this.
    func eventSynthesisDiagnostic(enabled: Bool) -> JSONValue {
        enabled ? .bool(isEventAccessTrusted()) : .string("notChecked")
    }
    /// Called after an unconfirmed hold is released on reveal. The app must
    /// disarm auto-collapse so closing the panel cannot fold a bar it did not
    /// prove closed.
    var onPreserveExpandedAfterUnconfirmedRelease: (() -> Void)?
    /// Event name plus a stable close/show reason code and our own window size.
    /// The coordinator expands it into the restricted window-event field set.
    var onWindowLifecycle: ((String, String, CGSize?) -> Void)?

    var hasPanel: Bool { window != nil }
    /// The current panel window size, for `lastPresent` in doctor. Nil when no
    /// window exists; it never contains user content or screen coordinates.
    var panelSize: CGSize? { window?.frame.size }
    var canRevealShelf: Bool { window != nil && !displaySuppressed }
    var isWindowVisible: Bool { window?.isVisible == true && !orderedAside }
    var isInputMonitorInstalled: Bool { inputMonitor.isInstalled }
    var hasActiveHandoff: Bool { handoff.generation != nil }
    /// True while an action's native surface is not proven closed. This is the
    /// single input for every protective rule (arming, read, close/finish).
    var hasSurfaceHold: Bool { surfaceHold.isPending }
    var isReadingItems: Bool { isReading }
    var isHoldingExpansion: Bool { handoff.holdsExpansion || isReading }
    var diagnosticOutcome: String {
        if handoff.generation != nil {
            switch handoff.phase {
            case .dispatched, .confirmed, .unconfirmed, .failed: return "unconfirmed"
            case .awaitingTarget, .preparing: return "loading"
            default: break
            }
        }
        switch model.state {
        case .permissionDenied: return "permissionDenied"
        case .needsSnapshot: return "needsSnapshot"
        case .ready: return "ready"
        case .failed: return "failed"
        case .idle: return "closed"
        case .loading: return "loading"
        }
    }
    var hasPendingRestoration: Bool {
        guard handoff.generation != nil else { return false }
        switch handoff.phase {
        case .dispatched, .confirmed, .unconfirmed, .failed: return true
        default: return false
        }
    }

    /// Maps the model state to the compact status size used while no icon grid
    /// is shown. The previous fixed 190pt fallback was taller than these states
    /// need, especially the one-line loading strip.
    private var statusKind: NotchPanelGridLayout.StatusKind {
        switch model.state {
        case .idle, .loading: return .loading
        case .needsSnapshot: return .needsSnapshot
        case .permissionDenied: return .permission
        case .failed, .ready: return .message
        }
    }

    func setDisplayEnabled(_ enabled: Bool) {
        displaySuppressed = !enabled
        if !enabled { close(reason: "disable") }
    }

    /// Tracks the independent synthetic right-click setting. Turning it off
    /// removes the explicit permission entry and revokes every synthetic request
    /// that has not claimed the dispatch gate yet. A claimed request is never
    /// revoked here: it must finish its paired up and install its hold.
    func setSyntheticRightClickEnabled(_ enabled: Bool) {
        syntheticAuthorization.set(enabled)
        if !enabled {
            // Gestures still resolving have no transport or pending token yet.
            // Leave their mirror revoked even if the switch is turned back on.
            syntheticAuthorization = SyntheticRightClickAuthorization()
            model.canRequestEventSynthesisPermission = false
            revokePendingRelays()
        }
    }

    private func revokePendingRelays() {
        for token in pendingSyntheticTokens {
            // A claimed pair must still finish and settle its surface hold.
            _ = AXDispatchBarrier.shared.cancel(token)
        }
    }

    @discardableResult
    func present(geometry: NotchPanelGeometry, context: FoldedPanelRequest) -> PresentRefusal? {
        refreshSurfaceHold()
        if handoff.generation != nil {
            return PresentRefusal(
                code: "handoffPending",
                message: L10n.t(
                    "菜单交接尚未结束；面板会保留当前状态。",
                    "A menu handoff is still pending; the shelf keeps its current state."
                )
            )
        }
        if isReading {
            return PresentRefusal(
                code: "reading",
                message: L10n.t(
                    "正在读取隐藏图标；请稍候。",
                    "Hidden icons are being read; please wait."
                )
            )
        }
        displaySuppressed = false
        self.geometry = geometry
        model.setAwaitingUserResolution(false)
        model.present(request: context)
        syncSurfaceHoldPresentation()
        presentSurfaceHoldNoticeIfNeeded()
        showWindow()
        startPermissionWatch()
        // Opening the shelf is an explicit user action. Reading the hidden
        // group is the only way the shelf becomes usable, so do it once
        // automatically instead of depending on a click that a nonactivating
        // panel may never receive. The read runs folded; the panel never
        // expands the bar on its own, and it never folds while a surface hold
        // is pending.
        if model.state == .needsSnapshot, !isReading, !hasSurfaceHold,
           handoff.generation == nil, isAXTrusted() {
            DispatchQueue.main.async { [weak self] in
                guard let self, self.window != nil, !self.isReading,
                      !self.hasSurfaceHold,
                      self.handoff.generation == nil,
                      self.model.state == .needsSnapshot,
                      self.isAXTrusted() else { return }
                self.beginRead()
            }
        }
        guard isWindowVisible else {
            stopDwellWatch()
            return PresentRefusal(
                code: "windowNotVisible",
                message: L10n.t(
                    "面板窗口没有显示出来；请重试或查看 doctor 的面板诊断。",
                    "The shelf window did not appear; try again or check the panel diagnostic in doctor."
                ),
                stage: .window
            )
        }
        return nil
    }

    @discardableResult
    func revealShelf() -> Bool {
        guard canRevealShelf, let window else { return false }
        // Reopening the shelf is the user's next look at an unconfirmed
        // handoff. Release only when the window baseline is readable and shows
        // no candidate; otherwise keep the hold and the manual restore entry.
        releaseUnconfirmedHandoffIfSafe()
        refreshSurfaceHold()
        displaySuppressed = false
        orderedAside = false
        window.level = .statusBar
        showWindow()
        syncSurfaceHoldPresentation()
        presentSurfaceHoldNoticeIfNeeded()
        window.orderFrontRegardless()
        window.makeKey()
        model.focusRevision += 1
        reportWindowVisibility(reason: "reveal")
        if FoldedPanelReadEntryPolicy.shouldReadOnReveal(
            itemsEmpty: model.items.isEmpty,
            needsSnapshot: model.state == .needsSnapshot,
            isReading: isReading,
            handoffActive: handoff.generation != nil,
            axTrusted: isAXTrusted(),
            surfaceHoldPending: hasSurfaceHold
        ) {
            beginRead()
        }
        return true
    }

    func restoreFold() {
        refreshSurfaceHold()
        if AXDispatchBarrier.shared.foldDecision() == .blocked {
            onPanelEvent?("panel_restore_refused", "foldGateBusy")
            model.canRestoreFold = true
            model.setAwaitingUserResolution(true)
            model.setMessage(
                L10n.t(
                    "图标动作仍在处理，完成前不能折叠；请稍候。",
                    "The icon action is still being processed; folding is unavailable until it finishes."
                ),
                code: "foldGateBusy"
            )
            showShelfWithoutFocus()
            return
        }

        // A previous fold attempt may fail after its handoff already ended.
        // The panel then keeps canRestoreFold and this button, with no
        // generation to finish.
        guard let id = handoff.generation else {
            guard model.canRestoreFold else { return }
            if setTemporaryCollapsed(true) {
                // This is the user's explicit fold (b). Only an applied fold
                // may clear the hold.
                clearSurfaceHold("explicitRestore")
                activationWasFoldFailed = false
                model.clearUnresolvedItem()
                model.setMessage(nil)
                dismissWindow(reason: "explicitRestore")
            } else {
                explicitRestoreFoldFailed()
            }
            return
        }

        // The user explicitly asked to fold. While a native surface is
        // unproven, attempt the fold first: it is clear condition (b), and a
        // failed fold must keep the hold. When no hold is pending the existing
        // transaction restoration runs unchanged.
        if surfaceHold.isPending {
            guard setTemporaryCollapsed(true) else {
                onPanelEvent?("panel_restore_refused", "foldFailed")
                finishHandoff(
                    id,
                    .userOverride,
                    reason: "explicitRestore",
                    dismissOnFinish: false
                )
                explicitRestoreFoldFailed()
                return
            }
            clearSurfaceHold("explicitRestore")
            finishHandoff(id, .finished, reason: "explicitRestore", keepExpanded: true)
            return
        }

        let owned = handoff.ownsExpansion
        guard owned else {
            // A hover-opened shelf did not own the expansion. Try the fold
            // before ending the transaction: if it fails, the panel and its
            // restore button must survive.
            if setTemporaryCollapsed(true) {
                finishHandoff(id, .finished, reason: "explicitRestore")
            } else {
                onPanelEvent?("panel_restore_refused", "foldFailed")
                finishHandoff(
                    id,
                    .userOverride,
                    reason: "explicitRestore",
                    dismissOnFinish: false
                )
                explicitRestoreFoldFailed()
            }
            return
        }
        finishHandoff(id, .finished, reason: "explicitRestore")
    }

    /// The restore entry could not fold. Keep the panel, its button and the
    /// honest message; the transaction is ended without folding.
    private func explicitRestoreFoldFailed() {
        activationWasFoldFailed = true
        model.canRestoreFold = true
        model.setMessage(Self.foldFailedMessage, code: "foldFailed")
        showShelfWithoutFocus()
    }

    func userOverride() {
        guard let id = handoff.generation else { return }
        finishHandoff(id, .userOverride, reason: "userOverride")
    }

    /// Explicit user retry for the row whose last action was invoked but could
    /// not be confirmed. This is a new user action: it ends the old handoff
    /// without folding or dismissing, then activates the same row once more.
    /// The AX barrier still serializes it; there is no automatic repeat.
    func retryUnresolvedItem() {
        guard let unresolvedID = model.unresolvedItemID else { return }
        // A retry is a new send. While the previous surface is unproven it is
        // refused before the old transaction is torn down, so the hold and the
        // unconfirmed row survive together.
        if refuseActionIfSurfaceHoldPending() { return }
        guard let item = model.items.first(where: { $0.id == unresolvedID }) else {
            endUnconfirmedHandoffPreservingExpansion(
                reason: "retryItemMissing",
                dismissingPanel: false
            )
            model.clearUnresolvedItem()
            model.markStale(
                L10n.t("图标列表已变化；请重新读取。", "The icon list changed; read again."),
                code: "retryItemMissing"
            )
            return
        }
        guard let savedIntent = model.intentForRetry(itemID: unresolvedID) else {
            endUnconfirmedHandoffPreservingExpansion(
                reason: "retryIntentUnknown",
                dismissingPanel: false
            )
            model.clearUnresolvedItem()
            model.setMessage(
                L10n.t(
                    "无法确定上次请求的操作；请重新选择图标操作。",
                    "The previous request's action is unknown; choose the icon action again."
                ),
                code: "retryIntentUnknown"
            )
            return
        }
        endUnconfirmedHandoffPreservingExpansion(reason: "retry", dismissingPanel: false)
        model.clearUnresolvedItem()
        // A retry is a new user request, not an automatic resend: the same
        // menu-open and barrier checks run again. Its origin can never select
        // the synthetic transport; a synthetic retry needs a new physical
        // right-click on the tile.
        activate(item, intent: savedIntent, origin: .retry)
    }

    /// Ends an unconfirmed handoff without folding, closing or dismissing the
    /// shelf. The bar stays expanded and the previous surface may still be
    /// open; the next activation is a new explicit user action, guarded by the
    /// same AX barrier and the menu-open check.
    private func releaseUnconfirmedHandoff() {
        guard let id = handoff.generation else { return }
        refreshSurfaceHold()
        pendingSyntheticTokens.remove(id)
        requestTags.removeValue(forKey: id)
        _ = AXDispatchBarrier.shared.cancel(id)
        surfaceUnavailableReason = nil
        surfaceBaseline = nil
        surfaceTarget = nil
        _ = handoff.finish(id, .userOverride)
        actionTask?.cancel()
        actionTask = nil
        model.isWorking = false
        model.activeItemID = nil
        activationWasFoldFailed = false
        activeIntent = .press
    }

    /// The one entry for ending a live transaction without proof that its
    /// native surface closed: the panel was closed, the row was retried, or the
    /// user switched to another row.
    ///
    /// Such an end must keep the bar expanded. `MenuBarProbe.hasOpenMenu()` only
    /// recognizes layer-101 menu windows and answers `false` for everything it
    /// does not know, so an unknown surface can never be treated as closed and
    /// a released hold must not leave the old auto-collapse arming behind.
    /// A proven close (`linkedClosed`) and an explicit user fold keep their own
    /// rules and never come through here.
    private func endUnconfirmedHandoffPreservingExpansion(
        reason: String,
        dismissingPanel: Bool
    ) {
        guard let id = handoff.generation else { return }
        let unproven = Self.abandoningUnprovenTransaction(phase: handoff.phase)
        if dismissingPanel {
            finishHandoff(id, .userOverride, reason: reason)
        } else {
            releaseUnconfirmedHandoff()
        }
        guard unproven else { return }
        // Keep the bar expanded even though the panel is gone: the old arming
        // may have come from a hover/CLI/settings expansion and must not fold a
        // bar whose native surface was never proven closed.
        preserveExpandedAfterUnconfirmedRelease()
        onPanelEvent?("panel_unconfirmed_abandoned", reason)
    }

    /// True for the phases in which an action may already have reached the
    /// target. Ending one of them without proof of closure must not re-arm
    /// auto-collapse; a proven close ends in `.finished`, which is not one.
    static func abandoningUnprovenTransaction(phase: NotchPanelHandoff.Phase) -> Bool {
        switch phase {
        case .dispatched, .confirmed, .unconfirmed:
            return true
        case .idle, .preparing, .awaitingTarget, .finished, .cancelled, .failed:
            return false
        }
    }

    /// Releases an unconfirmed hold only when the same process instance shows a
    /// fully readable window list with no layer-101 window and no candidate
    /// window relative to the pre-send baseline. This is conservative
    /// screening, not proof that the menu closed: it never folds by itself.
    @discardableResult
    func releaseUnconfirmedHandoffIfSafe() -> Bool {
        guard handoff.phase == .unconfirmed, let target = surfaceTarget else {
            return false
        }
        let baseline = surfaceBaseline
        switch processStatus(target) {
        case .exited:
            // Clear condition (d): the instance exited, so the surface cannot
            // exist any more. The stale transaction, unresolved row and hold
            // are settled together; the bar stays expanded.
            handleTargetProcessExited(target, reason: "processExited")
            return false
        case .unknown:
            // An unprovable identity is not proof of closure: keep the hold and
            // say so instead of releasing or pretending the app quit.
            onPanelEvent?("panel_unconfirmed_held", "processUnknown")
            model.setMessage(Self.processUnknownMessage, code: "processStateUnknown")
            syncSurfaceHoldPresentation()
            return false
        case .same:
            break
        }
        let barrierBusy = AXDispatchBarrier.shared.foldDecision() == .blocked
        let current = MenuBarProbe.surfaceWindowSnapshot(forPID: target.pid)
        let decision = FoldedPanelUnconfirmedReleasePolicy.decide(
            phaseIsUnconfirmed: true,
            barrierBusy: barrierBusy,
            processSame: true,
            baseline: baseline,
            current: current
        )
        guard case .release = decision else {
            if case .keep(let code) = decision {
                onPanelEvent?("panel_unconfirmed_held", code)
            }
            return false
        }
        releaseUnconfirmedHandoff()
        model.clearUnresolvedItem()
        model.setMessage(nil)
        preserveExpandedAfterUnconfirmedRelease()
        onPanelEvent?("panel_unconfirmed_released", "noCandidate")
        return true
    }

    /// Dedicated hand-off to the app's auto-collapse arming. The panel may be
    /// closed immediately afterwards, so a callback is stronger than setting a
    /// model flag that dismissWindow would reset.
    func preserveExpandedAfterUnconfirmedRelease() {
        onPreserveExpandedAfterUnconfirmedRelease?()
    }

    // MARK: - Surface hold (single explicit state)

    /// Drops the hold only when the target process instance provably exited
    /// (clear condition d). An unprovable identity (`.unknown`) is not an exit:
    /// the hold and the expansion stay, because the surface may still exist.
    func refreshSurfaceHold() {
        guard let hold = surfaceHold.hold else { return }
        switch processStatus(hold.target) {
        case .same, .unknown:
            return
        case .exited:
            handleTargetProcessExited(hold.target, reason: "processExited")
        }
    }

    /// Conservative settlement for a target that provably exited.
    ///
    /// Order matters, so no intermediate state can be read by the UI: the hold
    /// goes first, then the one transaction that belongs to this target ends
    /// without folding, then the unresolved item and message are cleared. A
    /// newer transaction for another target is never touched.
    private func handleTargetProcessExited(
        _ target: SurfaceProcessIdentity,
        reason: String
    ) {
        if surfaceHold.hold?.target == target {
            clearSurfaceHold("targetExited")
        }
        if let id = handoff.generation, surfaceTarget == target {
            // `.userOverride` never restores a fold. The panel stays visible
            // so the user sees the state change instead of a silent dismissal.
            finishHandoff(id, .userOverride, reason: reason, dismissOnFinish: false)
        }
        guard handoff.generation == nil else {
            // A newer transaction owns the panel; an old target's exit must
            // not clear its state.
            onPanelEvent?("panel_process_exited", "keptNewTransaction")
            return
        }
        if !surfaceHold.isPending {
            model.clearUnresolvedItem()
            model.setMessage(nil)
        }
        syncSurfaceHoldPresentation()
        onPanelEvent?("panel_process_exited", reason)
    }

    /// Sets the hold once the send outcome is not a definite "not sent".
    /// `.dispatched`/`.confirmed`/`.unconfirmed` are only entered on this same
    /// production path, so setting here covers all three phases too.
    ///
    /// One hold protects one unproven surface. If a hold is already pending it
    /// is never replaced by a second target: the first surface may still be
    /// open, and a new send while a hold is pending is refused before AX.
    private func beginSurfaceHold(
        _ target: SurfaceProcessIdentity,
        intent: FoldedPanelActionIntent,
        reason: String
    ) {
        guard !surfaceHold.isPending else {
            onPanelEvent?("panel_surface_hold_kept", "pending")
            return
        }
        surfaceHold = .pendingUnproven(
            SurfaceHold(target: target, intent: intent)
        )
        syncSurfaceHoldPresentation()
        onSurfaceHoldChanged?(true, reason)
    }

    /// The only clearing entry besides the four documented conditions. A
    /// handoff ending, a refusal, "keep expanded", safety or a disable never
    /// call this.
    private func clearSurfaceHold(_ reason: String) {
        guard surfaceHold.isPending else { return }
        surfaceHold = .none
        syncSurfaceHoldPresentation()
        onSurfaceHoldChanged?(false, reason)
    }

    private func syncSurfaceHoldPresentation() {
        model.canDeclareSurfaceClosed = surfaceHold.isPending
    }

    // MARK: - Send settlement

    /// Applies one send outcome to the hold and (only while the transaction is
    /// alive) to the transaction UI.
    ///
    /// `transactionAlive` must be evaluated by the caller immediately after the
    /// AX/CG call returns. A cancellation that raced the send cannot erase the
    /// hold: `.sent`/`.maybeSent` always begin it, and only then is the UI
    /// transaction's liveness consulted.
    func settleSendOutcome(
        _ outcome: FoldedPanelSendOutcome,
        itemID: String,
        identity: SurfaceProcessIdentity,
        intent: FoldedPanelActionIntent,
        transactionAlive: Bool
    ) -> FoldedPanelSendSettlement {
        let unproven: Bool
        switch outcome {
        case .sent:
            unproven = true
            beginSurfaceHold(identity, intent: intent, reason: "sent")
        case .maybeSent(let code, _):
            unproven = true
            onPanelEvent?("panel_activation_unconfirmed", code)
            beginSurfaceHold(identity, intent: intent, reason: "maybeSent")
        case .notSent:
            unproven = false
        }
        guard transactionAlive else {
            guard unproven else { return .orphanedNotSent }
            settleOrphanedSend(itemID: itemID, intent: intent, outcome: outcome)
            return .orphanedUnproven
        }
        return unproven ? .observing : .failedNotSent
    }

    /// The production settlement order. The send may have claimed the dispatch
    /// gate; the hold is recorded first, then the gate is released. The barrier
    /// therefore stays `.blocked` for the whole window between the AX/CG call
    /// returning and the hold existing, which is the race this closes.
    private func settleClaimedSend(
        _ execution: FoldedPanelSendExecution,
        token: UUID,
        itemID: String,
        identity: SurfaceProcessIdentity,
        intent: FoldedPanelActionIntent,
        transactionAlive: Bool
    ) -> FoldedPanelSendSettlement {
        let settlement = settleSendOutcome(
            execution.outcome,
            itemID: itemID,
            identity: identity,
            intent: intent,
            transactionAlive: transactionAlive
        )
        actionService.settleBarrier(
            token: token,
            outcome: execution.outcome,
            claimed: execution.barrierClaimed
        )
        return settlement
    }

    /// Conservative settlement for a send that outlived its transaction.
    ///
    /// The stale handoff is never finished here (its generation may already be
    /// gone or replaced). The hold is already set; this only adds the
    /// unconfirmed notice when no newer transaction owns the panel, and always
    /// records the event.
    private func settleOrphanedSend(
        itemID: String,
        intent: FoldedPanelActionIntent,
        outcome: FoldedPanelSendOutcome
    ) {
        onPanelEvent?("panel_unconfirmed_orphaned", "transactionEndedBeforeSendReturned")
        guard handoff.generation == nil else {
            // A new generation owns the panel now. Protection first (the hold
            // is set), but its UI must not be overwritten by the old action.
            return
        }
        let note: String?
        if case .maybeSent(_, let message) = outcome {
            note = message
        } else {
            note = nil
        }
        model.setScopedUnresolved(itemID: itemID, intent: intent)
        model.setMessage(sentMessage(note: note), code: "surfaceHoldPending")
        syncSurfaceHoldPresentation()
    }

    /// A shelf opened while a hold is pending must say why it did not read,
    /// instead of silently skipping the automatic read and showing the generic
    /// "read once when it opens" copy.
    private func presentSurfaceHoldNoticeIfNeeded() {
        guard surfaceHold.isPending, model.state == .needsSnapshot else { return }
        model.setMessage(Self.surfaceHoldReadMessage, code: "readSurfaceHoldPending")
    }

    /// Clear condition (b), confirmed only after the user's own fold actually
    /// reached the engine. A failed fold keeps the hold.
    func userFoldDidApply(reason: String) {
        clearSurfaceHold(reason)
    }

    /// Clear condition (c): the user explicitly states the native surface is
    /// closed. This is the only manual way to make reading and folding
    /// available again while a surface is unproven.
    func declareNativeSurfaceClosed() {
        guard surfaceHold.isPending else { return }
        clearSurfaceHold("userDeclaredClosed")
        if handoff.generation != nil {
            releaseUnconfirmedHandoff()
        }
        model.clearUnresolvedItem()
        model.setMessage(
            L10n.t(
                "已记录原生界面关闭；可以重新读取或恢复折叠。",
                "Recorded the native surface as closed; reading and folding are available again."
            ),
            code: "surfaceHoldCleared"
        )
        onPanelEvent?("panel_surface_hold_cleared", "userDeclaredClosed")
        showShelfWithoutFocus()
    }

    /// The only entry that may reveal the explicit permission button. It
    /// re-reads the live setting at display time: a resolution that started
    /// while the relay was on can finish after the user turned it off, and it
    /// must not bring the button back.
    private func showEventSynthesisPermissionEntry() {
        guard isSyntheticRightClickEnabled(), !displaySuppressed else {
            model.canRequestEventSynthesisPermission = false
            return
        }
        model.canRequestEventSynthesisPermission = true
        onPanelEvent?(FoldedPanelDiagnostics.eventAccessRefusedEvent, "explicitRequestAvailable")
    }

    /// The only entry that may request event-synthesis permission. It is
    /// called by the footer's explicit button, after a physical right-click
    /// was refused with `eventAccessDenied`. It never replays the original
    /// gesture: the user must right-click the tile again.
    func requestEventSynthesisPermission() {
        // The button may have been created by an older resolution. Check the
        // live setting and the panel's enabled state again inside the callback:
        // either one failing refuses before CGRequestPostEventAccess.
        guard isSyntheticRightClickEnabled(), !displaySuppressed else {
            model.canRequestEventSynthesisPermission = false
            onPanelEvent?(FoldedPanelDiagnostics.eventAccessRefusedEvent, "refusedSettingOff")
            return
        }
        onPanelEvent?(FoldedPanelDiagnostics.eventAccessRefusedEvent, "explicitButton")
        model.canRequestEventSynthesisPermission = false
        let granted = requestEventAccess()
        if granted {
            model.setMessage(
                L10n.t(
                    "已获得事件合成权限；请重新右键该图标。",
                    "Event-synthesis permission is granted; right-click the icon again."
                ),
                code: "eventAccessGranted"
            )
            onPanelEvent?(FoldedPanelDiagnostics.eventAccessRefusedEvent, "granted")
        } else {
            model.setMessage(
                L10n.t(
                    "未获得事件合成权限；仍可在目标屏幕的菜单栏手动打开。",
                    "Event-synthesis permission was not granted; you can still open it manually in the target display's menu bar."
                ),
                code: "eventAccessDenied"
            )
            onPanelEvent?(FoldedPanelDiagnostics.eventAccessRefusedEvent, "denied")
        }
        showShelfWithoutFocus()
    }

    /// Refuses a new icon action while an unproven native surface is pending.
    ///
    /// A second send could open a second native surface while the first one is
    /// still unproven, and one hold cannot remember both. The conservative
    /// trade-off is to refuse before AX: no handoff begins, no barrier token is
    /// claimed and no action is sent. The footer keeps both exits reachable
    /// ("I closed the native surface" and the explicit fold).
    @discardableResult
    private func refuseActionIfSurfaceHoldPending(request: String? = nil) -> Bool {
        refreshSurfaceHold()
        guard surfaceHold.isPending else { return false }
        refuse("surfaceHoldBlocksNewAction", request: request)
        model.canRestoreFold = true
        model.setMessage(
            Self.surfaceHoldBlocksNewActionMessage,
            code: "surfaceHoldBlocksNewAction"
        )
        syncSurfaceHoldPresentation()
        showShelfWithoutFocus()
        return true
    }

    private func finishReadArmingRestore() {
        let snapshot = readArmingSnapshot
        let revoked = readArmingRevoked
        readArmingSnapshot = nil
        readArmingRevoked = false
        guard snapshot != nil || revoked else { return }
        // The temporary fold already disarmed. Never re-arm while a surface is
        // unproven or after the user/safety took the decision away from the
        // read transaction.
        if revoked || surfaceHold.isPending {
            onRestoreAutoCollapseArming?(false)
        } else if let snapshot {
            onRestoreAutoCollapseArming?(snapshot)
        }
    }

    private func revokeReadArmingRestore() {
        guard readArmingSnapshot != nil else { return }
        readArmingRevoked = true
    }

    func close(reason: String) {
        if reason == "disable" {
            // Suppression must be in place even when the caller went straight
            // to close: a late observation must not re-show a disabled panel.
            displaySuppressed = true
            model.canRequestEventSynthesisPermission = false
            revokePendingRelays()
        }
        if window == nil, handoff.generation == nil, !isReading {
            stopDwellWatch()
            return
        }
        refreshSurfaceHold()
        let safety = ["quit", "screen", "sleep", "engine", "safe-mode", "space"].contains(reason)
        let userFold = reason == "collapse"
        if let id = handoff.generation {
            if safety {
                finishHandoff(id, .safety, reason: reason)
            } else if userFold {
                // The user asked to fold while a native surface may be open.
                // End the handoff without a second engine call; the caller is
                // already collapsing. The hold is cleared by (b) only after the
                // engine proves the fold applied.
                finishHandoff(id, .userOverride, reason: reason)
            } else if handoff.phase == .dispatched || handoff.phase == .confirmed || handoff.phase == .unconfirmed {
                if handoff.ownsExpansion {
                    if hasPanel { orderAside() }
                    model.canRestoreFold = true
                    model.setAwaitingUserResolution(true)
                    model.setMessage(
                        L10n.t(
                            "图标动作可能已发出；确认原生界面后可恢复折叠。",
                            "The icon action may have been sent; restore folding after checking the native surface."
                        ),
                        code: "actionUnconfirmed"
                    )
                    return
                }
                endUnconfirmedHandoffPreservingExpansion(reason: reason, dismissingPanel: true)
            } else {
                finishHandoff(id, .cancelled, reason: reason)
            }
        }
        readTask?.cancel()
        readTask = nil
        if safety { revokeReadArmingRestore() }
        if let restore = readRestoreExpansion {
            // Never fold an unproven surface just to restore the read's entry
            // state; expanding is safe.
            if restore == false || !surfaceHold.isPending {
                _ = setTemporaryCollapsed(restore)
            }
        }
        readRestoreExpansion = nil
        isReading = false
        finishReadArmingRestore()
        if safety { model.invalidateSnapshot() }
        dismissWindow(reason: reason)
    }

    private var surfaceUnavailableReason: NativeSurfaceUnavailableReason?
    private var surfaceBaseline: SurfaceWindowSnapshot?
    private var surfaceTarget: SurfaceProcessIdentity?
    /// Last synthetic transport outcome, reduced to stable enum values. Read
    /// by `doctor`; never contains coordinates or window ids.
    private(set) var lastSyntheticDiagnostic: String?
    private var activationWasFoldFailed = false
    private var activeIntent: FoldedPanelActionIntent = .press
    private var permissionTimer: Timer?

    init(actionService: FoldedPanelActionService = FoldedPanelActionService()) {
        self.actionService = actionService
        super.init()
        model.onReadComplete = { [weak self] in self?.handleReadComplete() }
        model.onEvent = { [weak self] event, details in
            self?.onReadEvent?(event, details)
        }
        actionService.onGeometryRejected = { [weak self] rejection in
            // Called from the action task. The event log is thread-safe, but the
            // controller and its sink are main-actor state.
            Task { @MainActor [weak self] in
                self?.onPanelDiagnostic?(
                    FoldedPanelDiagnostics.geometryRejectedEvent,
                    FoldedPanelDiagnostics.geometryRejectedDetails(rejection)
                )
            }
        }
    }

    private func finishRead() {
        readTask?.cancel()
        readTask = nil
        isReading = false
        if let restore = readRestoreExpansion {
            // Restoring the entry expansion is always safe; restoring a fold
            // while a surface is unproven is not.
            if restore == false || !surfaceHold.isPending {
                _ = setTemporaryCollapsed(restore)
            }
        }
        readRestoreExpansion = nil
        finishReadArmingRestore()
        showWindow()
    }

    /// The one honest message for a fold that did not happen. It is used by the
    /// handoff finish path, the no-generation retry path and failActivation.
    private static var foldFailedMessage: String {
        L10n.t(
            "未能恢复折叠，菜单栏保持展开。",
            "Could not restore folding; the bar stays expanded."
        )
    }

    /// Reading needs the folded layout. While a native surface is unproven the
    /// read is refused; the footer offers the explicit "I closed the native
    /// surface" entry, which clears the hold and makes the read possible again.
    private static var surfaceHoldReadMessage: String {
        L10n.t(
            "原生界面可能仍打开；确认已关闭后再读取。",
            "A native surface may still be open; confirm it is closed before reading again."
        )
    }

    private static var surfaceHoldFoldBlockedMessage: String {
        L10n.t(
            "原生界面可能仍打开；未折叠菜单栏。确认已关闭后可恢复折叠。",
            "A native surface may still be open, so the bar was not folded. Confirm it is closed to restore folding."
        )
    }

    /// `.unknown` identity is not an exit. The copy must not claim the target
    /// quit; it names the unprovable state and the safe outcome.
    private static var processUnknownMessage: String {
        L10n.t(
            "无法确认目标进程状态；菜单栏保持展开。确认原生界面已关闭或折叠菜单栏后再继续。",
            "The target process state cannot be confirmed; the menu bar stays expanded. Confirm the native surface is closed or fold the menu bar before continuing."
        )
    }

    /// Refusal for a second icon action while one native surface is unproven.
    /// The footer keeps the explicit "I closed the native surface" entry and
    /// the explicit fold; nothing here sends AX.
    private static var surfaceHoldBlocksNewActionMessage: String {
        L10n.t(
            "上一个图标的原生界面可能仍打开；请先确认已关闭（或折叠菜单栏）后再打开其他图标。",
            "The previous icon's native surface may still be open; confirm it is closed (or fold the menu bar) before opening another icon."
        )
    }

    private func handleReadComplete() {
        guard isReading else { return }
        finishRead()
        // The read ran folded, then finishRead restored the state the user had
        // before pressing the button. Re-project the cached rows from that real
        // current state: an expanded bar keeps direct actions, a folded bar
        // says "briefly expands". A failed read keeps its message.
        if model.state == .ready, let request = context() {
            model.present(request: request)
            showWindow()
        }
    }

    private func beginRead(isAutoRetry: Bool = false) {
        if !isAutoRetry {
            pendingFoldUnsettledRetry?.cancel()
            pendingFoldUnsettledRetry = nil
            foldUnsettledRetry.resetForManualRead()
        }
        guard !isReading else {
            onPanelEvent?("panel_unavailable", "reading")
            model.setMessage(
                L10n.t("正在读取隐藏图标；请稍候。", "Hidden icons are being read; please wait."),
                code: "reading"
            )
            return
        }
        guard handoff.generation == nil else {
            onPanelEvent?("panel_unavailable", "handoffPending")
            emitReadNotStarted("handoffPending")
            model.setMessage(L10n.t(
                "菜单交接尚未结束；完成前不能重新读取。",
                "A menu handoff is still pending; reading is unavailable until it finishes."
            ), code: "readHandoffPending")
            return
        }
        guard isAXTrusted() else {
            onPanelEvent?("panel_unavailable", "permissionDenied")
            emitReadNotStarted("permissionDenied")
            model.setPermissionDenied()
            return
        }
        guard let initial = context() else {
            onPanelEvent?("panel_unavailable", "noContextOnRead")
            emitReadNotStarted("noContext")
            model.setMessage(L10n.t(
                "无法读取菜单栏几何，未展开读取。",
                "The menu bar geometry could not be read; nothing was expanded or read."
            ), code: "readNoContext")
            return
        }
        refreshSurfaceHold()
        if FoldedPanelSurfaceHoldPolicy.blocksRead(
            holdPending: hasSurfaceHold,
            collapsed: initial.collapsed
        ) {
            // Reading expanded cannot see the hidden group, and folding is
            // exactly what the hold forbids. Refuse with the manual clear entry
            // instead of folding or returning a fake empty result.
            onPanelEvent?("panel_unavailable", "surfaceHoldPending")
            emitReadNotStarted("surfaceHoldPending")
            model.canRestoreFold = true
            model.setMessage(Self.surfaceHoldReadMessage, code: "readSurfaceHoldPending")
            syncSurfaceHoldPresentation()
            showShelfWithoutFocus()
            return
        }
        isReading = true
        readRestoreExpansion = nil
        readArmingSnapshot = nil
        readArmingRevoked = false
        if !initial.collapsed {
            // Reading must sample the hidden group while it is actually folded.
            // The old protocol expanded first and then asked which icons sat
            // left of the arrow; in the expanded layout every hidden icon is
            // visible, so the candidate set was structurally empty.
            // The temporary fold disarms auto-collapse; remember what the user
            // had so finishRead can restore only that.
            readArmingSnapshot = isAutoCollapseArmed()
            guard setTemporaryCollapsed(true) else {
                isReading = false
                readRestoreExpansion = nil
                readArmingSnapshot = nil
                onPanelEvent?("panel_unavailable", "foldFailed")
                emitReadNotStarted("foldFailed")
                failActivation(
                    L10n.t("未能临时折叠菜单栏。", "Could not temporarily fold the menu bar."),
                    code: "readFoldFailed"
                )
                return
            }
            readRestoreExpansion = false
        }
        readTask?.cancel()
        readTask = Task { [weak self] in
            guard let self else { return }
            var live: FoldedPanelRequest?
            for _ in 0..<Self.readBudget {
                guard !Task.isCancelled else { return }
                if let candidate = self.context(), candidate.collapsed,
                   let separator = candidate.separator,
                   separator.width > 1000 {
                    live = candidate
                    break
                }
                try? await Task.sleep(for: Self.sampleInterval)
            }
            guard !Task.isCancelled, let live else {
                self.onPanelEvent?("panel_unavailable", "foldUnsettled")
                self.emitReadNotStarted("foldUnsettled")
                self.model.setFailure(
                    Self.foldForReadMessage(),
                    code: "readFoldUnsettled"
                )
                self.finishRead()
                if !isAutoRetry, self.foldUnsettledRetry.takeAutomaticRetry() {
                    self.scheduleFoldUnsettledRetry()
                }
                return
            }
            self.model.readHiddenGroup(request: live)
            // Apply the compact loading strip while the scans run. The panel
            // was opened at the 148 pt needs-snapshot size; leaving it there
            // made a normal read look like a tall empty panel.
            self.showWindow()
        }
    }

    private func scheduleFoldUnsettledRetry() {
        pendingFoldUnsettledRetry?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.window != nil, !self.isReading,
                  self.handoff.generation == nil,
                  AXIsProcessTrusted() else { return }
            self.pendingFoldUnsettledRetry = nil
            self.beginRead(isAutoRetry: true)
        }
        pendingFoldUnsettledRetry = work
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(300), execute: work)
    }

    /// Every "the read never started" path is logged with the same stable
    /// counts-only field set as a finished read, so a missing panel_read_*
    /// pair can never again be mistaken for "no attempt".
    private func emitReadNotStarted(_ reason: String, detail: String? = nil) {
        onReadEvent?(
            FoldedPanelDiagnostics.readFinishedEvent,
            FoldedPanelDiagnostics.readDetails(
                verdict: "notStarted",
                reason: detail.map { "\(reason).\($0)" } ?? reason
            )
        )
    }

    /// Production entry points (view tiles, local right-click router, retry)
    /// all live in this file, so `activate` stays private; the DEBUG seam above
    /// is the only external entry and cannot ship in a release build.
    ///
    /// `controlReport` is the control (CLI) surface's one-shot reporter. It is
    /// not a parallel path: the same function, checks, barrier claim, send and
    /// settlement run either way; the report only observes the outcome. It is
    /// called exactly once and never influences the pipeline.
    private func activate(
        _ item: FoldedPanelItem,
        intent: FoldedPanelActionIntent = .press,
        origin: FoldedPanelActionOrigin = .tilePress,
        controlReport: ((FoldedPanelControlOutcome) -> Void)? = nil
    ) {
        let activationID = UUID()
        let request = origin == .tilePhysicalRightClick
            ? FoldedPanelDiagnostics.requestTag(activationID)
            : nil
        if let request {
            emitRoute(
                request: request,
                reason: "physicalRightClick",
                outcome: "routed"
            )
        }
        func report(_ outcome: FoldedPanelControlOutcome) {
            controlReport?(outcome)
        }
        if refuseActionIfSurfaceHoldPending(request: request) {
            report(.refused(
                code: "surfaceHoldBlocksNewAction",
                message: Self.surfaceHoldBlocksNewActionMessage
            ))
            return
        }
        if handoff.generation != nil {
            let canSupersede = FoldedPanelActivationPolicy.canSupersedeUnresolved(
                unresolvedItemID: model.unresolvedItemID,
                awaitsUserResolution: model.awaitsUserResolution,
                targetItemID: item.id
            )
            if canSupersede {
                endUnconfirmedHandoffPreservingExpansion(
                    reason: "superseded",
                    dismissingPanel: false
                )
                model.clearUnresolvedItem()
            } else {
                refuse("handoffPending", request: request)
                let message = L10n.t(
                    "菜单交接尚未结束；不会同时发送第二个动作。",
                    "A menu handoff is still pending; no second action is sent."
                )
                model.setMessage(message)
                report(.refused(code: "handoffPending", message: message))
                return
            }
        }
        guard !isReading else {
            refuse("reading", request: request)
            let message = L10n.t(
                "正在读取图标；读取完成后再试。",
                "Icons are being read; try again when the read finishes."
            )
            model.setMessage(message)
            report(.refused(code: "reading", message: message))
            return
        }
        guard item.allowsActivation(intent: intent, origin: origin) else {
            refuse(item.canActReasonCode, request: request)
            let message = item.unavailableReason ?? L10n.t(
                "该项当前不可打开。",
                "This item cannot be opened right now."
            )
            model.setMessage(message)
            report(.refused(code: item.canActReasonCode, message: message))
            return
        }
        guard let initial = context() else {
            refuse("noContext", request: request)
            let message = L10n.t(
                "无法读取菜单栏几何；请重新读取。",
                "The menu bar geometry could not be read; read again."
            )
            model.markStale(message)
            report(.refused(code: "noContext", message: message))
            return
        }
        guard model.canAct(item, request: initial) else {
            refuse("stale", request: request)
            let message = L10n.t("图标列表已变化；请重新读取。", "The icon list changed; read again.")
            model.markStale(message)
            report(.refused(code: "stale", message: message))
            return
        }
        let id = activationID
        guard handoff.begin(id) else {
            report(.refused(
                code: "handoffPending",
                message: L10n.t(
                    "菜单交接尚未结束；不会同时发送第二个动作。",
                    "A menu handoff is still pending; no second action is sent."
                )
            ))
            return
        }
        activeIntent = intent
        let owns = initial.collapsed
        if let request { requestTags[id] = request }
        guard AXDispatchLifecycle.shared.begin(id) else {
            finishHandoff(id, .cancelled, reason: "gateBusy")
            failActivation(
                L10n.t(
                    "另一个图标动作仍在处理；未发送新的动作。",
                    "Another icon action is still in progress; nothing new was sent."
                ),
                code: "gateBusy",
                request: request
            )
            report(.refused(
                code: "gateBusy",
                message: L10n.t(
                    "另一个图标动作仍在处理；未发送新的动作。",
                    "Another icon action is still in progress; nothing new was sent."
                )
            ))
            return
        }
        model.activeItemID = item.id
        model.setActionsEnabled(false)
        model.setAwaitingUserResolution(false)
        model.setMessage(L10n.t("正在核对目标并准备展开…", "Checking the target before expanding…"))
        let syntheticRightClickEnabled = isSyntheticRightClickEnabled()
        let authorization = syntheticAuthorization
        model.canRequestEventSynthesisPermission = false

        let control = controlReport == nil ? nil : controlActionRecord
        actionTask?.cancel()
        actionTask = Task { [weak self] in
            guard let self else { return }
            @MainActor func stillCurrent() -> Bool {
                if self.current(id) { return true }
                if let control, self.controlActionRecord == control {
                    self.abandonControlAction(reason: "cancelledBeforeSend")
                }
                return false
            }
            guard stillCurrent() else { return }
            let service = self.actionService
            var live = initial
            if owns && !self.setTemporaryCollapsed(false) {
                guard stillCurrent() else { return }
                self.finishHandoff(id, .failed, reason: "expandFailed")
                let message = L10n.t("未能临时展开菜单栏。", "Could not temporarily expand the menu bar.")
                self.failActivation(message, code: "expandFailed", request: request)
                report(.refused(code: "expandFailed", message: message))
                return
            }
            // A planned expansion is not one we own. In particular, closing
            // a queued request must not issue a spurious restore.
            guard stillCurrent(), self.handoff.awaitTarget(id, ownsExpansion: owns) else { return }
            if owns {
                var settled: FoldedPanelRequest?
                for _ in 0..<Self.readBudget {
                    guard stillCurrent() else { return }
                    if let candidate = self.context(), candidate.hiddenBoundary != nil {
                        settled = candidate
                        break
                    }
                    try? await Task.sleep(for: Self.sampleInterval)
                }
                guard stillCurrent() else { return }
                guard let settled else {
                    let failure = self.context()?.hiddenBoundaryFailure
                    let code = failure?.rawValue ?? "layoutUnsettled"
                    self.finishHandoff(id, .failed, reason: code)
                    let message = Self.hiddenBoundaryMessage(failure)
                    self.failActivation(message, code: code, request: request)
                    controlReport?(.refused(
                        code: code,
                        message: message
                    ))
                    return
                }
                live = settled
            }
            guard let boundary = live.hiddenBoundary else {
                let failure = live.hiddenBoundaryFailure
                let code = failure?.rawValue ?? "noBoundary"
                self.finishHandoff(id, .failed, reason: code)
                let message = Self.hiddenBoundaryMessage(failure)
                self.failActivation(message, code: code, request: request)
                controlReport?(.refused(
                    code: code,
                    message: message
                ))
                return
            }
            let settledRequest = live
            func resolve() async -> FoldedPanelTargetResolution {
                await Task.detached {
                    await service.resolveStable(
                        item: item, request: settledRequest, boundary: boundary,
                        intent: intent, origin: origin,
                        syntheticRightClickEnabled: syntheticRightClickEnabled
                    )
                }.value
            }
            var resolution = await resolve()
            guard stillCurrent() else { return }
            if case .notReturned = resolution {
                // The target is readable but its frame has not returned to the
                // bar yet. Retry the read-only resolution at 55 ms for up to
                // 0.8 s; never send a different action.
                let returnDeadline = self.clock.now.advanced(by: .milliseconds(800))
                while self.clock.now < returnDeadline {
                    guard stillCurrent() else { return }
                    try? await Task.sleep(for: .milliseconds(55))
                    guard stillCurrent() else { return }
                    resolution = await resolve()
                    if case .notReturned = resolution {
                        continue
                    }
                    break
                }
            }
            guard stillCurrent() else { return }
            if case .ready(let target) = resolution,
               target.transport == .syntheticRightClick, !authorization.isEnabled {
                resolution = .blocked(
                    code: "syntheticDisabled",
                    message: FoldedPanelActionCopy.syntheticGateFailure("syntheticDisabled")
                )
            }
            switch resolution {
            case .blocked(let code, let message):
                let plan = FoldedPanelRefusalExpansion.plan(code: code, ownsExpansion: owns)
                self.finishHandoff(
                    id,
                    .failed,
                    reason: code,
                    keepExpanded: plan.keepsExpanded
                )
                self.failActivation(
                    message,
                    code: code,
                    keepExpandedAvailable: plan.offersKeepExpanded,
                    request: request
                )
                controlReport?(.refused(
                    code: code,
                    message: message
                ))
            case .retry(let code, let message), .notReturned(let code, let message):
                self.finishHandoff(id, .failed, reason: code)
                self.failActivation(message, code: code, request: request)
                controlReport?(.refused(
                    code: code,
                    message: message
                ))
            case .ready(let target):
                let token = id
                // Keep the handoff cancellable until both baselines return.
                // Order out only a resolved right click, never a rejected tile.
                if origin == .tilePhysicalRightClick { self.orderAside() }
                if target.transport == .syntheticRightClick {
                    self.pendingSyntheticTokens.insert(token)
                    self.model.setMessage(FoldedPanelActionCopy.syntheticSendInProgress)
                    self.onPanelEvent?(
                        FoldedPanelDiagnostics.syntheticSendEvent,
                        "prepared.syntheticRightClick"
                    )
                }
                let observer = AXMenuSurfaceObserver(service: service)
                let start = await observer.start(target: target)
                guard stillCurrent() else { return }
                let baseline = await self.readSurfaceWindows(target.pid)
                guard stillCurrent() else { return }
                if origin == .tilePhysicalRightClick {
                    let refusal: String?
                    if !self.model.isCurrentSnapshot(item) {
                        refusal = "stale"
                    } else if !self.orderedAside || self.window?.isVisible == true {
                        refusal = "panelVisible"
                    } else if let fresh = self.context(), fresh.hiddenBoundary == boundary,
                              FoldedPanelModel.topologyKey(fresh) == item.topology,
                              fresh.bands.sorted(by: { $0.displayID < $1.displayID }) ==
                              target.bands.sorted(by: { $0.displayID < $1.displayID }) {
                        refusal = nil
                    } else {
                        refusal = "topologyChanged"
                    }
                    if let code = refusal {
                        let message = FoldedPanelActionCopy.syntheticGateFailure(code)
                        self.finishHandoff(id, .failed, reason: code)
                        self.failActivation(message, code: code, request: request)
                        return
                    }
                }
                guard stillCurrent(), self.handoff.dispatch(id) else { return }
                let surfaceToken: String?
                switch start {
                case .observing(let token):
                    surfaceToken = token
                    self.surfaceUnavailableReason = nil
                case .unavailable(let reason):
                    surfaceToken = nil
                    self.surfaceUnavailableReason = reason
                    self.onPanelEvent?("panel_surface_unavailable", reason.rawValue)
                }
                let identity = SurfaceProcessIdentity(
                    pid: target.pid,
                    bundleID: target.bundleID,
                    launchDate: target.launchDate
                )
                self.surfaceTarget = identity
                self.surfaceBaseline = baseline
                self.onPanelEvent?(
                    FoldedPanelDiagnostics.activationBudgetEvent,
                    FoldedPanelDiagnostics.activationBudgetReason
                )
                let syntheticAtSend = self.isSyntheticRightClickEnabled()
                let execution = await Task.detached {
                    service.send(
                        target,
                        token: token,
                        syntheticRightClickEnabled: syntheticAtSend,
                        syntheticAuthorization: { authorization.isEnabled }
                    )
                }.value
                self.pendingSyntheticTokens.remove(token)
                // The AX/CG call may already have been claimed when the
                // transaction was cancelled (panel closed, keep-expanded,
                // safety end). The hold is taken from the send outcome itself,
                // before the liveness check, so a cancellation that raced the
                // send cannot erase the protection. The dispatch gate stays
                // claimed until this settlement has recorded the hold.
                let settlement = self.settleClaimedSend(
                    execution,
                    token: token,
                    itemID: item.id,
                    identity: identity,
                    intent: intent,
                    transactionAlive: !Task.isCancelled && self.current(id)
                )
                if let request {
                    self.onPanelDiagnostic?(
                        FoldedPanelDiagnostics.requestEvent,
                        Self.sendDetails(
                            request: request,
                            transport: execution.transport,
                            action: target.action,
                            outcome: execution.outcome,
                            hold: self.surfaceHold.isPending
                        )
                    )
                }
                switch settlement {
                case .orphanedUnproven, .orphanedNotSent:
                    // The transaction is gone; finishHandoff/failActivation
                    // must not be called on its old generation. The hold and
                    // the unconfirmed notice were already settled.
                    controlReport?(.completed(
                        intent: intent,
                        transport: execution.transport,
                        action: target.action,
                        send: execution.outcome,
                        surfaceHold: self.surfaceHold.isPending
                    ))
                    return
                case .failedNotSent:
                    guard case .notSent(let code, let message) = execution.outcome else { return }
                    // The send event already recorded notSent. Do not emit a
                    // second panel_request conclusion here; keep the legacy
                    // refusal event and UI unchanged.
                    let plan = FoldedPanelRefusalExpansion.plan(code: code, ownsExpansion: owns)
                    self.finishHandoff(id, .failed, reason: code, keepExpanded: plan.keepsExpanded)
                    if code == "eventAccessDenied", execution.transport == .syntheticRightClick {
                        self.showEventSynthesisPermissionEntry()
                    }
                    self.failActivation(
                        message,
                        code: code,
                        keepExpandedAvailable: plan.offersKeepExpanded
                    )
                    controlReport?(.completed(
                        intent: intent,
                        transport: execution.transport,
                        action: target.action,
                        send: execution.outcome,
                        surfaceHold: false
                    ))
                case .observing:
                    switch execution.outcome {
                    case .sent:
                        self.model.setMessage(self.sentMessage(note: nil, target: target))
                    case .maybeSent(_, let message):
                        // A native surface may still be open, so observe
                        // exactly like `.sent` and never retry the action.
                        self.model.setMessage(self.sentMessage(note: message, target: target))
                    case .notSent:
                        return
                    }
                    if execution.transport == .syntheticRightClick {
                        let hold = self.surfaceHold.isPending ? "pending" : "none"
                        self.lastSyntheticDiagnostic =
                            "transport=syntheticRightClick.send=\(execution.outcome.controlName).hold=\(hold)"
                        self.onPanelEvent?(
                            FoldedPanelDiagnostics.syntheticSendEvent,
                            "send=\(execution.outcome.controlName).hold=\(hold)"
                        )
                    }
                    // The control command returns here: the single AX call has
                    // been invoked and its outcome classified. Observation
                    // continues in the background and is reported through the
                    // event log.
                    controlReport?(.completed(
                        intent: intent,
                        transport: execution.transport,
                        action: target.action,
                        send: execution.outcome,
                        surfaceHold: self.surfaceHold.isPending
                    ))
                    await self.observeSurface(
                        id: id,
                        target: target,
                        token: surfaceToken,
                        observer: observer
                    )
                }
            }
        }
    }

    private func observeSurface(
        id: UUID,
        target: FoldedPanelTarget,
        token: String?,
        observer: AXMenuSurfaceObserver
    ) async {
        let unconfirmedDeadline = clock.now.advanced(by: Self.unconfirmedBudget)
        var closeDeadline: ContinuousClock.Instant?
        var reportedUnknownProcess = false
        var reportedCandidate = false
        var reportedUnavailable: Set<String> = []
        var lastSurfaceReadable: Bool?
        var surfaceTracker = NativeSurfaceTracker()
        var observationConfirmed = false
        while current(id) {
            let targetIdentity = SurfaceProcessIdentity(
                pid: target.pid,
                bundleID: target.bundleID,
                launchDate: target.launchDate
            )
            switch processStatus(targetIdentity) {
            case .same:
                break
            case .unknown:
                // Identity is unproven, not exited. Keep the hold, keep
                // observing, and say the truth once instead of claiming a quit.
                if !reportedUnknownProcess {
                    reportedUnknownProcess = true
                    onPanelEvent?("panel_surface_process_unknown", "targetProcessUnconfirmed")
                    model.setMessage(Self.processUnknownMessage, code: "processStateUnknown")
                }
            case .exited:
                // Clear condition (d): the instance exited, so the surface this
                // action opened no longer exists. The stale transaction,
                // unresolved row and hold are settled without folding.
                onPanelEvent?(FoldedPanelDiagnostics.activationRefusedEvent, "targetExited")
                handleTargetProcessExited(targetIdentity, reason: "targetExited")
                return
            }
            let event: NativeSurfaceEvent
            if let token {
                event = await observer.poll(token: token, target: target)
            } else {
                event = .unavailable(surfaceUnavailableReason ?? .noRelation)
            }
            guard current(id) else { return }
            let transition = surfaceTracker.receive(event)
            switch event {
            case .linkedOpen(let token):
                lastSurfaceReadable = true
                if handoff.linkSurface(id, token: token), handoff.confirm(id) {
                    // Key observation event for `barfold logs tail`.
                    onPanelEvent?("panel_surface_linked_open", "confirmed")
                    // The hold is normally set at the send outcome. Keep this
                    // path safe for a seam-installed handoff too: a confirmed
                    // open is still unproven until the same token closes.
                    if !surfaceHold.isPending {
                        beginSurfaceHold(
                            SurfaceProcessIdentity(
                                pid: target.pid,
                                bundleID: target.bundleID,
                                launchDate: target.launchDate
                            ),
                            intent: activeIntent,
                            reason: "linkedOpen"
                        )
                    }
                    observationConfirmed = true
                    surfaceUnavailableReason = nil
                    closeDeadline = clock.now.advanced(by: Self.confirmedWatchBudget)
                    if !orderedAside { orderAside() }
                    model.canKeepExpanded = true
                    if target.transport == .syntheticRightClick {
                        let name = targetDisplayName(target)
                        lastSyntheticDiagnostic = "observation=linked.hold=pending"
                        onPanelEvent?(FoldedPanelDiagnostics.syntheticObservationEvent, "linked")
                        model.setMessage(FoldedPanelSurfaceCopy.syntheticLinked(displayName: name))
                    } else {
                        model.setMessage(L10n.t(
                            "已关联原生界面；关闭后恢复折叠。",
                            "Native surface linked; folding will be restored after it closes."
                        ))
                    }
                }
            case .linkedClosed:
                lastSurfaceReadable = true
                if case .closed = transition {
                    // Clear condition (a): the same linked token proved closed.
                    onPanelEvent?("panel_surface_linked_closed", "closed")
                    clearSurfaceHold("surfaceClosed")
                    finishHandoff(id, .finished, reason: "surfaceClosed")
                    return
                }
            case .candidate:
                // Before a linked open, a candidate poll is a readable empty
                // children array. After a linked open it is just the still-open
                // menu and must not overwrite the confirmed state.
                if !observationConfirmed {
                    lastSurfaceReadable = true
                }
                if !reportedCandidate {
                    reportedCandidate = true
                    onPanelEvent?("panel_surface_candidate", "unlinked")
                }
            case .unavailable(let reason):
                // Only a children-read failure changes the last observation.
                // A lost accessibility permission also makes the latest state
                // unknown; it must not leave an older readable sample in place.
                if reason == .targetChildrenUnreadable {
                    lastSurfaceReadable = false
                } else if reason == .accessibilityUnavailable {
                    lastSurfaceReadable = nil
                }
                if reason != .noRelation {
                    surfaceUnavailableReason = reason
                }
                if !reportedUnavailable.contains(reason.rawValue) {
                    reportedUnavailable.insert(reason.rawValue)
                    onPanelEvent?("panel_surface_unavailable", reason.rawValue)
                }
            }
            let now = clock.now
            if observationConfirmed {
                // Confirmed open: wait for the same linked surface to close.
                // A cap keeps a silent observer from holding expansion forever.
                if let closeDeadline, now >= closeDeadline {
                    exposeManualRestoration(
                        L10n.t(
                            "已确认原生界面打开；未能确认关闭。可手动恢复折叠。",
                            "The native surface opened; closure was not confirmed. Restore folding manually."
                        ),
                        code: "surfaceCloseUnconfirmed"
                    )
                    return
                }
            } else if now >= unconfirmedDeadline {
                if handoff.phase == .dispatched {
                    _ = handoff.deferRestoration(id)
                }
                let reason = FoldedPanelSurfaceDeadline.unavailableReason(
                    baselineReason: surfaceUnavailableReason,
                    lastReadable: lastSurfaceReadable,
                    observedLinkedOpen: observationConfirmed
                )
                surfaceUnavailableReason = reason
                let evidence = await surfaceWindowEvidence(baseline: surfaceBaseline, target: surfaceTarget)
                guard current(id) else { return }
                if target.transport == .syntheticRightClick {
                    let name = targetDisplayName(target)
                    if evidence.isCandidate {
                        let sameProcess = evidence == .candidateSameProcess
                        lastSyntheticDiagnostic =
                            "observation=candidateWindow.\(sameProcess ? "sameProcess" : "otherProcess").hold=pending"
                        onPanelEvent?(
                            FoldedPanelDiagnostics.syntheticObservationEvent,
                            "candidateWindow"
                        )
                        // The copy follows the evidence source. A new global
                        // menu-class window is not attributed to the target.
                        exposeManualRestoration(
                            sameProcess
                                ? FoldedPanelSurfaceCopy.syntheticCandidateWindow(displayName: name)
                                : FoldedPanelSurfaceCopy.syntheticUnattributedMenuWindow(displayName: name),
                            code: "surfaceCandidateOnly"
                        )
                    } else if token != nil {
                        lastSyntheticDiagnostic = "observation=unobserved.hold=pending"
                        onPanelEvent?(
                            FoldedPanelDiagnostics.syntheticObservationEvent,
                            "unobserved"
                        )
                        exposeManualRestoration(
                            FoldedPanelSurfaceCopy.syntheticUnobserved(displayName: name),
                            code: "surfaceOpenUnconfirmed"
                        )
                    } else {
                        lastSyntheticDiagnostic = "observation=unavailable.hold=pending"
                        onPanelEvent?(
                            FoldedPanelDiagnostics.syntheticObservationEvent,
                            "unavailable"
                        )
                        exposeManualRestoration(
                            FoldedPanelSurfaceCopy.syntheticObservationUnavailable(displayName: name),
                            code: "surfaceOpenUnconfirmed"
                        )
                    }
                } else if evidence.isCandidate {
                    onPanelEvent?("panel_surface_candidate_window", "candidateWindow")
                    exposeManualRestoration(
                        FoldedPanelSurfaceCopy.candidate,
                        code: "surfaceCandidateOnly"
                    )
                } else {
                    var message = FoldedPanelSurfaceCopy.unconfirmed
                    if let reason {
                        message += " " + surfaceReasonText(reason)
                    }
                    exposeManualRestoration(message, code: "surfaceOpenUnconfirmed")
                }
                return
            }
            try? await Task.sleep(for: Self.sampleInterval)
        }
    }

    /// Read-only before/after window comparison. Only the target PID's own new
    /// windows and new global layer-101 windows are candidates; a nil snapshot
    /// stays unknown. This never proves causality and never authorizes folding.
    private func surfaceWindowEvidence(
        baseline: SurfaceWindowSnapshot?,
        target: SurfaceProcessIdentity?
    ) async -> SurfaceWindowEvidence {
        guard let target, processStatus(target) == .same,
              let current = await readSurfaceWindows(target.pid) else {
            return .unknown
        }
        return SurfaceWindowEvidencePolicy.evaluate(baseline: baseline, current: current)
    }

    private func exposeManualRestoration(_ message: String, code: String) {
        // The observation loop has stopped; keep the code so diagnostics and
        // the footer show "restore folding", not "still observing".
        let unresolvedID = model.activeItemID
        onPanelEvent?("panel_unconfirmed", code)
        model.isWorking = false
        model.canKeepExpanded = true
        model.canRestoreFold = true
        model.setScopedUnresolved(itemID: unresolvedID, intent: activeIntent)
        model.setMessage(message, code: code)
        // The hold survives this deadline: it is cleared only by (a)-(d).
        syncSurfaceHoldPresentation()
        showShelfWithoutFocus()
        model.activeItemID = nil
    }

    /// Message after the one request was invoked. `note` carries an AX error
    /// classification when the call did not return success.
    private func sentMessage(note: String?, target: FoldedPanelTarget? = nil) -> String {
        var parts: [String] = []
        if let note, !note.isEmpty {
            parts.append(note)
        } else {
            parts.append(L10n.t("请求已发出。", "The request was sent."))
        }
        if let target, target.transport == .syntheticRightClick {
            let name = targetDisplayName(target)
            parts.append(L10n.t(
                "正在确认「\(name)」菜单栏…",
                "Checking the \"\(name)\" menu bar…"
            ))
        } else if let reason = surfaceUnavailableReason {
            parts.append(L10n.t(
                "无法建立原生界面关联。\(surfaceReasonText(reason)) 没有再次发送动作。",
                "A native-surface link is unavailable. \(surfaceReasonText(reason)) No action was repeated."
            ))
        } else {
            parts.append(L10n.t(
                "正在尝试确认原生界面…",
                "Trying to confirm the native surface…"
            ))
        }
        return parts.joined(separator: " ")
    }

    /// User-facing target display name. Never written to diagnostics.
    private func targetDisplayName(_ target: FoldedPanelTarget) -> String {
        target.bands.first { $0.displayID == target.targetBandDisplayID }?.displayName
            ?? "display \(target.targetBandDisplayID)"
    }

    private func surfaceReasonText(_ reason: NativeSurfaceUnavailableReason) -> String {
        switch reason {
        case .accessibilityUnavailable:
            return L10n.t("辅助功能不可用。", "Accessibility is unavailable.")
        case .baselineMenuPresent:
            return L10n.t(
                "这个图标在点击前已经打开了菜单。",
                "This icon already had a menu open before the click."
            )
        case .baselineUnreadable:
            return L10n.t(
                "这个图标没有公开可观察的菜单状态。",
                "This icon does not expose an observable menu state."
            )
        case .targetChildrenUnreadable:
            return L10n.t(
                "图标菜单状态暂时不可观察。",
                "The icon's menu state is not observable right now."
            )
        case .tokenMismatch:
            return L10n.t("菜单关联已失效。", "The menu link expired.")
        case .noRelation:
            return L10n.t(
                "这个图标没有公开可关联的菜单。",
                "This icon does not expose a linkable menu."
            )
        }
    }

    var surfaceObservationDiagnostic: String {
        if surfaceHold.isPending { return "holdPending" }
        if let surfaceUnavailableReason { return surfaceUnavailableReason.rawValue }
        return handoff.observationDiagnostic
    }

    var lastReadDiagnosticsJSON: JSONValue? {
        model.lastReadDiagnostics?.json()
    }

    func keepExpanded() {
        refreshSurfaceHold()
        onPanelEvent?("panel_keep_expanded", handoff.generation == nil ? "afterRefusal" : "duringHandoff")
        if let id = handoff.generation {
            finishHandoff(id, .userOverride, reason: "keepExpanded")
        } else if model.canKeepExpanded {
            // A cross-screen refusal ends the handoff but still offers manual
            // access. Close the shelf before expanding so the target bar is
            // unobstructed; this never sends an AX action.
            model.canKeepExpanded = false
            dismissWindow(reason: "keepExpanded")
        }
        onKeepExpanded?()
    }

    private func finishHandoff(
        _ id: UUID,
        _ end: NotchPanelHandoff.End,
        reason: String,
        dismissOnFinish: Bool = true,
        keepExpanded: Bool = false
    ) {
        guard handoff.generation == id else { return }
        let holdPending = surfaceHold.isPending
        if end == .userOverride || end == .safety {
            // The user ("keep expanded"/override) or a safety end takes the
            // decision away from the read transaction: never re-arm from its
            // snapshot afterwards.
            revokeReadArmingRestore()
        }
        _ = AXDispatchBarrier.shared.cancel(id)
        pendingSyntheticTokens.remove(id)
        surfaceBaseline = nil
        surfaceTarget = nil
        let restoration = handoff.finish(id, end)
        actionTask?.cancel()
        actionTask = nil
        model.isWorking = false
        model.canKeepExpanded = false
        model.canRestoreFold = false
        model.setAwaitingUserResolution(false)
        model.setActionsEnabled(true)
        model.activeItemID = nil
        activationWasFoldFailed = false
        activeIntent = .press
        switch restoration {
        case .fold:
            // A deliberate keep-expanded refusal must not fold the bar it just
            // promised to keep open for manual use. Neither may any cleanup
            // fold while the action's native surface is unproven.
            if keepExpanded {
                break
            }
            if holdPending {
                onRestoreAutoCollapseArming?(false)
                model.canRestoreFold = true
                model.setMessage(
                    Self.surfaceHoldFoldBlockedMessage,
                    code: "surfaceHoldPending"
                )
                break
            }
            if !setTemporaryCollapsed(true) {
                activationWasFoldFailed = true
                model.canRestoreFold = true
                model.setMessage(Self.foldFailedMessage, code: "foldFailed")
            }
        case .keepExpanded:
            // "Keep expanded" and safety ends must not leave an old arming
            // behind: the panel may vanish immediately afterwards and the old
            // arming would fold a bar whose menu was never proven closed.
            if holdPending { onRestoreAutoCollapseArming?(false) }
        case .none:
            if holdPending, end == .userOverride || end == .safety {
                onRestoreAutoCollapseArming?(false)
            }
        }
        if activationWasFoldFailed {
            // The fold failed after a completed transaction. Keep the panel so
            // its restore button and the honest message are not swallowed by
            // dismissWindow's model.reset().
            showShelfWithoutFocus()
        } else if dismissOnFinish,
                  end == .finished || end == .userOverride || end == .safety {
            dismissWindow(reason: reason)
        } else if orderedAside, end != .cancelled {
            showShelfWithoutFocus()
        } else {
            showWindow()
        }
        if let request = requestTags.removeValue(forKey: id) {
            onPanelDiagnostic?(
                FoldedPanelDiagnostics.requestEvent,
                FoldedPanelDiagnostics.requestDetails(
                    request: request,
                    stage: "end",
                    reason: reason
                )
            )
        }
        onActivation?(reason)
    }

    private func current(_ id: UUID) -> Bool {
        !Task.isCancelled && handoff.generation == id
    }

    /// Always preserves the legacy refusal event. A physical right-click also
    /// gets one correlated request event; other origins get no new fields.
    private func refuse(_ code: String, request: String?) {
        onPanelEvent?(FoldedPanelDiagnostics.activationRefusedEvent, code)
        guard let request else { return }
        onPanelDiagnostic?(
            FoldedPanelDiagnostics.requestEvent,
            Self.refusalDetails(code: code, request: request)
        )
    }

    static func refusalDetails(code: String, request: String) -> [String: JSONValue] {
        FoldedPanelDiagnostics.requestDetails(
            request: request,
            stage: "refusal",
            reason: code,
            send: "notSent"
        )
    }

    private func failActivation(
        _ message: String,
        code: String? = nil,
        keepExpandedAvailable: Bool = false,
        request: String? = nil
    ) {
        if let code { refuse(code, request: request) }
        if activationWasFoldFailed {
            // A fold failure is the blocking next step; the original action
            // failure stays as secondary detail instead of overwriting it.
            let detail = L10n.t(
                "（原动作失败：\(message)）",
                "(Original action failure: \(message))"
            )
            let combined = Self.foldFailedMessage + " " + detail
            if model.items.isEmpty {
                model.setFailure(combined, code: "foldFailed")
            } else {
                model.setActionFailure(combined, code: "foldFailed")
            }
            model.canRestoreFold = true
            if keepExpandedAvailable { model.canKeepExpanded = true }
            return
        }
        if model.items.isEmpty {
            model.setFailure(message, code: code)
        } else {
            model.setActionFailure(message, code: code)
        }
        if keepExpandedAvailable {
            model.canKeepExpanded = true
        }
    }

    /// The read now runs folded. This is the message for "the bar never
    /// reached the folded layout", which is a different failure from an
    /// expanded boundary that never settled.
    private static func foldForReadMessage() -> String {
        L10n.t(
            "菜单栏未能进入折叠态，隐藏组没有可读取的边界；未读取。请重试。",
            "The menu bar did not fold, so the hidden group had no readable boundary; nothing was read. Try again."
        )
    }

    private static func hiddenBoundaryMessage(_ failure: HiddenBoundaryFailure?) -> String {
        switch failure {
        case .collapsed:
            return L10n.t(
                "菜单栏仍处于折叠态，无法确认隐藏组边界；未读取或发送动作。",
                "The bar is still folded; the hidden-group boundary could not be confirmed. Nothing was read or sent."
            )
        case .noSeparator:
            return L10n.t(
                "找不到折叠分隔符；未读取或发送动作。",
                "The fold separator was not found; nothing was read or sent."
            )
        case .widthOutOfRange:
            return L10n.t(
                "分隔符宽度异常，未回到正常的展开宽度；未读取或发送动作。",
                "The separator width is abnormal and has not returned to its expanded width; nothing was read or sent."
            )
        case .notLeftOfArrow:
            return L10n.t(
                "分隔符不在箭头左侧，无法确认隐藏组边界；未读取或发送动作。",
                "The separator is not left of the arrow; the hidden-group boundary could not be confirmed. Nothing was read or sent."
            )
        case .separatorBandUnassigned:
            return L10n.t(
                "分隔符不在任何已知菜单栏带内；未读取或发送动作。",
                "The separator is not in any known menu bar band; nothing was read or sent."
            )
        case .arrowBandUnassigned:
            return L10n.t(
                "菜单栏箭头不在任何已知菜单栏带内；未读取或发送动作。",
                "The menu bar arrow is not in any known menu bar band; nothing was read or sent."
            )
        case .differentBands:
            return L10n.t(
                "分隔符与箭头不在同一条菜单栏带，无法确认隐藏组边界；未读取或发送动作。",
                "The separator and arrow are in different menu bar bands; the hidden-group boundary could not be confirmed. Nothing was read or sent."
            )
        case .none:
            return L10n.t(
                "菜单栏布局未稳定，未读取或发送动作；请重试。",
                "The bar did not settle; nothing was read or sent. Try again."
            )
        }
    }

    private func showWindow() {
        guard let geometry else { return }
        let layout = model.items.isEmpty ? nil : NotchPanelGridLayout.make(
            itemCount: model.items.count,
            available: geometry.availableContentSize
        )
        let size = layout?.panelSize ?? NotchPanelGridLayout.statusSize(for: statusKind)
        let frame = NotchScreenReader.panelFrame(for: geometry, contentSize: size)
        let root = FoldedPanelView(
            model: model,
            layout: layout,
            tileRegistry: tileRegistry,
            onActivate: { [weak self] item, intent, origin in
                self?.activate(item, intent: intent, origin: origin)
            },
            onRead: { [weak self] in self?.beginRead() },
            onRetryUnresolved: { [weak self] in self?.retryUnresolvedItem() },
            onClose: { [weak self] in self?.close(reason: "button") },
            onOpenAccessibilitySettings: { [weak self] in self?.onOpenAccessibilitySettings?() },
            onKeepExpanded: { [weak self] in self?.keepExpanded() },
            onRestoreFold: { [weak self] in self?.restoreFold() },
            onDeclareSurfaceClosed: { [weak self] in self?.declareNativeSurfaceClosed() },
            onRequestEventPermission: { [weak self] in self?.requestEventSynthesisPermission() }
        )
        if let window {
            window.level = orderedAside ? .floating : .statusBar
            // Resize before replacing the root view so a state transition never
            // shows one frame of old content stretched into the new size.
            // NSHostingView must never resize this borderless panel to the root
            // view's ideal height (which produced a 1063 pt window in the field
            // while the content was 148 pt).
            applyFrame(frame)
            hostingView?.rootView = root
            logPanelFrame("root")
            pinFrameNextRunLoop(frame)
            return
        }
        let hosting = NSHostingView(rootView: root)
        hosting.frame = NSRect(origin: .zero, size: frame.size)
        // The panel owns its height; only width follows the window.
        hosting.autoresizingMask = [.width]
        // The panel owns its size. Without this, AppKit follows the SwiftUI
        // root view's ideal (`.frame(maxHeight: .infinity)`) and grows the
        // window far beyond the computed compact frame.
        hosting.sizingOptions = []
        let panel = NotchPanelWindow(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.contentMinSize = frame.size
        panel.contentMaxSize = frame.size
        panel.isFloatingPanel = true
        panel.level = .statusBar
        // The shelf belongs to the Space where it was opened. It never follows
        // the user across Spaces and never joins full-screen content: a Space
        // change closes it explicitly (reason "space"). That is simpler and
        // safer than moveToActiveSpace/fullScreenAuxiliary persistence.
        panel.collectionBehavior = [.ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.hasShadow = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.animationBehavior = .none
        panel.contentView = hosting
        panel.delegate = self
        panel.onCancel = { [weak self] in self?.cancelOrClose() }
        hostingView = hosting
        window = panel
        installInputMonitorIfNeeded()
        shownAt = clock.now
        lastProgrammaticFrame = frame
        panel.orderFrontRegardless()
        panel.makeKey()
        logPanelFrame("opened")
        pinFrameNextRunLoop(frame)
        reportWindowVisibility(reason: "present")
    }

    /// Pins the window to the frame the layout computed after this run-loop
    /// turn. This catches an AppKit/SwiftUI resize that happens immediately
    /// after the root view is installed.
    private func pinFrameNextRunLoop(_ frame: NSRect) {
        framePinToken &+= 1
        let token = framePinToken
        DispatchQueue.main.async { [weak self] in
            guard let self, self.window != nil, self.framePinToken == token else { return }
            self.applyFrame(frame)
            self.logPanelFrame("settled")
        }
    }

    /// The one place that sets the panel frame. `isApplyingFrame` keeps the
    /// resize delegate from mistaking our own call for an external resize.
    private func applyFrame(_ frame: NSRect) {
        guard let window else { return }
        isApplyingFrame = true
        window.contentMinSize = frame.size
        window.contentMaxSize = frame.size
        window.setFrame(frame, display: true)
        isApplyingFrame = false
        lastProgrammaticFrame = frame
    }

    private func logPanelFrame(_ reason: String) {
        onWindowLifecycle?("panel_window_frame", reason, window?.frame.size)
    }

    /// Defense in depth: if anything (SwiftUI, AppKit, a screen change) resizes
    /// the panel to a size we did not ask for, put it back immediately. This
    /// makes "the panel is taller than the computed frame" impossible.
    func windowDidResize(_ notification: Notification) {
        guard let window, (notification.object as? NSWindow) === window else { return }
        guard !isApplyingFrame, let expected = lastProgrammaticFrame else { return }
        guard window.frame.size != expected.size else { return }
        applyFrame(expected)
        onWindowLifecycle?(
            FoldedPanelDiagnostics.windowResizedEvent,
            "externalResize",
            window.frame.size
        )
    }

    private func showShelfWithoutFocus() {
        guard !displaySuppressed else { return }
        orderedAside = false
        guard let window else { return }
        window.level = .floating
        showWindow()
        window.orderFrontRegardless()
        reportWindowVisibility(reason: "shelf")
    }

    private func orderAside() {
        orderedAside = true
        suppressResign = true
        window?.orderOut(nil)
        suppressResign = false
        reportWindowVisibility(reason: "aside")
    }

    private func installInputMonitorIfNeeded() {
        guard !inputMonitor.isInstalled else { return }
        inputMonitor.install { [weak self] event in
            guard let self else { return event }
            return self.routeInputEvent(event)
        }
    }

    /// Pure send result mapping. Only the stable AXShowMenu/AXPress action
    /// names are logged; dynamic target strings are omitted.
    static func sendDetails(
        request: String,
        transport: FoldedPanelTransport,
        action: String,
        outcome: FoldedPanelSendOutcome,
        hold: Bool
    ) -> [String: JSONValue] {
        let reason: String?
        switch outcome {
        case .sent:
            reason = nil
        case .maybeSent(let code, _), .notSent(let code, _):
            reason = code
        }
        let stableActions = [
            kAXShowMenuAction as String,
            kAXPressAction as String,
        ]
        let stableAction: String? = stableActions.contains(action) ? action : nil
        return FoldedPanelDiagnostics.requestDetails(
            request: request,
            stage: "send",
            reason: reason,
            send: outcome.controlName,
            transport: transport.controlName,
            action: stableAction,
            hold: hold
        )
    }

    private func emitRoute(request: String, reason: String, outcome: String) {
        onPanelDiagnostic?(
            FoldedPanelDiagnostics.requestEvent,
            FoldedPanelDiagnostics.requestDetails(
                request: request,
                stage: "route",
                reason: reason,
                outcome: outcome
            )
        )
    }

    /// Classifies only the terminal cases that never reach `activate`. The
    /// routed case is recorded by `activate` itself, after the item is found.
    static func routeTerminal(
        event: FoldedPanelInputEventKind,
        action: FoldedPanelInputAction,
        hit: FoldedPanelInputHit,
        pendingItemID: String?
    ) -> FoldedPanelInputRouteTerminal? {
        if event == .rightUp, let pendingItemID, action == .consume {
            let reason: String
            if hit.itemID != pendingItemID {
                reason = "tileChanged"
            } else if hit.busy {
                reason = "busy"
            } else if !hit.rightClickEnabled && !hit.itemEnabled {
                reason = "disabled"
            } else {
                reason = "cancelled"
            }
            return .cancelled(reason)
        }
        if event == .rightDown,
           action == .passThrough,
           hit.itemID != nil,
           hit.busy || (!hit.rightClickEnabled && !hit.itemEnabled) {
            return .notStarted(hit.busy ? "busy" : "disabled")
        }
        return nil
    }

    /// Only events for this panel are considered. Everything else returns the
    /// original event untouched, so other windows, the footer, empty space and
    /// ordinary left clicks keep their normal behaviour.
    private func routeInputEvent(_ event: NSEvent) -> NSEvent? {
        guard let window, event.window === window else { return event }
        let itemID = tileRegistry.itemID(at: event.locationInWindow, in: window)
        let item = itemID.flatMap { id in model.items.first { $0.id == id } }
        let rowEnabled = item.map { model.isRowEnabled($0) } ?? false
        let hit = FoldedPanelInputHit(
            windowNumber: window.windowNumber,
            panelVisible: isWindowVisible,
            busy: model.isWorking || model.activeItemID != nil,
            itemID: itemID,
            itemEnabled: item.map { rowEnabled && $0.canRequestOpen } ?? false,
            rightClickEnabled: item.map {
                rowEnabled && $0.allowsActivation(
                    intent: .showMenu,
                    origin: .tilePhysicalRightClick
                )
            } ?? false
        )
        let input = FoldedPanelInputEvent(
            kind: Self.inputKind(for: event.type),
            windowNumber: event.windowNumber,
            controlPressed: event.modifierFlags.contains(.control),
            physicalRightNumber: FoldedPanelInputEvent.physicalRightNumber(for: event)
        )
        let pendingItemID = inputRouter.pendingRightClickItemID
        let action = inputRouter.handle(input, hit: hit)
        if let terminal = Self.routeTerminal(
            event: input.kind,
            action: action,
            hit: hit,
            pendingItemID: pendingItemID
        ) {
            switch terminal {
            case .cancelled(let reason):
                emitRoute(
                    request: FoldedPanelDiagnostics.requestTag(UUID()),
                    reason: reason,
                    outcome: "cancelled"
                )
            case .notStarted(let reason):
                emitRoute(
                    request: FoldedPanelDiagnostics.requestTag(UUID()),
                    reason: reason,
                    outcome: "notStarted"
                )
            }
        }
        switch action {
        case .passThrough:
            return event
        case .consume:
            return nil
        case .showMenu(let itemID, let origin):
            guard let item = model.items.first(where: { $0.id == itemID }) else {
                return nil
            }
            activate(item, intent: .showMenu, origin: origin)
            return nil
        }
    }

    private static func inputKind(for type: NSEvent.EventType) -> FoldedPanelInputEventKind {
        switch type {
        case .rightMouseDown: return .rightDown
        case .rightMouseUp: return .rightUp
        case .leftMouseUp: return .leftUp
        default: return .leftDown
        }
    }

    private func dismissWindow(reason: String) {
        pendingFoldUnsettledRetry?.cancel()
        pendingFoldUnsettledRetry = nil
        permissionTimer?.invalidate()
        permissionTimer = nil
        inputMonitor.remove()
        if inputRouter.pendingRightClickItemID != nil {
            emitRoute(
                request: FoldedPanelDiagnostics.requestTag(UUID()),
                reason: "panelClosed",
                outcome: "cancelled"
            )
        }
        inputRouter.reset()
        tileRegistry.removeAll()
        let panel = window
        let size = panel?.frame.size
        window = nil
        lastProgrammaticFrame = nil
        isApplyingFrame = false
        reportWindowVisibility(reason: reason, size: size)
        panel?.delegate = nil
        panel?.onCancel = nil
        panel?.orderOut(nil)
        panel?.contentView = nil
        hostingView = nil
        geometry = nil
        orderedAside = false
        dwellPolicy.reset()
        model.reset()
    }

    private func cancelOrClose() {
        if handoff.generation != nil {
            close(reason: "escape")
            return
        }
        if isReading {
            readTask?.cancel()
            readTask = nil
            isReading = false
            if let restore = readRestoreExpansion {
                if restore == false || !surfaceHold.isPending {
                    _ = setTemporaryCollapsed(restore)
                }
            }
            readRestoreExpansion = nil
            finishReadArmingRestore()
        }
        dismissWindow(reason: "escape")
    }

    // MARK: - Window lifecycle + pointer-leave close

    private func reportWindowVisibility(reason: String, size: CGSize? = nil) {
        let visible = isWindowVisible
        guard visible != lastReportedWindowVisible else { return }
        lastReportedWindowVisible = visible
        onWindowLifecycle?(
            visible ? FoldedPanelDiagnostics.windowShownEvent : FoldedPanelDiagnostics.windowClosedEvent,
            reason,
            size ?? window?.frame.size
        )
        if visible {
            startDwellWatch()
        } else {
            stopDwellWatch()
        }
    }

    private func startDwellWatch() {
        stopDwellWatch()
        dwellPolicy.reset()
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.dwellTick()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        dwellTimer = timer
    }

    private func stopDwellWatch() {
        dwellTimer?.invalidate()
        dwellTimer = nil
    }

    private func dwellTick() {
        guard let window, isWindowVisible,
              handoff.generation == nil,
              !isReading,
              !model.awaitsUserResolution,
              !model.canRestoreFold else { return }

        let now = Date()
        if MenuBarProbe.hasOpenMenu() {
            // An open menu is never interrupted; treat it like the menu bar.
            _ = dwellPolicy.update(
                pointerInsidePanel: true,
                pointerInsideMenuBar: true,
                pointerOnPanelDisplay: true,
                awaitingFirstRead: awaitingFirstRead,
                now: now
            )
            return
        }
        let mouse = NSEvent.mouseLocation
        let insidePanel = window.frame.contains(mouse)
        let insideMenuBar = MenuBarGeometry.isInMenuBar(
            point: Point(x: Double(mouse.x), y: Double(mouse.y)),
            screens: ScreenMapping.descriptors,
            systemThickness: ScreenMapping.systemThickness
        )
        // The shelf lives under the notch display while the trigger may be on
        // another display. Cross-display leaves get a longer grace so the user
        // can actually reach the panel before it disappears.
        let onPanelDisplay = window.screen?.frame.contains(mouse) ?? true
        if dwellPolicy.update(
            pointerInsidePanel: insidePanel,
            pointerInsideMenuBar: insideMenuBar,
            pointerOnPanelDisplay: onPanelDisplay,
            awaitingFirstRead: awaitingFirstRead,
            now: now
        ) {
            close(reason: "leave")
        }
    }

    /// No accepted rows yet: the panel is the only entry to "Expand and read",
    /// so pointer-leave must never dismiss it. Esc, the close button, an
    /// outside click and explicit state changes still close it.
    private var awaitingFirstRead: Bool {
        model.items.isEmpty && model.state != .ready
    }

    func windowDidResignKey(_ notification: Notification) {
        guard let window, (notification.object as? NSWindow) === window,
              !suppressResign, !orderedAside, !isReading, handoff.generation == nil,
              let shownAt, shownAt.duration(to: clock.now) > .milliseconds(160) else { return }
        let mouse = NSEvent.mouseLocation
        let onPanelDisplay = window.screen?.frame.contains(mouse) ?? true
        guard FoldedPanelResignPolicy.shouldClose(
            awaitingFirstRead: awaitingFirstRead,
            pointerOnPanelDisplay: onPanelDisplay
        ) else { return }
        close(reason: "outside")
    }

    private func startPermissionWatch() {
        permissionTimer?.invalidate()
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !AXIsProcessTrusted(), self.model.state != .permissionDenied else { return }
                if let id = self.handoff.generation {
                    // Safety first: permission loss never folds. The handoff
                    // ends, the gate is cancelled and the bar stays expanded.
                    self.finishHandoff(id, .safety, reason: "permission")
                }
                self.readTask?.cancel()
                self.readTask = nil
                // A safety end must not let the read transaction re-arm
                // auto-collapse.
                self.revokeReadArmingRestore()
                if let restore = self.readRestoreExpansion {
                    if restore == false || !self.surfaceHold.isPending {
                        _ = self.setTemporaryCollapsed(restore)
                    }
                }
                self.isReading = false
                self.readRestoreExpansion = nil
                self.finishReadArmingRestore()
                self.model.setPermissionDenied()
                self.showWindow()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        permissionTimer = timer
    }

    // MARK: - Control surface (CLI)

    /// The one control activation started by `panel.activate`, or the last one.
    /// A single record is enough because the production gate serializes sends;
    /// a second control activation while one is running is refused.
    private(set) var controlActionRecord: FoldedPanelControlActionRecord?

    /// The current hold record for `panel.hold`, refreshed first so a target
    /// that provably exited clears it by rule (d).
    var surfaceHoldDetails: SurfaceHold? {
        refreshSurfaceHold()
        return surfaceHold.hold
    }

    /// Read-only panel snapshot for `panel.items`. It reads advertised AX
    /// action names but never performs an action and never changes model state.
    func controlItemsResult() -> Result<JSONValue, ControlError> {
        guard AXIsProcessTrusted() else {
            return .failure(ControlError(
                code: ControlErrorCode.permissionDenied,
                message: L10n.t(
                    "读取面板图标需要辅助功能权限；未读取。",
                    "Reading panel icons needs Accessibility; nothing was read."
                )
            ))
        }
        switch model.state {
        case .ready:
            break
        case .permissionDenied:
            return .failure(ControlError(
                code: ControlErrorCode.permissionDenied,
                message: L10n.t(
                    "辅助功能权限不可用；未读取面板图标。",
                    "Accessibility is unavailable; panel icons were not read."
                )
            ))
        case .loading, .idle, .needsSnapshot, .failed:
            return .failure(ControlError(
                code: "snapshotUnavailable",
                message: L10n.t(
                    "面板快照不可用；请先打开面板并完成一次读取。",
                    "The panel snapshot is unavailable; open the panel and finish one read first."
                )
            ))
        }
        let advertised = advertisedActionsByItemID(model.items)
        refreshSurfaceHold()
        let holdPending = surfaceHold.isPending
        let listings = model.items.map { item in
            // While a native surface is unproven, every new action is refused
            // by the production path; the list says so instead of claiming an
            // item is actionable and then failing at activate time.
            let blockReason = holdPending
                ? "surfaceHoldBlocksNewAction"
                : model.controlBlockReason(for: item)
            return FoldedPanelControlReport.ItemListing(
                item: item,
                blockReason: blockReason,
                advertisedActions: advertised[item.id]
            )
        }
        return .success(FoldedPanelControlReport.itemsJSON(
            windowVisible: isWindowVisible,
            state: "ready",
            generation: model.items.first?.generation ?? 0,
            axTrusted: true,
            surfaceHold: holdPending ? "pendingUnproven" : "none",
            items: listings
        ))
    }

    /// Starts one activation through the production path. An immediate refusal
    /// is returned (and no record is created for a lookup error); otherwise the
    /// record is filled once the single AX send settles. Observation continues
    /// in the background.
    @discardableResult
    func controlActivate(
        itemID: String,
        intent: FoldedPanelActionIntent,
        requestID: String
    ) -> FoldedPanelControlOutcome? {
        if let running = controlActionRecord, !running.isFinished {
            guard handoff.generation == nil else {
                // Keep the running record intact: its own client is still
                // polling it. This request gets a refusal and no record.
                return .refused(
                    code: ControlErrorCode.conflict,
                    message: L10n.t(
                        "另一个图标动作仍在处理；未开始新的动作。",
                        "Another icon action is still in progress; nothing new was started."
                    )
                )
            }
            // The transaction is already gone, so this record can never
            // report. Settle it as cancelled instead of refusing forever.
            abandonControlAction(reason: "transactionEnded")
        }
        guard let item = model.items.first(where: { $0.id == itemID }) else {
            return .refused(
                code: "itemNotFound",
                message: L10n.t(
                    "面板快照中没有该图标；未执行。",
                    "That icon is not in the panel snapshot; nothing was executed."
                )
            )
        }
        controlActionRecord = FoldedPanelControlActionRecord(
            id: requestID,
            itemID: itemID,
            intent: intent,
            startedAt: Date(),
            outcome: nil
        )
        activate(item, intent: intent, origin: .controlCLI) { [weak self] outcome in
            self?.finishControlAction(requestID: requestID, outcome: outcome)
        }
        return controlActionRecord?.outcome
    }

    /// `panel.action`: the terminal result of the last control activation. It
    /// never triggers or repeats an AX action.
    func controlActionStatusJSON(requestID: String?) -> JSONValue {
        guard let record = controlActionRecord,
              requestID == nil || record.id == requestID else {
            return .object(["state": .string("none")])
        }
        return FoldedPanelControlReport.actionJSON(record, surfaceHold: hasSurfaceHold)
    }

    /// `panel.hold`: the explicit surface-hold state, its target and whether
    /// the user can declare the native surface closed.
    func controlHoldJSON(panelOpen: Bool) -> JSONValue {
        FoldedPanelControlReport.holdJSON(
            hold: surfaceHoldDetails,
            canDeclareClosed: model.canDeclareSurfaceClosed,
            handoffPending: hasPendingRestoration,
            panelOpen: panelOpen
        )
    }

    private func finishControlAction(requestID: String, outcome: FoldedPanelControlOutcome) {
        guard var record = controlActionRecord,
              record.id == requestID,
              !record.isFinished else { return }
        record.outcome = outcome
        controlActionRecord = record
        onPanelEvent?("panel_control_action", outcome.stableCode)
    }

    /// Settles a control activation that can no longer report because its
    /// transaction ended. Nothing here sends or repeats an AX action.
    private func abandonControlAction(reason: String) {
        guard var record = controlActionRecord, !record.isFinished else { return }
        record.outcome = .refused(
            code: "cancelled",
            message: L10n.t(
                "动作在发出前已取消；未重试。",
                "The action was cancelled before sending; it was not retried."
            )
        )
        controlActionRecord = record
        onPanelEvent?("panel_control_action_cancelled", reason)
    }

    /// Reads advertised AX action names for the item report. Read-only, bounded
    /// to half a second in total so the control handler cannot stall the main
    /// thread on a cold app. A missing entry is reported as `null`, never as
    /// "no actions".
    private func advertisedActionsByItemID(_ items: [FoldedPanelItem]) -> [String: [String]] {
        let deadline = Date().addingTimeInterval(0.5)
        var result: [String: [String]] = [:]
        for item in items {
            if Date() >= deadline { break }
            guard let element = item.anchor?.element else { continue }
            AXUIElementSetMessagingTimeout(element, 0.15)
            var raw: CFArray?
            guard AXUIElementCopyActionNames(element, &raw) == .success,
                  let actions = raw as? [String] else { continue }
            result[item.id] = actions
        }
        return result
    }

    // MARK: - Test seams

    #if DEBUG
    /// Drives the controller's handoff into a phase without sending an AX
    /// action. The abandonment rules only exist while a real `AXShowMenu`
    /// request is in flight, so they cannot be reached through the production
    /// entry points; production code never calls this.
    @discardableResult
    func installHandoffForTesting(
        phase: NotchPanelHandoff.Phase,
        ownsExpansion: Bool,
        unresolvedItemID: String? = "icon-a",
        intent: FoldedPanelActionIntent = .showMenu,
        surfaceTarget: SurfaceProcessIdentity = .currentProcess,
        withHold: Bool = true
    ) -> UUID? {
        let id = UUID()
        guard handoff.generation == nil,
              handoff.begin(id),
              handoff.awaitTarget(id, ownsExpansion: ownsExpansion) else { return nil }
        switch phase {
        case .preparing, .awaitingTarget:
            break
        case .dispatched:
            guard handoff.dispatch(id) else { return nil }
        case .confirmed:
            guard handoff.dispatch(id),
                  handoff.linkSurface(id, token: "test-surface"),
                  handoff.confirm(id) else { return nil }
        case .unconfirmed:
            guard handoff.dispatch(id), handoff.deferRestoration(id) else { return nil }
        case .failed:
            guard handoff.offerManualFallback(id) else { return nil }
        case .idle, .finished, .cancelled:
            return nil
        }
        if phase == .dispatched || phase == .confirmed || phase == .unconfirmed {
            // Production records the target identity before the send and the
            // hold from the send outcome. `withHold: false` reproduces the
            // instant between the two, where a cancelled task must still be
            // able to settle the hold.
            self.surfaceTarget = surfaceTarget
            if withHold {
                beginSurfaceHold(surfaceTarget, intent: intent, reason: "testSeam")
            }
        }
        if let unresolvedItemID {
            model.setScopedUnresolved(itemID: unresolvedItemID, intent: intent)
        }
        return id
    }

    /// Installs only the hold, without a handoff. Used to prove that a read
    /// transaction already in flight never re-arms under a hold.
    func installSurfaceHoldForTesting(
        _ target: SurfaceProcessIdentity = .currentProcess,
        intent: FoldedPanelActionIntent = .press
    ) {
        beginSurfaceHold(target, intent: intent, reason: "testSeam")
    }

    func beginReadForTesting() {
        beginRead()
    }

    /// Records a synthetic token as in flight without running a real send, so
    /// the setting-change revocation can be proven in isolation.
    func trackPendingSyntheticTokenForTesting(_ token: UUID) {
        pendingSyntheticTokens.insert(token)
    }

    /// Drives the permission-entry visibility decision without an activation.
    func showEventSynthesisPermissionEntryForTesting() {
        showEventSynthesisPermissionEntry()
    }

    func completeReadForTesting() {
        handleReadComplete()
    }

    func exposeManualRestorationForTesting(_ message: String, code: String) {
        exposeManualRestoration(message, code: code)
    }

    @discardableResult
    func activateForTesting(
        _ item: FoldedPanelItem,
        intent: FoldedPanelActionIntent = .press,
        origin: FoldedPanelActionOrigin = .tilePress
    ) -> Task<Void, Never>? {
        activate(item, intent: intent, origin: origin)
        return actionTask
    }

    /// Runs the production settlement order: hold first, then release the
    /// claimed dispatch gate. Used to prove no fold can slip into the window
    /// between the send returning and the hold existing.
    @discardableResult
    func settleClaimedSendForTesting(
        _ execution: FoldedPanelSendExecution,
        token: UUID,
        itemID: String = "icon-a",
        identity: SurfaceProcessIdentity = .currentProcess,
        intent: FoldedPanelActionIntent = .showMenu,
        transactionAlive: Bool
    ) -> FoldedPanelSendSettlement {
        settleClaimedSend(
            execution,
            token: token,
            itemID: itemID,
            identity: identity,
            intent: intent,
            transactionAlive: transactionAlive
        )
    }
    #endif
}
