import ApplicationServices
import CoreGraphics
import Foundation

// MARK: - Handoff state

/// Pure handoff state. UI, AX and clocks live in the caller.
public struct NotchPanelHandoff {
    public enum Phase: String, Sendable, Equatable {
        case idle, preparing, awaitingTarget, dispatched, confirmed
        case finished, cancelled, failed, unconfirmed
    }

    public enum End: Sendable, Equatable {
        case finished, cancelled, failed, unconfirmed, userOverride, safety
    }

    public enum Restoration: Sendable, Equatable {
        case none, fold, keepExpanded
    }

    public private(set) var phase: Phase = .idle
    public private(set) var generation: UUID?
    public private(set) var ownsExpansion = false
    public private(set) var linkedSurfaceToken: String?
    public var holdsExpansion: Bool { generation != nil }

    /// Stable diagnostic string for the current observation state. It must not
    /// keep saying "observing" after the observation loop stopped: `.unconfirmed`
    /// means the bar is still expanded and the user must restore folding.
    public var observationDiagnostic: String {
        guard generation != nil else { return "none" }
        switch phase {
        case .preparing: return "preparing"
        case .awaitingTarget: return "awaitingTarget"
        case .dispatched: return "observing"
        case .confirmed: return "confirmed"
        case .unconfirmed: return "unconfirmed"
        case .failed: return "failed"
        case .idle, .finished, .cancelled: return "none"
        }
    }

    public init() {}

    @discardableResult
    public mutating func begin(_ id: UUID) -> Bool {
        guard generation == nil else { return false }
        generation = id
        phase = .preparing
        ownsExpansion = false
        linkedSurfaceToken = nil
        return true
    }

    @discardableResult
    public mutating func awaitTarget(_ id: UUID, ownsExpansion: Bool) -> Bool {
        guard generation == id, phase == .preparing else { return false }
        self.ownsExpansion = ownsExpansion
        phase = .awaitingTarget
        return true
    }

    public mutating func dispatch(_ id: UUID) -> Bool {
        guard generation == id, phase == .awaitingTarget else { return false }
        phase = .dispatched
        return true
    }

    /// Links a public, attributable native surface to this dispatch. Only a
    /// linked surface may be confirmed; PID/proximity/focus alone cannot.
    @discardableResult
    public mutating func linkSurface(_ id: UUID, token: String) -> Bool {
        guard generation == id, phase == .dispatched, !token.isEmpty else { return false }
        linkedSurfaceToken = token
        return true
    }

    public mutating func confirm(_ id: UUID) -> Bool {
        guard generation == id, phase == .dispatched,
              linkedSurfaceToken != nil else { return false }
        phase = .confirmed
        return true
    }

    public mutating func deferRestoration(_ id: UUID) -> Bool {
        guard generation == id, phase == .dispatched else { return false }
        phase = .unconfirmed
        return true
    }

    public mutating func offerManualFallback(_ id: UUID) -> Bool {
        guard generation == id, phase == .awaitingTarget else { return false }
        phase = .failed
        return true
    }

    @discardableResult
    public mutating func finish(_ id: UUID, _ end: End) -> Restoration {
        guard generation == id else { return .none }
        let restoreFold = ownsExpansion
        generation = nil
        ownsExpansion = false
        linkedSurfaceToken = nil
        switch end {
        case .finished: phase = .finished
        case .cancelled, .userOverride, .safety: phase = .cancelled
        case .failed: phase = .failed
        case .unconfirmed: phase = .unconfirmed
        }
        switch end {
        case .safety: return .keepExpanded
        case .userOverride: return .none
        default: return restoreFold ? .fold : .none
        }
    }
}

// MARK: - Screen selection

public enum FoldedPanelTrigger: String, Sendable, Equatable {
    case menu, hotkey, hover, click
    /// Explicit command-line entry. Unlike the automatic triggers it is never
    /// implied by a fold-state change; the user asked for the shelf directly.
    case command
}

// MARK: - Automatic presentation after ordinary expansion

public enum FoldedPanelAutoPresentDecision: Sendable, Equatable {
    case present(FoldedPanelTrigger)
    case reveal
    case suppress(String)
}

/// Decides whether revealing an already-open shelf must start a read.
///
/// The shelf can outlive a failed read: the window stays visible with no rows,
/// and every later entry only calls `revealShelf()`. That used to leave the
/// panel saying "not read yet" forever. Only an empty, needs-snapshot panel
/// with no read or menu handoff in flight may start one.
public enum FoldedPanelReadEntryPolicy {
    public static func shouldReadOnReveal(
        itemsEmpty: Bool,
        needsSnapshot: Bool,
        isReading: Bool,
        handoffActive: Bool,
        axTrusted: Bool,
        surfaceHoldPending: Bool = false
    ) -> Bool {
        itemsEmpty && needsSnapshot && !isReading && !handoffActive && axTrusted
            && !surfaceHoldPending
    }
}

/// One rule for "may a read fold the bar now?".
///
/// Reading samples the hidden group in the folded layout. While an action's
/// native surface is unproven, folding is exactly what must not happen, so the
/// read is refused with an actionable message instead of folding (and instead
/// of pretending an expanded read could see the hidden group). A bar that is
/// already folded does not change state, so reading there stays allowed.
public enum FoldedPanelSurfaceHoldPolicy {
    public static func blocksRead(holdPending: Bool, collapsed: Bool) -> Bool {
        holdPending && !collapsed
    }
}

/// Only an expansion the user asked for by hovering, clicking the arrow or
/// pressing the fold shortcut may bring the shelf up. Menu/CLI/restore and the
/// panel's own handoff transactions must never do it implicitly.
public enum FoldedPanelAutoPresentation {
    public static func trigger(for reason: String) -> FoldedPanelTrigger? {
        switch reason {
        case "hover": return .hover
        case "click": return .click
        case "hotkey": return .hotkey
        default: return nil
        }
    }

    public static func decide(
        reason: String,
        panelEnabled: Bool,
        engineAvailable: Bool,
        safeMode: Bool,
        pendingRestoration: Bool,
        menuOpen: Bool,
        alreadyVisible: Bool,
        surfaceHoldPending: Bool = false
    ) -> FoldedPanelAutoPresentDecision {
        guard let trigger = trigger(for: reason) else {
            return .suppress("reasonNotEligible")
        }
        guard panelEnabled else { return .suppress("panelDisabled") }
        guard engineAvailable else { return .suppress("engineUnavailable") }
        guard !safeMode else { return .suppress("safeMode") }
        guard !pendingRestoration else { return .suppress("handoffPending") }
        guard !surfaceHoldPending else { return .suppress("surfaceHoldPending") }
        guard !menuOpen else { return .suppress("menuOpen") }
        return alreadyVisible ? .reveal : .present(trigger)
    }
}

// MARK: - Pointer-leave close policy

/// Pure pointer-leave policy for the folded shelf.
///
/// Two real-world facts shape it:
///
/// 1. The shelf sits under the notch display while the trigger (arrow, hover or
///    hotkey) can live on another display. Crossing displays takes far longer
///    than the old flat 0.6 s, so cross-display leaves get a longer budget.
/// 2. An untouched `needsSnapshot` panel is the only entry point to a usable
///    shelf ("Expand and read"). Auto-closing it would make reading
///    unreachable, so the first read is never auto-closed; Esc, the close
///    button, an outside click and explicit state changes still close it.
public struct FoldedPanelDwellPolicy: Sendable, Equatable {
    public static let leaveDelay: TimeInterval = 0.6
    public static let crossScreenLeaveDelay: TimeInterval = 2.5

    private var hasEntered = false
    private var leaveStartedAt: Date?

    public init() {}

    public mutating func reset() {
        hasEntered = false
        leaveStartedAt = nil
    }

    /// Returns true when the caller should close the shelf.
    ///
    /// - Parameters:
    ///   - pointerInsidePanel: the pointer is over the shelf window.
    ///   - pointerInsideMenuBar: the pointer is in any menu bar band, or a
    ///     native menu is open (the caller treats an open menu as "inside").
    ///   - pointerOnPanelDisplay: the pointer is on the display that hosts the
    ///     shelf. False selects the cross-display grace.
    ///   - awaitingFirstRead: the shelf has no accepted rows yet. No automatic
    ///     close happens in this state.
    public mutating func update(
        pointerInsidePanel: Bool,
        pointerInsideMenuBar: Bool,
        pointerOnPanelDisplay: Bool = true,
        awaitingFirstRead: Bool = false,
        now: Date
    ) -> Bool {
        if pointerInsidePanel || pointerInsideMenuBar {
            hasEntered = true
            leaveStartedAt = nil
            return false
        }
        guard !awaitingFirstRead else {
            // The prompt must survive until the user reads, closes or clicks
            // elsewhere. Keep the timer unarmed so the normal budget starts
            // from the first tick after rows exist.
            leaveStartedAt = nil
            return false
        }
        guard hasEntered else { return false }
        guard let leaveStartedAt else {
            self.leaveStartedAt = now
            return false
        }
        let delay = pointerOnPanelDisplay ? Self.leaveDelay : Self.crossScreenLeaveDelay
        return now.timeIntervalSince(leaveStartedAt) >= delay
    }
}

// MARK: - Resign-key close policy

/// Focus loss is not the same as pointer leave. The shelf is a nonactivating
/// panel on the notch display; another app taking focus must not dismiss the
/// only "read hidden icons" prompt, and a cross-display shelf must survive the
/// user working on the other display. Same-display ready panels still close on
/// an outside click, which is the expected dismissal.
public enum FoldedPanelResignPolicy {
    public static func shouldClose(
        awaitingFirstRead: Bool,
        pointerOnPanelDisplay: Bool
    ) -> Bool {
        guard !awaitingFirstRead else { return false }
        return pointerOnPanelDisplay
    }
}

// MARK: - Auto-collapse occupancy

public enum FoldedPanelAutoCollapsePolicy {
    /// An unproven native surface keeps auto-collapse held even after the
    /// panel is gone: the bar must stay expanded until (a)-(d) clear the hold.
    public static func shouldHold(
        panelVisible: Bool,
        handoffActive: Bool,
        reading: Bool,
        surfaceHold: Bool = false
    ) -> Bool {
        panelVisible || handoffActive || reading || surfaceHold
    }
}

public struct FoldedPanelScreenCandidates: Sendable, Equatable {
    public var notchCount: Int
    public var pointerIndex: Int?
    public var arrowIndex: Int?
    public var primaryIndex: Int?

    public init(notchCount: Int, pointerIndex: Int? = nil, arrowIndex: Int? = nil, primaryIndex: Int? = nil) {
        self.notchCount = notchCount
        self.pointerIndex = pointerIndex
        self.arrowIndex = arrowIndex
        self.primaryIndex = primaryIndex
    }
}

public enum FoldedPanelScreenSelection: Sendable, Equatable {
    case menuOrigin(Int)
    case arrow(Int)
    case primary(Int)
    case unique(Int)
    case none

    public static func choose(
        trigger: FoldedPanelTrigger,
        candidates: FoldedPanelScreenCandidates
    ) -> FoldedPanelScreenSelection {
        guard candidates.notchCount > 0 else { return .none }
        if trigger == .menu, let pointer = candidates.pointerIndex {
            return .menuOrigin(pointer)
        }
        if let arrow = candidates.arrowIndex {
            return .arrow(arrow)
        }
        if let primary = candidates.primaryIndex {
            return .primary(primary)
        }
        if candidates.notchCount == 1 {
            return .unique(0)
        }
        return .none
    }
}

// MARK: - Native surface events

public enum NativeSurfaceUnavailableReason: String, Sendable, Equatable {
    case accessibilityUnavailable
    case baselineMenuPresent
    case baselineUnreadable
    case targetChildrenUnreadable
    case tokenMismatch
    case noRelation
}

public enum NativeSurfaceEvent: Sendable, Equatable {
    /// A public AX relation proves this new surface belongs to the clicked
    /// target state item.
    case linkedOpen(token: String)
    /// The same linked surface is reliably closed.
    case linkedClosed(token: String)
    /// A new surface exists but causality cannot be proven.
    case candidate
    /// Observation source is incomplete or unavailable.
    case unavailable(NativeSurfaceUnavailableReason)
}

public enum NativeSurfaceState: Sendable, Equatable {
    case waiting
    case open(String)
    case closed(String)
}

public enum NativeSurfaceTransition: Sendable, Equatable {
    case waiting
    case closed(String)
}

/// Pure event contract for one handoff's native-surface observation.
///
/// The production actor supplies only "menu visible now" / "children readable
/// now"; this machine owns the token scope and guarantees that once a linked
/// open is emitted, a later readable empty poll still produces linkedClosed.
/// Candidate or unreadable polls in between never erase the open state.
public struct NativeSurfaceObservationMachine: Sendable, Equatable {
    public enum StartResult: Sendable, Equatable {
        case observing(token: String)
        case unavailable(NativeSurfaceUnavailableReason)
    }

    private var token: String?
    private var opened = false

    public init() {}

    public mutating func start(token: String, baselineMenuPresent: Bool) -> StartResult {
        self.token = nil
        opened = false
        guard !token.isEmpty else { return .unavailable(.baselineUnreadable) }
        guard !baselineMenuPresent else { return .unavailable(.baselineMenuPresent) }
        self.token = token
        return .observing(token: token)
    }

    /// `menuPresent == nil` means this poll could not read the target's AX
    /// children. It must not erase the opened state.
    public mutating func poll(token: String, menuPresent: Bool?) -> NativeSurfaceEvent {
        guard self.token == token else { return .unavailable(.tokenMismatch) }
        guard let menuPresent else { return .unavailable(.targetChildrenUnreadable) }
        if menuPresent {
            guard !opened else { return .candidate }
            opened = true
            return .linkedOpen(token: token)
        }
        guard opened else { return .candidate }
        opened = false
        return .linkedClosed(token: token)
    }
}

/// Token-scoped observation tracker. Only linkedOpen(token) followed by the
/// same token's linkedClosed can authorize automatic restoration. Candidate,
/// unavailable, unrelated and reversed events never do.
public struct NativeSurfaceTracker: Sendable {
    public private(set) var state: NativeSurfaceState = .waiting

    public init() {}

    public mutating func receive(_ event: NativeSurfaceEvent) -> NativeSurfaceTransition {
        switch event {
        case .linkedOpen(let token):
            guard case .waiting = state, !token.isEmpty else { return .waiting }
            state = .open(token)
            return .waiting
        case .linkedClosed(let token):
            guard case .open(let current) = state, current == token else {
                return .waiting
            }
            state = .closed(token)
            return .closed(token)
        case .candidate, .unavailable:
            return .waiting
        }
    }
}

// MARK: - Surface window evidence

/// One in-memory window-list snapshot used only as conservative evidence.
///
/// It stores window ids, not titles, coordinates, app names or log output.
/// `visibleWindowIDs` contains only the target process's on-screen windows;
/// `menuWindowIDs` contains every global layer-101 window. The caller must
/// treat a nil snapshot as unknown, never as an empty list.
public struct SurfaceWindowSnapshot: Sendable, Equatable {
    public var targetPID: Int32
    public var visibleWindowIDs: Set<UInt32>
    public var menuWindowIDs: Set<UInt32>

    public init(
        targetPID: Int32,
        visibleWindowIDs: Set<UInt32>,
        menuWindowIDs: Set<UInt32>
    ) {
        self.targetPID = targetPID
        self.visibleWindowIDs = visibleWindowIDs
        self.menuWindowIDs = menuWindowIDs
    }
}

/// What a before/after window comparison can prove. There is deliberately no
/// `confirmed` case: a new window or a layer-101 surface never proves that this
/// request opened the target's menu.
public enum SurfaceWindowEvidence: Sendable, Equatable {
    case unknown
    case none
    /// The target process gained a new on-screen window. Still only a
    /// candidate: a window is not proof that a menu opened.
    case candidateSameProcess
    /// A new global layer-101 window appeared. The public window list cannot
    /// prove which process owns it, so the copy must not attribute it to the
    /// target.
    case candidateOtherProcess

    public var isCandidate: Bool {
        switch self {
        case .candidateSameProcess, .candidateOtherProcess:
            return true
        case .unknown, .none:
            return false
        }
    }
}

public enum SurfaceWindowEvidencePolicy {
    public static func evaluate(
        baseline: SurfaceWindowSnapshot?,
        current: SurfaceWindowSnapshot?
    ) -> SurfaceWindowEvidence {
        guard let baseline, let current,
              baseline.targetPID == current.targetPID else {
            return .unknown
        }
        let newVisible = current.visibleWindowIDs.subtracting(baseline.visibleWindowIDs)
        let newMenus = current.menuWindowIDs.subtracting(baseline.menuWindowIDs)
        // A new window of the target process is the stronger (still
        // non-causal) evidence. A new menu-class window owned by an unknown
        // process is reported separately so the copy never claims it belongs
        // to the target icon.
        if !newVisible.isEmpty { return .candidateSameProcess }
        if !newMenus.isEmpty { return .candidateOtherProcess }
        return .none
    }
}

/// Deadline reason for the target's own AX children. The last readable sample
/// wins: an older readable-empty poll must never erase a later unreadable one.
public enum FoldedPanelSurfaceDeadline {
    public static func unavailableReason(
        baselineReason: NativeSurfaceUnavailableReason?,
        lastReadable: Bool?,
        observedLinkedOpen: Bool
    ) -> NativeSurfaceUnavailableReason? {
        guard !observedLinkedOpen else { return nil }
        switch lastReadable {
        case true?: return .noRelation
        case false?: return .targetChildrenUnreadable
        case nil:
            return baselineReason ?? .targetChildrenUnreadable
        }
    }
}

// MARK: - Unconfirmed hold release

public enum FoldedPanelUnconfirmedRelease: Sendable, Equatable {
    case release
    case keep(String)
}

/// Conservative release policy for an unconfirmed handoff.
///
/// Release is not "the menu closed": it only says the window baseline is fully
/// readable, there is no layer-101 window now, and no new target window
/// appeared. A nil snapshot, a busy barrier, a changed process or any candidate
/// window keeps the hold and the manual restore entry.
public enum FoldedPanelUnconfirmedReleasePolicy {
    public static func decide(
        phaseIsUnconfirmed: Bool,
        barrierBusy: Bool,
        processSame: Bool,
        baseline: SurfaceWindowSnapshot?,
        current: SurfaceWindowSnapshot?
    ) -> FoldedPanelUnconfirmedRelease {
        guard phaseIsUnconfirmed else { return .keep("notUnconfirmed") }
        guard !barrierBusy else { return .keep("foldGateBusy") }
        guard processSame else { return .keep("processChanged") }
        guard baseline != nil else { return .keep("baselineUnreadable") }
        guard let current else { return .keep("windowListUnreadable") }
        guard current.menuWindowIDs.isEmpty else { return .keep("menuWindowPresent") }
        switch SurfaceWindowEvidencePolicy.evaluate(baseline: baseline, current: current) {
        case .unknown:
            return .keep("windowListUnreadable")
        case .candidateSameProcess, .candidateOtherProcess:
            // The evidence source changes the copy only. Both candidates keep
            // the hold: neither proves a surface closed.
            return .keep("candidateWindow")
        case .none:
            return .release
        }
    }
}

// MARK: - Target geometry (AX global top-left)

public enum NotchPanelTargetGeometry {
    public static func axFrame(fromAppKit frame: CGRect, primaryTop: CGFloat) -> CGRect {
        CGRect(x: frame.minX, y: primaryTop - frame.maxY, width: frame.width, height: frame.height)
    }
}

// MARK: - Two-read snapshot policy

/// Wraps one real AX object so two independent reads of the same remote
/// element compare equal via CFEqual. Text hashes are never identity.
public struct FoldedPanelElementIdentity: @unchecked Sendable, Equatable {
    public let element: AXUIElement

    public init(_ element: AXUIElement) {
        self.element = element
    }

    public static func == (lhs: FoldedPanelElementIdentity, rhs: FoldedPanelElementIdentity) -> Bool {
        CFEqual(lhs.element, rhs.element)
    }
}

public struct FoldedPanelCandidate: Sendable, Equatable {
    public var bundleID: String
    public var pid: Int32
    public var launchDate: Date?
    public var frame: CGRect
    public var identifier: String
    public var element: FoldedPanelElementIdentity
    public var isHidden: Bool
    public var isOnScreen: Bool

    public init(
        bundleID: String,
        pid: Int32,
        launchDate: Date?,
        frame: CGRect,
        identifier: String,
        element: FoldedPanelElementIdentity,
        isHidden: Bool,
        isOnScreen: Bool
    ) {
        self.bundleID = bundleID
        self.pid = pid
        self.launchDate = launchDate
        self.frame = frame
        self.identifier = identifier
        self.element = element
        self.isHidden = isHidden
        self.isOnScreen = isOnScreen
    }
}

/// Read-only completeness evidence for one scan. Any unreadable app or item
/// makes the whole scan untrusted: an empty children array must never be
/// mistaken for "this app has no extras".
public struct FoldedPanelScanIntegrity: Sendable, Equatable {
    public var timedOutApps: Int
    public var failedApps: Int
    public var unreadableItems: Int

    public init(
        timedOutApps: Int = 0,
        failedApps: Int = 0,
        unreadableItems: Int = 0
    ) {
        self.timedOutApps = timedOutApps
        self.failedApps = failedApps
        self.unreadableItems = unreadableItems
    }

    public static let complete = FoldedPanelScanIntegrity()

    public var isComplete: Bool {
        timedOutApps == 0 && failedApps == 0 && unreadableItems == 0
    }

    public static func combine(
        _ first: FoldedPanelScanIntegrity,
        _ second: FoldedPanelScanIntegrity
    ) -> FoldedPanelScanIntegrity {
        FoldedPanelScanIntegrity(
            timedOutApps: first.timedOutApps + second.timedOutApps,
            failedApps: first.failedApps + second.failedApps,
            unreadableItems: first.unreadableItems + second.unreadableItems
        )
    }
}

public enum FoldedPanelReadPolicy {
    /// Action decision for one two-read load.
    ///
    /// Two independently observed reads that pair on bundle, pid, launch date,
    /// slot and the actual AX element are reliable rows even when some *other*
    /// app or item could not be read. Discarding those rows is what turned a
    /// partially readable machine into a permanently empty panel. The outcome
    /// keeps the limitation explicit instead of pretending completeness.
    public static func evaluate(
        first: [FoldedPanelCandidate],
        second: [FoldedPanelCandidate],
        integrity: FoldedPanelScanIntegrity,
        structurallyComplete: Bool
    ) -> FoldedPanelReadOutcome {
        switch pairing(first, second) {
        case .empty:
            return .emptyUnconfirmed
        case .identityChanged:
            return .identityChanged
        case .unstable:
            return .unstable
        case .paired:
            return (integrity.isComplete && structurallyComplete)
                ? .complete
                : .completeLimited
        }
    }

    private enum Pairing {
        case empty
        case paired
        case unstable
        case identityChanged
    }

    /// Pairs by the complete observable slot first, then requires the actual AX
    /// object to be CFEqual. Two different elements in the same slot are a
    /// replacement, not a stable read.
    private static func pairing(
        _ first: [FoldedPanelCandidate],
        _ second: [FoldedPanelCandidate]
    ) -> Pairing {
        if first.isEmpty || second.isEmpty { return .empty }
        guard first.count == second.count else { return .unstable }
        var unmatched = second
        for item in first {
            let matches = unmatched.indices.filter { index in
                structurallyEqual(unmatched[index], item)
            }
            guard matches.count == 1 else { return .unstable }
            let other = unmatched.remove(at: matches[0])
            guard other.element == item.element else { return .identityChanged }
        }
        return unmatched.isEmpty ? .paired : .unstable
    }

    private static func structurallyEqual(
        _ lhs: FoldedPanelCandidate,
        _ rhs: FoldedPanelCandidate
    ) -> Bool {
        lhs.bundleID == rhs.bundleID
            && lhs.pid == rhs.pid
            && lhs.launchDate == rhs.launchDate
            && lhs.identifier == rhs.identifier
            && lhs.isHidden == rhs.isHidden
            && lhs.isOnScreen == rhs.isOnScreen
            && framesEqual(lhs.frame, rhs.frame)
    }

    private static func framesEqual(_ lhs: CGRect, _ rhs: CGRect) -> Bool {
        abs(lhs.minX - rhs.minX) <= 2
            && abs(lhs.minY - rhs.minY) <= 2
            && abs(lhs.width - rhs.width) <= 2
            && abs(lhs.height - rhs.height) <= 2
    }
}

/// What the panel may show after one two-read load.
public enum FoldedPanelReadOutcome: Sendable, Equatable {
    /// Complete hidden set, fully readable.
    case complete
    /// Stable rows exist, but at least one app/item elsewhere was unreadable.
    /// The list may be incomplete; the rows that exist are real.
    case completeLimited
    /// Two reads both returned nothing. Never treated as a proven empty bar.
    case emptyUnconfirmed
    /// Two reads disagreed on the row set or slot; nothing is trustworthy.
    case unstable
    /// The same slot now holds a different AX element.
    case identityChanged

    /// Stable reason code for the model and the view. Nil means success.
    public var reasonCode: String? {
        switch self {
        case .complete: return nil
        case .completeLimited: return "readLimited"
        case .emptyUnconfirmed: return "readEmptyUnconfirmed"
        case .unstable: return "readUnstable"
        case .identityChanged: return "readIdentityChanged"
        }
    }

    /// Stable verdict string for diagnostics and events.
    public var verdictName: String {
        switch self {
        case .complete: return "complete"
        case .completeLimited: return "completeLimited"
        case .emptyUnconfirmed: return "emptyUnconfirmed"
        case .unstable: return "incomplete"
        case .identityChanged: return "identityChanged"
        }
    }
}

/// Hidden-group classification in global AX coordinates.
///
/// The separator's own right edge is the real boundary between the hidden and
/// visible groups. Menu bar extras are mirrored onto every display, and a
/// mirrored bar is laid out from its *right* edge: the arrow sits ~370 pt from
/// the right edge on both the 1920 pt external display and the 1470 pt built-in
/// display. Comparing display-relative x from the left edge (or comparing a
/// global item x with a separator on another display) silently mixes spaces.
/// The boundary therefore travels to the item's own display using the
/// separator's right-edge inset.
public enum FoldedPanelClassification {
    public static func isHidden(
        frame: CGRect,
        separator: CGRect?,
        arrow: CGRect,
        screens: [Rect]
    ) -> Bool {
        let reference: CGRect
        if let separator, separator.width > 0, separator.height > 0,
           [separator.minX, separator.minY, separator.width, separator.height]
               .allSatisfy(\.isFinite) {
            reference = separator
        } else if [arrow.minX, arrow.minY, arrow.width, arrow.height]
            .allSatisfy(\.isFinite) {
            reference = arrow
        } else {
            return false
        }

        // Same display (or no usable screen rect): a global comparison is exact.
        // The reference belongs to the display that owns its *right edge* (the
        // boundary), not its midpoint: a collapsed separator is 3856 pt wide and
        // its midpoint can sit on another display.
        let referenceHost = hostScreen(
            at: CGPoint(x: reference.maxX - 1, y: reference.midY),
            screens: screens
        )
        let itemHost = hostScreen(
            at: CGPoint(x: frame.midX, y: frame.midY),
            screens: screens
        )
        if let referenceHost, let itemHost, referenceHost != itemHost {
            let rightInset = referenceHost.x + referenceHost.width - Double(reference.maxX)
            let mirroredBoundary = itemHost.x + itemHost.width - rightInset
            return Double(frame.maxX) <= mirroredBoundary + 2
        }
        // Parked outside every display while collapsed: being left of the
        // reference is enough, and the global comparison stays exact.
        return frame.maxX <= reference.maxX + 2
    }

    private static func hostScreen(at point: CGPoint, screens: [Rect]) -> Rect? {
        screens.first { screen in
            point.x >= screen.x - 2 && point.x <= screen.x + screen.width + 2
                && point.y >= screen.y - 2 && point.y <= screen.y + screen.height + 2
        }
    }
}

// MARK: - Runtime diagnostics

public enum FoldedPanelPresentStage: String, Sendable, Equatable {
    case screen, geometry, context, present, window, opened
}

public enum FoldedPanelPresentOutcome: String, Sendable, Equatable {
    case opened, revealed, unavailable
}

/// Last present attempt, reduced to stable step/code values so `doctor` can
/// tell screen selection, geometry, context and window failures apart. The
/// panel size is our own window size, never user content or screen coordinates.
public struct FoldedPanelPresentRecord: Sendable, Equatable {
    public var stage: FoldedPanelPresentStage
    public var outcome: FoldedPanelPresentOutcome
    public var code: String?
    public var displayID: UInt32?
    public var panelWidth: Double?
    public var panelHeight: Double?

    public init(
        stage: FoldedPanelPresentStage,
        outcome: FoldedPanelPresentOutcome,
        code: String?,
        displayID: UInt32?,
        panelWidth: Double? = nil,
        panelHeight: Double? = nil
    ) {
        self.stage = stage
        self.outcome = outcome
        self.code = code
        self.displayID = displayID
        self.panelWidth = panelWidth
        self.panelHeight = panelHeight
    }

    public func json() -> JSONValue {
        var object: [String: JSONValue] = [
            "stage": .string(stage.rawValue),
            "outcome": .string(outcome.rawValue),
            "displayID": displayID.map { .number(Double($0)) } ?? .null,
            "panelWidth": panelWidth.map { .number($0) } ?? .null,
            "panelHeight": panelHeight.map { .number($0) } ?? .null,
        ]
        if let code {
            object["code"] = .string(code)
        } else {
            object["code"] = .null
        }
        return .object(object)
    }
}


/// The geometry that made the action gate refuse a target as notch-covered.
///
/// This is the one deliberate exception to the "counts only" rule: the notch
/// refusal is a geometry bug until the live frames are visible. It carries no
/// display name, app name, window title, AX identifier or window id.
public struct FoldedPanelGeometryRejection: Sendable, Equatable {
    public var targetFrame: CGRect
    public var separatorFrame: CGRect
    public var targetBandDisplayID: UInt32?
    public var separatorBandDisplayID: UInt32?
    public var notchRect: CGRect?
    /// Stable source label such as `pinnedExtras` or `finalValidation`.
    public var liveFrameSource: String

    public init(
        targetFrame: CGRect,
        separatorFrame: CGRect,
        targetBandDisplayID: UInt32?,
        separatorBandDisplayID: UInt32?,
        notchRect: CGRect?,
        liveFrameSource: String
    ) {
        self.targetFrame = targetFrame
        self.separatorFrame = separatorFrame
        self.targetBandDisplayID = targetBandDisplayID
        self.separatorBandDisplayID = separatorBandDisplayID
        self.notchRect = notchRect
        self.liveFrameSource = liveFrameSource
    }
}

/// One shared field set for every panel event.
///
/// Only stable reason codes, stages, booleans and numeric display ids belong
/// here. Display names, app names, window titles, AX identifiers and menu
/// content must never be added. Coordinates are reserved for the explicit
/// `panel_geometry_rejected` refusal, where they are the whole point: they
/// identify which band and notch rejected the live target.
public enum FoldedPanelDiagnostics {
    public static let windowShownEvent = "panel_window_shown"
    public static let windowClosedEvent = "panel_window_closed"
    public static let windowResizedEvent = "panel_window_resized"
    public static let readStartedEvent = "panel_read_started"
    public static let readFinishedEvent = "panel_read_finished"
    public static let attemptEvent = "panel_attempt"
    public static let unavailableEvent = "panel_unavailable"
    public static let activationRefusedEvent = "panel_activation_refused"
    public static let activationEndEvent = "panel_activation_end"
    /// Geometry-only refusal diagnostic. Emitted when the notch gate refuses a
    /// live target, so the frames and bands that produced the decision are
    /// visible. It intentionally carries coordinates (unlike the other panel
    /// events) and is the only event allowed to do so.
    public static let geometryRejectedEvent = "panel_geometry_rejected"
    /// This event is emitted before the send to record the configured AX
    /// messaging budget. It is not a timeout and its reason is a stable enum,
    /// never a duration.
    public static let activationBudgetEvent = "panel_activation_timeout"
    public static let activationBudgetReason = "configuredBudget"
    /// A physical right-click was refused only because event-synthesis
    /// permission is missing. The footer may offer the explicit request
    /// button; the event itself never requests permission.
    public static let eventAccessRefusedEvent = "panel_event_access_refused"
    /// Read-only synthetic transport diagnostic. Contains stable transport,
    /// send, observation and hold enum values only; never coordinates or
    /// window ids.
    public static let syntheticSendEvent = "panel_synthetic_send"
    public static let syntheticObservationEvent = "panel_synthetic_observation"
    /// Correlated physical-right-click request diagnostic. It carries only a
    /// short random tag and stable enum/code fields.
    public static let requestEvent = "panel_request"

    public static func windowDetails(
        trigger: String,
        reason: String,
        displayID: UInt32?,
        sameDisplay: Bool,
        bandCount: Int,
        collapsed: Bool,
        panelWidth: Double? = nil,
        panelHeight: Double? = nil
    ) -> [String: JSONValue] {
        [
            "trigger": .string(trigger),
            "reason": .string(reason),
            "displayID": displayID.map { .number(Double($0)) } ?? .null,
            "sameDisplay": .bool(sameDisplay),
            "bandCount": .number(Double(bandCount)),
            "collapsed": .bool(collapsed),
            // Our own window size, not user content and not screen coordinates.
            "panelWidth": panelWidth.map { .number($0) } ?? .null,
            "panelHeight": panelHeight.map { .number($0) } ?? .null,
        ]
    }

    /// Counts-only field set for one read. `verdict` and `reason` are stable
    /// enum values; everything else is a count or a boolean. Never app names,
    /// titles, identifiers, coordinates or menu content.
    public static func readDetails(
        verdict: String,
        reason: String? = nil,
        scannedApps: Int = 0,
        timedOut: Int = 0,
        failed: Int = 0,
        unreadable: Int = 0,
        hidden: Int = 0,
        offscreen: Int = 0,
        bandCount: Int = 0,
        structurallyComplete: Bool = false,
        integrityComplete: Bool = false
    ) -> [String: JSONValue] {
        [
            "verdict": .string(verdict),
            "reason": reason.map { JSONValue.string($0) } ?? .null,
            "scannedApps": .number(Double(max(0, scannedApps))),
            "timedOut": .number(Double(max(0, timedOut))),
            "failed": .number(Double(max(0, failed))),
            "unreadable": .number(Double(max(0, unreadable))),
            "hidden": .number(Double(max(0, hidden))),
            "offscreen": .number(Double(max(0, offscreen))),
            "bandCount": .number(Double(max(0, bandCount))),
            "structurallyComplete": .bool(structurallyComplete),
            "integrityComplete": .bool(integrityComplete),
        ]
    }

    /// Geometry for one notch refusal. The frames are in global AX coordinates;
    /// the band ids say which display owned the live target and the separator
    /// boundary. Never add names, titles, identifiers or window ids.
    public static func geometryRejectedDetails(
        _ rejection: FoldedPanelGeometryRejection
    ) -> [String: JSONValue] {
        [
            "reason": .string("targetUnderNotch"),
            "targetFrame": rectJSON(rejection.targetFrame),
            "separatorFrame": rectJSON(rejection.separatorFrame),
            "targetBandDisplayID": rejection.targetBandDisplayID.map {
                .number(Double($0))
            } ?? .null,
            "separatorBandDisplayID": rejection.separatorBandDisplayID.map {
                .number(Double($0))
            } ?? .null,
            "notchRect": rejection.notchRect.map(rectJSON) ?? .null,
            "liveFrameSource": .string(rejection.liveFrameSource),
        ]
    }

    private static func rectJSON(_ rect: CGRect) -> JSONValue {
        .object([
            "x": .number(Double(rect.minX)),
            "y": .number(Double(rect.minY)),
            "width": .number(Double(rect.width)),
            "height": .number(Double(rect.height)),
        ])
    }

    public static func eventDetails(
        reason: String,
        stage: String,
        displayID: UInt32?,
        menuBarDisplayID: UInt32?
    ) -> [String: JSONValue] {
        [
            "reason": .string(reason),
            "stage": .string(stage),
            "displayID": displayID.map { .number(Double($0)) } ?? .null,
            "menuBarDisplayID": menuBarDisplayID.map { .number(Double($0)) } ?? .null,
            "sameDisplay": .bool(displayID != nil && menuBarDisplayID == displayID),
        ]
    }

    /// Short, non-identifying tag for one physical-right-click request.
    public static func requestTag(_ id: UUID) -> String {
        String(id.uuidString.prefix(8))
    }

    /// The only field set for `panel_request`. All values are stable enums or
    /// codes; never app/icon names, item ids, PIDs, window numbers, content,
    /// coordinates or device identity.
    public static func requestDetails(
        request: String,
        stage: String,
        reason: String? = nil,
        send: String? = nil,
        transport: String? = nil,
        action: String? = nil,
        hold: Bool? = nil,
        outcome: String? = nil
    ) -> [String: JSONValue] {
        var details: [String: JSONValue] = [
            "request": .string(request),
            "stage": .string(stage),
        ]
        if let reason { details["reason"] = .string(reason) }
        if let send { details["send"] = .string(send) }
        if let transport { details["transport"] = .string(transport) }
        if let action, !action.isEmpty { details["action"] = .string(action) }
        if let hold { details["hold"] = .bool(hold) }
        if let outcome { details["outcome"] = .string(outcome) }
        return details
    }
}

// MARK: - Guidance

public enum FoldedPanelGuidance {
    /// A cross-display band refusal cannot be fixed by re-reading the hidden
    /// list: the target lives outside the group this separator controls.
    /// Keeping the bar expanded and opening it in that menu bar is the next
    /// step, so the panel must not offer "read again" as the primary action.
    public static func isCrossDisplayRefusal(_ code: String?) -> Bool {
        code == "targetOnAnotherDisplay"
    }
}
