import AppKit
import ApplicationServices
import BarFoldProtocol

/// The intent a control client asked for. The raw value is the stable CLI
/// spelling; the mapping is one-way and never widened (`showMenu` can never
/// become `press`).
enum FoldedPanelControlIntent: String {
    case press
    case showMenu

    var actionIntent: FoldedPanelActionIntent {
        switch self {
        case .press: return .press
        case .showMenu: return .showMenu
        }
    }
}

extension FoldedPanelActionIntent {
    /// Stable spelling shared by `panel.activate` and the action report.
    var controlName: String {
        switch self {
        case .press: return FoldedPanelControlIntent.press.rawValue
        case .showMenu: return FoldedPanelControlIntent.showMenu.rawValue
        }
    }
}

extension FoldedPanelSendOutcome {
    /// Stable send result name for the control response. Never derived from a
    /// localized message string.
    var controlName: String {
        switch self {
        case .sent: return "sent"
        case .maybeSent: return "maybeSent"
        case .notSent: return "notSent"
        }
    }
}

/// The one result a control activation can report. It is produced by the
/// production `activate` path; the control layer never sends AX itself.
enum FoldedPanelControlOutcome: Equatable {
    /// Refused before any AX action. `code` is the same stable code the UI
    /// path records in the event log.
    case refused(code: String, message: String)
    /// The single send was invoked. `transport` says which path ran (AX or
    /// one synthetic right click); `action` is the AX action name, empty for
    /// the synthetic transport. `surfaceHold` is the hold state immediately
    /// after the send settlement.
    case completed(
        intent: FoldedPanelActionIntent,
        transport: FoldedPanelTransport,
        action: String,
        send: FoldedPanelSendOutcome,
        surfaceHold: Bool
    )

    /// One stable code for diagnostics, without names, titles or coordinates.
    var stableCode: String {
        switch self {
        case .refused(let code, _):
            return code
        case .completed(_, _, _, let send, _):
            switch send {
            case .sent: return "sent"
            case .maybeSent(let code, _): return code
            case .notSent(let code, _): return code
            }
        }
    }
}

/// One control activation, from the CLI request to its terminal result.
struct FoldedPanelControlActionRecord: Equatable {
    var id: String
    var itemID: String
    var intent: FoldedPanelActionIntent
    var startedAt: Date
    var outcome: FoldedPanelControlOutcome?

    var isFinished: Bool { outcome != nil }
}

/// Pure JSON shapes for the control surface. Kept away from the controller so
/// the field set can be tested without a panel window or a real AX target.
enum FoldedPanelControlReport {
    struct ItemListing {
        var item: FoldedPanelItem
        /// Non-nil when the item cannot be activated right now. The controller
        /// derives it with the same rules `canAct` uses.
        var blockReason: String?
        /// Actions the target advertises, or nil when they could not be read.
        var advertisedActions: [String]?

        var isActionable: Bool { blockReason == nil && item.canRequestOpen }
    }

    static func itemsJSON(
        windowVisible: Bool,
        state: String,
        generation: Int,
        axTrusted: Bool,
        surfaceHold: String,
        items: [ItemListing]
    ) -> JSONValue {
        let actionable = items.filter(\.isActionable).count
        return .object([
            "open": .bool(true),
            "windowVisible": .bool(windowVisible),
            "state": .string(state),
            "generation": .number(Double(generation)),
            "axTrusted": .bool(axTrusted),
            "surfaceHold": .string(surfaceHold),
            "counts": .object([
                "total": .number(Double(items.count)),
                "actionable": .number(Double(actionable)),
                "disabled": .number(Double(items.count - actionable)),
            ]),
            "items": .array(items.map(itemJSON)),
        ])
    }

    static func itemJSON(_ listing: ItemListing) -> JSONValue {
        let item = listing.item
        let actionNames = listing.advertisedActions
        return .object([
            "id": .string(item.id),
            // The visible shelf caption (title, else app name). Window titles
            // are never part of this report.
            "name": .string(item.caption),
            "appName": .string(item.appName),
            "bundleID": .string(item.bundleID),
            "hostPID": .number(Double(item.hostPID)),
            "canRequestOpen": .bool(item.canRequestOpen),
            "canOpenDirectly": .bool(item.canOpenDirectly),
            "opensAfterExpansion": .bool(item.opensAfterExpansion),
            "identityConfirmed": .bool(item.identityConfirmed),
            "isUnderNotch": .bool(item.isUnderNotch),
            "isDuplicateID": .bool(item.isDuplicateID),
            "bandDisplayID": item.bandDisplayID.map { .number(Double($0)) } ?? .null,
            "advertisedActions": actionNames.map { names in
                .array(names.map { .string($0) })
            } ?? .null,
            "advertisesShowMenu": actionNames.map { names in
                .bool(names.contains(kAXShowMenuAction as String))
            } ?? .null,
            "actionable": .bool(listing.isActionable),
            "reason": listing.blockReason.map { .string($0) } ?? .null,
        ])
    }

    static func actionJSON(
        _ record: FoldedPanelControlActionRecord,
        surfaceHold: Bool
    ) -> JSONValue {
        .object([
            "id": .string(record.id),
            "state": .string(record.isFinished ? "done" : "running"),
            "itemID": .string(record.itemID),
            "intent": .string(record.intent.controlName),
            "elapsedMs": .number((Date().timeIntervalSince(record.startedAt) * 1000).rounded()),
            "surfaceHold": .bool(surfaceHold),
            "result": record.outcome.map(resultJSON) ?? .null,
        ])
    }

    /// The structured result of one activation. It never claims an action ran
    /// when the send outcome says otherwise.
    static func resultJSON(_ outcome: FoldedPanelControlOutcome) -> JSONValue {
        switch outcome {
        case .refused(let code, let message):
            return .object([
                "refused": .bool(true),
                "code": .string(code),
                "message": .string(message),
            ])
        case .completed(let intent, let transport, let action, let send, let surfaceHold):
            var object: [String: JSONValue] = [
                "refused": .bool(false),
                "intent": .string(intent.controlName),
                "transport": .string(transport.controlName),
                "action": .string(action),
                "send": .string(send.controlName),
                "surfaceHold": .bool(surfaceHold),
            ]
            switch send {
            case .sent:
                break
            case .maybeSent(let code, let message), .notSent(let code, let message):
                object["code"] = .string(code)
                object["message"] = .string(message)
            }
            return .object(object)
        }
    }

    static func holdJSON(
        hold: SurfaceHold?,
        canDeclareClosed: Bool,
        handoffPending: Bool,
        panelOpen: Bool
    ) -> JSONValue {
        .object([
            "state": .string(hold == nil ? "none" : "pendingUnproven"),
            "target": hold.map { hold in
                .object([
                    "bundleID": .string(hold.target.bundleID),
                    "pid": .number(Double(hold.target.pid)),
                ])
            } ?? .null,
            "intent": hold.map { .string($0.intent.controlName) } ?? .null,
            "canDeclareClosed": .bool(canDeclareClosed),
            "handoffPending": .bool(handoffPending),
            "panelOpen": .bool(panelOpen),
        ])
    }
}
