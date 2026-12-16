import AppKit
import Foundation

/// The target process one action may have opened a native surface in.
///
/// This is deliberately just the identity triple the process check needs:
/// pid, bundle id and launch date. It never carries titles, identifiers,
/// coordinates or menu content.
struct SurfaceProcessIdentity: Equatable, Sendable {
    var pid: Int32
    var bundleID: String
    var launchDate: Date?
}

/// One record of "an action reached the target and its native surface is not
/// proven closed". `intent` is diagnostic context: it answers "which request is
/// this hold protecting?" without re-deriving it from the handoff phase.
///
/// There is deliberately no timestamp. The hold has no time-based expiry (a
/// timeout would pretend closure), and a `since` field that nothing reads only
/// suggested one existed.
struct SurfaceHold: Equatable, Sendable {
    var target: SurfaceProcessIdentity
    var intent: FoldedPanelActionIntent
}

/// The single explicit source of truth for the "native surface may still be
/// open" protection.
///
/// Every protective rule — auto-collapse arming, read folding, close/finish
/// folding — consults this state. It is set when an action's send outcome is
/// `.sent`/`.maybeSent` (the handoff's `dispatched`/`confirmed`/`unconfirmed`
/// phases are only entered on that same path), and cleared only by:
///
/// (a) a reliable linked close of the same surface token,
/// (b) an explicit user fold that actually reached the engine,
/// (c) the user explicitly declaring the native surface closed,
/// (d) the target process instance changing or exiting.
///
/// No other path may clear it. In particular, ending a handoff (including
/// "keep expanded" and safety ends) never clears it.
enum SurfaceHoldState: Equatable, Sendable {
    case none
    case pendingUnproven(SurfaceHold)

    var isPending: Bool {
        if case .pendingUnproven = self { return true }
        return false
    }

    var hold: SurfaceHold? {
        if case .pendingUnproven(let hold) = self { return hold }
        return nil
    }
}

#if DEBUG
extension SurfaceProcessIdentity {
    /// The test process itself, so a seam-installed hold is not immediately
    /// cleared by the process-instance rule (d). It must use the exact same
    /// lookup as `processInstanceStatus` (not `NSRunningApplication.current`,
    /// whose launch date can be missing) or the identity reads as changed.
    static var currentProcess: SurfaceProcessIdentity {
        let pid = getpid()
        let app = NSRunningApplication(processIdentifier: pid)
        return SurfaceProcessIdentity(
            pid: pid,
            bundleID: app?.bundleIdentifier ?? "pid:\(pid)",
            launchDate: app?.launchDate
        )
    }
}
#endif
