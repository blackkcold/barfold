import AppKit
import BarFoldProtocol

/// Why one row can or cannot be acted on.
///
/// `supported` only means the identity and screen guards passed and the row may
/// enter the pre-action identity check. It does not prove that a menu can be
/// opened beside the icon: that is still unverified, so the action service never
/// falls back to opening the menu at its native top-of-screen position.
struct NotchPanelCapability: Sendable, Equatable {
    enum Level: Sendable, Equatable {
        case supported
        case unverified
        case blocked
    }

    var level: Level
    var reason: String?

    var canOpenMenu: Bool { level == .supported }

    static let supported = NotchPanelCapability(level: .supported, reason: nil)

    static func unverified(_ reason: String) -> NotchPanelCapability {
        NotchPanelCapability(level: .unverified, reason: reason)
    }

    static func blocked(_ reason: String) -> NotchPanelCapability {
        NotchPanelCapability(level: .blocked, reason: reason)
    }
}

extension NotchPanelCapability {
    /// Reason order: duplicate fingerprint, off-screen, notch.
    /// Permission is handled by the model state, which clears rows entirely, so
    /// it is not repeated per row. Missing AX identifiers no longer block a
    /// row: identity is re-resolved by fingerprint right before an action.
    static func evaluate(
        isOnScreen: Bool,
        isUnderNotch: Bool,
        isDuplicateID: Bool
    ) -> NotchPanelCapability {
        if isDuplicateID {
            return .blocked(L10n.t(
                "同一 App 有多个无法区分的图标，暂时无法单独打开",
                "This app has multiple indistinguishable icons; cannot open one individually"
            ))
        }
        if !isOnScreen {
            return .blocked(L10n.t(
                "图标在屏幕外，无法打开；请使用原生菜单栏",
                "The icon is off-screen and cannot be opened; use the native menu bar"
            ))
        }
        if isUnderNotch {
            return .blocked(L10n.t(
                "图标被刘海遮挡，无法打开；请使用原生菜单栏",
                "The icon is covered by the notch and cannot be opened; use the native menu bar"
            ))
        }
        return .supported
    }
}

struct NotchPanelItem: Identifiable, Sendable, Equatable {
    /// Display identity. It is unique even when AX reports the same source
    /// identity for more than one row.
    let id: String
    /// Scan-time AX id, kept for display/diagnostics only. The action path
    /// resolves the real element by fingerprint instead of this string.
    let sourceID: String
    let bundleID: String
    let appName: String
    let title: String
    let detail: String
    /// Global AX frame recorded by the panel scan. This exact frame is the
    /// positional half of the fingerprint used before an action.
    let globalFrame: CGRect
    let globalX: Double
    let width: Double
    /// Accessibility identifier extracted from the scan id; empty for most
    /// third-party extras and never required for action.
    let identifier: String
    let isOnScreen: Bool
    let isUnderNotch: Bool
    let isDuplicateID: Bool
    let bundleOrdinal: Int
    let bundleCount: Int
    let capability: NotchPanelCapability

    var fingerprint: MenuBarItemFingerprint {
        MenuBarItemFingerprint(
            bundleID: bundleID,
            frame: globalFrame,
            title: title,
            detail: detail,
            identifier: identifier
        )
    }

    var caption: String {
        let base = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? appName
            : title
        guard bundleCount > 1 else { return base }
        return "\(base) \(bundleOrdinal)"
    }

    var isAvailable: Bool {
        capability.canOpenMenu
    }

    var unavailableReason: String? {
        capability.reason
    }
}

private struct NotchPanelRowDraft: Sendable {
    var sourceID: String
    var bundleID: String
    var appName: String
    var title: String
    var detail: String
    var globalFrame: CGRect
    var globalX: Double
    var width: Double
    var identifier: String
    var isOnScreen: Bool
    var isUnderNotch: Bool
    var isDuplicateID: Bool = false
    var bundleOrdinal: Int = 1
    var bundleCount: Int = 1
    var sourceOrdinal: Int = 1
}

/// Read-only model for the panel.
///
/// It deliberately uses a fresh `MenuBarItemCatalog` scan instead of
/// `CommandRouter.refreshItems`/`scanItems`: those adopt the live layout and can
/// write `layout.json`. Opening the panel must never change the user's layout.
@MainActor
final class NotchPanelModel: ObservableObject {
    enum State: Equatable {
        case idle
        case loading
        case ready
        case empty
        case permissionDenied
        case timedOut
        case failed(String)
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var items: [NotchPanelItem] = []
    @Published var message: String?

    var onChange: (() -> Void)?

    private let catalog = MenuBarItemCatalog()
    private var loadToken = UUID()

    func reset() {
        loadToken = UUID()
        state = .idle
        items = []
        message = nil
        onChange?()
    }

    func setTimedOut() {
        loadToken = UUID()
        state = .timedOut
        items = []
        message = nil
        onChange?()
    }

    /// Called when Accessibility is revoked while the panel is visible. Bumping
    /// the token makes any in-flight scan result stale, and clearing items
    /// prevents old actionable rows from remaining on screen.
    func setPermissionDenied() {
        loadToken = UUID()
        state = .permissionDenied
        items = []
        message = nil
        onChange?()
    }

    func load(arrowMinX: Double?, screens: [Rect], notch: Rect?, targetScreen: Rect?) {
        let token = UUID()
        loadToken = token
        state = .loading
        items = []
        message = nil
        onChange?()

        guard AXIsProcessTrusted() else {
            state = .permissionDenied
            onChange?()
            return
        }

        let catalog = self.catalog
        Task.detached(priority: .userInitiated) {
            let scan = catalog.scan(
                arrowMinX: arrowMinX,
                collapsed: false,
                screens: screens
            )

            guard scan.axTrusted else {
                await MainActor.run { [weak self] in
                    guard let self, self.loadToken == token else { return }
                    self.state = .permissionDenied
                    self.onChange?()
                }
                return
            }

            // Group the whole scan by the same fingerprint the action path
            // uses: bundle + rounded global frame + title + identifier. This
            // catches duplicates even when only one of them is a hidden row,
            // and no longer treats a repeated AX id as the only duplicate
            // signal.
            let fingerprintKey: (String, CGRect, String, String) -> String = { bundle, frame, title, identifier in
                let x = Int(frame.minX.rounded())
                let y = Int(frame.minY.rounded())
                let w = Int(frame.width.rounded())
                let h = Int(frame.height.rounded())
                return "\(bundle)|\(x)|\(y)|\(w)|\(h)|\(title)|\(identifier)"
            }
            var fingerprintCounts: [String: Int] = [:]
            for (index, item) in scan.items.enumerated() where scan.globalFrames.indices.contains(index) {
                let key = fingerprintKey(
                    item.bundleID,
                    scan.globalFrames[index],
                    item.title,
                    MenuBarItemIdentity.identifier(from: item.id)
                )
                fingerprintCounts[key, default: 0] += 1
            }

            let rows = scan.items.enumerated().compactMap { index, item -> NotchPanelRowDraft? in
                guard item.kind == .app,
                      item.observedGroup == .hidden,
                      scan.globalFrames.indices.contains(index) else { return nil }
                // Each item keeps its own frame. A dictionary keyed by id
                // overwrote one of two items that shared a duplicate id.
                let frame = scan.globalFrames[index]
                let globalX = Double(frame.minX)
                let width = Double(frame.width)
                let onScreen = screens.contains { screen in
                    globalX >= screen.x && globalX + width <= screen.x + screen.width
                }
                if let targetScreen, onScreen {
                    guard globalX >= targetScreen.x,
                          globalX + width <= targetScreen.x + targetScreen.width else {
                        return nil
                    }
                }
                let underNotch: Bool = {
                    guard onScreen, let notch else { return false }
                    return globalX < notch.maxX && globalX + width > notch.minX
                }()
                return NotchPanelRowDraft(
                    sourceID: item.id,
                    bundleID: item.bundleID,
                    appName: item.appName.isEmpty ? item.bundleID : item.appName,
                    title: item.title,
                    detail: item.detail,
                    globalFrame: frame,
                    globalX: globalX,
                    width: width,
                    identifier: MenuBarItemIdentity.identifier(from: item.id),
                    isOnScreen: onScreen,
                    isUnderNotch: underNotch
                )
            }
            .sorted { lhs, rhs in
                lhs.globalX == rhs.globalX
                    ? lhs.sourceID < rhs.sourceID
                    : lhs.globalX < rhs.globalX
            }

            let bundleCounts = Dictionary(grouping: rows, by: \.bundleID).mapValues { $0.count }
            var sourceOrdinals: [String: Int] = [:]
            var bundleOrdinals: [String: Int] = [:]

            // Keep every row and make the display id unique. Rows that share a
            // fingerprint are shown but never actionable.
            let displayRows = rows.map { row -> NotchPanelRowDraft in
                var row = row
                row.sourceOrdinal = (sourceOrdinals[row.sourceID] ?? 0) + 1
                sourceOrdinals[row.sourceID] = row.sourceOrdinal
                row.bundleOrdinal = (bundleOrdinals[row.bundleID] ?? 0) + 1
                bundleOrdinals[row.bundleID] = row.bundleOrdinal
                let key = fingerprintKey(
                    row.bundleID,
                    row.globalFrame,
                    row.title,
                    row.identifier
                )
                row.isDuplicateID = (fingerprintCounts[key] ?? 1) > 1
                row.bundleCount = bundleCounts[row.bundleID] ?? 1
                return row
            }

            await MainActor.run { [weak self] in
                guard let self, self.loadToken == token else { return }
                // Permission can be revoked between the scan and this update.
                // Clear the rows and switch to the permission state instead of
                // presenting a list that can no longer be acted on.
                guard AXIsProcessTrusted() else {
                    self.setPermissionDenied()
                    return
                }
                self.items = displayRows.map { row in
                    NotchPanelItem(
                        id: "\(row.sourceID)#display:\(row.sourceOrdinal)",
                        sourceID: row.sourceID,
                        bundleID: row.bundleID,
                        appName: row.appName,
                        title: row.title,
                        detail: row.detail,
                        globalFrame: row.globalFrame,
                        globalX: row.globalX,
                        width: row.width,
                        identifier: row.identifier,
                        isOnScreen: row.isOnScreen,
                        isUnderNotch: row.isUnderNotch,
                        isDuplicateID: row.isDuplicateID,
                        bundleOrdinal: row.bundleOrdinal,
                        bundleCount: row.bundleCount,
                        capability: NotchPanelCapability.evaluate(
                            isOnScreen: row.isOnScreen,
                            isUnderNotch: row.isUnderNotch,
                            isDuplicateID: row.isDuplicateID
                        )
                    )
                }
                self.state = self.items.isEmpty ? .empty : .ready
                self.onChange?()
            }
        }
    }

    func setMessage(_ message: String?) {
        self.message = message
    }
}
