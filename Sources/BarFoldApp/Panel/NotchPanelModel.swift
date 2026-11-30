import AppKit
import BarFoldProtocol

struct NotchPanelItem: Identifiable, Sendable, Equatable {
    let id: String
    let bundleID: String
    let appName: String
    let title: String
    let detail: String
    let globalX: Double
    let width: Double
    let isOnScreen: Bool
    let isUnderNotch: Bool
    let isStableID: Bool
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

            let rows = scan.items.compactMap { item -> NotchPanelItem? in
                guard item.kind == .app,
                      item.observedGroup == .hidden,
                      let globalX = scan.globalXByID[item.id] else { return nil }
                let onScreen = screens.contains { screen in
                    globalX >= screen.x && globalX + item.width <= screen.x + screen.width
                }
                if let targetScreen, onScreen {
                    guard globalX >= targetScreen.x,
                          globalX + item.width <= targetScreen.x + targetScreen.width else {
                        return nil
                    }
                }
                let underNotch: Bool = {
                    guard onScreen, let notch else { return false }
                    return globalX < notch.maxX && globalX + item.width > notch.minX
                }()
                return NotchPanelItem(
                    id: item.id,
                    bundleID: item.bundleID,
                    appName: item.appName.isEmpty ? item.bundleID : item.appName,
                    title: item.title,
                    detail: item.detail,
                    globalX: globalX,
                    width: item.width,
                    isOnScreen: onScreen,
                    isUnderNotch: underNotch,
                    isStableID: !MenuBarItemIdentity.isOrdinalID(item.id)
                )
            }
            .sorted { lhs, rhs in
                lhs.globalX == rhs.globalX ? lhs.id < rhs.id : lhs.globalX < rhs.globalX
            }

            // AX identifiers can repeat inside one bundle. SwiftUI requires
            // unique ForEach ids, and the identity cannot distinguish the two
            // items, so keep the leftmost/first row for display. The AX action
            // path still requires a unique element match and will refuse it.
            var seen = Set<String>()
            let displayRows = rows.filter { seen.insert($0.id).inserted }

            await MainActor.run { [weak self] in
                guard let self, self.loadToken == token else { return }
                self.items = displayRows
                self.state = displayRows.isEmpty ? .empty : .ready
                self.onChange?()
            }
        }
    }

    func setMessage(_ message: String?) {
        self.message = message
    }
}
