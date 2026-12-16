import Foundation

/// Pure, clock-injected decisions for the two interaction timers. Keeping them
/// out of AppKit makes the edge cases testable without a GUI.
public struct HoverStateMachine: Sendable {
    public private(set) var beganAt: Date?

    public init() {}

    public mutating func reset() {
        beganAt = nil
    }

    /// Returns true exactly once, when the pointer has stayed in an empty part
    /// of the menu bar for `delay` seconds.
    public mutating func update(
        inMenuBar: Bool,
        overItem: Bool,
        now: Date,
        delay: TimeInterval
    ) -> Bool {
        guard inMenuBar, !overItem else {
            beganAt = nil
            return false
        }
        if let beganAt {
            if now.timeIntervalSince(beganAt) >= delay {
                self.beganAt = nil
                return true
            }
            return false
        }
        beganAt = now
        return false
    }
}

public struct AutoCollapseStateMachine: Sendable {
    public private(set) var outsideSince: Date?

    public init() {}

    public mutating func reset() {
        outsideSince = nil
    }

    /// Returns true exactly once, when the pointer has been outside the menu
    /// bar (and no menu is open) for `delay` seconds.
    public mutating func update(
        inMenuBar: Bool,
        menuOpen: Bool,
        now: Date,
        delay: TimeInterval
    ) -> Bool {
        guard !inMenuBar, !menuOpen else {
            outsideSince = nil
            return false
        }
        if let outsideSince {
            if now.timeIntervalSince(outsideSince) >= delay {
                self.outsideSince = nil
                return true
            }
            return false
        }
        outsideSince = now
        return false
    }
}

// MARK: - Expansion origin + auto-collapse arming

/// Where one expansion came from. Auto-collapse may only be armed by a gesture
/// the user made (hover, arrow click, hotkey, menu). A panel transaction, a CLI
/// command, a settings toggle or a lifecycle restore must never create an
/// arming the user did not ask for — otherwise a bar the user never opened
/// folds on its own after the panel closes.
public enum ExpansionOrigin: String, Sendable, Equatable {
    case userInitiated
    case panelTransaction
    case startupRestore
    case cli
    case settings

    /// The fold request's reason string is the origin marker used everywhere
    /// else, so this is the single place that maps it. Anything unlisted is
    /// treated like a lifecycle restore: it never arms.
    public static func resolve(reason: String) -> ExpansionOrigin {
        switch reason {
        case "click", "hover", "hotkey", "menu", "hover-simulate":
            return .userInitiated
        case "panel-transaction":
            return .panelTransaction
        case "cli", "items.move", "items.move.restore", "selftest", "selftest-restore":
            return .cli
        case "settings", "panel-keep-expanded":
            return .settings
        default:
            return .startupRestore
        }
    }
}

/// The arming step that follows one fold-state change.
public enum AutoCollapseArmingAction: Sendable, Equatable {
    case arm
    case disarm
    /// Leave the current arming alone: neither create one nor clear it.
    case unchanged
}

public enum AutoCollapseArmingPolicy {
    /// One decision for every fold-state change. A fold always disarms. An
    /// expansion arms only for a user gesture; a panel transaction preserves
    /// whatever the user had already asked for.
    ///
    /// `unprovenSurfaceHold` outranks the origin. While an action's native
    /// surface may still be open, no fold-state change may leave auto-collapse
    /// armed: a settings/startup-restore expansion resolves to `.unchanged`
    /// everywhere else, and that is exactly how an old arming survived the
    /// panel closing and folded a bar whose menu was never proven closed.
    public static func action(
        collapsed: Bool,
        origin: ExpansionOrigin,
        unprovenSurfaceHold: Bool = false
    ) -> AutoCollapseArmingAction {
        if unprovenSurfaceHold { return .disarm }
        if collapsed { return .disarm }
        switch origin {
        case .userInitiated:
            return .arm
        case .panelTransaction:
            // The panel only restores an expansion it folded for a read. It
            // must not create an arming (the user never asked to expand) and
            // must not clear one the user already asked for.
            return .unchanged
        case .startupRestore, .cli, .settings:
            return .unchanged
        }
    }

    public static func arming(
        _ action: AutoCollapseArmingAction,
        wasArmed: Bool
    ) -> Bool {
        switch action {
        case .arm: return true
        case .disarm: return false
        case .unchanged: return wasArmed
        }
    }
}
