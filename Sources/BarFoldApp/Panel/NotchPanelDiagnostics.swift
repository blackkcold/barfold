import BarFoldProtocol
import Foundation

/// One read-only diagnostic snapshot for the optional notch panel.
///
/// It deliberately carries counts and booleans only: no item titles, app names,
/// AX identifiers or raw JSON. It is safe to expose through doctor/status.
struct NotchPanelDiagnostic: Sendable, Equatable {
    enum Outcome: String, Sendable {
        case disabled
        case notUserExpansion
        case collapsed
        case noToggle
        case noNotchScreen
        case permissionDenied
        case menuOpen
        case loading
        case ready
        case empty
        case timedOut
        case failed
        case closed
        case actionBlocked
    }

    var outcome: Outcome
    var at: Date
    var itemCount: Int
    var elapsedMilliseconds: Int
    var axTrusted: Bool
    var menuOpen: Bool
    var detail: String?

    func json() -> JSONValue {
        .object([
            "outcome": .string(outcome.rawValue),
            "at": .string(ISO8601DateFormatter().string(from: at)),
            "itemCount": .number(Double(itemCount)),
            "elapsedMs": .number(Double(elapsedMilliseconds)),
            "axTrusted": .bool(axTrusted),
            "menuOpen": .bool(menuOpen),
            "detail": detail.map(JSONValue.string) ?? .null,
        ])
    }
}

/// Result of one panel load. The second value at the callback site is elapsed
/// milliseconds, so the coordinator can keep one diagnostic shape for every
/// outcome.
enum NotchPanelLoadOutcome: Sendable, Equatable {
    case ready(count: Int)
    case empty
    case permissionDenied
    case timedOut(milliseconds: Int)
    case failed(String)
}
