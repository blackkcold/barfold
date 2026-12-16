import Foundation

/// Where one panel action request came from.
///
/// This type is internal to the app target on purpose: the control surface
/// (CLI) and the keyboard/VoiceOver entries can only choose `.press` or
/// `.showMenu`; they cannot construct `.tilePhysicalRightClick`. Only the
/// panel-local event monitor produces that case, and only after a complete
/// right-button down/up on one enabled tile.
enum FoldedPanelActionOrigin: Sendable, Equatable {
    case tilePress
    case tilePhysicalRightClick
    case tileControlClick
    case keyboard
    case voiceOver
    case controlCLI
    case retry

    /// The synthetic right-click transport is legal only for a physical
    /// right-click that began and ended on the same enabled tile.
    var allowsSyntheticRightClick: Bool {
        self == .tilePhysicalRightClick
    }
}

/// Which transport one resolved target is allowed to use. The transport is
/// chosen once, before any send; an AX failure never switches it.
enum FoldedPanelTransport: Sendable, Equatable {
    case axAction
    case syntheticRightClick

    /// Stable control/diagnostic spelling. Never derived from a localized
    /// message.
    var controlName: String {
        switch self {
        case .axAction: return "axAction"
        case .syntheticRightClick: return "syntheticRightClick"
        }
    }
}
