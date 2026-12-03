import AppKit

@MainActor
final class MenuController: NSObject {
    private let settings: SettingsStore

    var isCollapsed: () -> Bool = { false }
    var engineAvailable: () -> Bool = { true }
    var safeModeActive: () -> Bool = { false }
    var onToggle: () -> Void = {}
    var onOpenSettings: () -> Void = {}
    var onToggleSafeMode: () -> Void = {}
    var onCheckForUpdates: () -> Void = {}
    var onAbout: () -> Void = {}
    var onQuit: () -> Void = {}
    var newItemHintCount: () -> Int = { 0 }
    var newItemHintTitles: () -> [String] = { [] }
    var onMoveNewItems: () -> Void = {}
    var onDismissNewItems: () -> Void = {}

    /// True while the status menu is tracking. Moves re-check this before they
    /// synthesize a drag, so a menu and a drag can never overlap.
    private(set) var isMenuOpen = false

    init(settings: SettingsStore) {
        self.settings = settings
        super.init()
    }

    func show(from item: NSStatusItem) {
        guard let button = item.button else { return }
        let menu = buildMenu()
        isMenuOpen = true
        defer { isMenuOpen = false }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 4), in: button)
    }

    private func buildMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false

        let header = NSMenuItem(
            title: "BarFold · \(isCollapsed() ? L10n.collapsed : L10n.expanded)",
            action: nil,
            keyEquivalent: ""
        )
        header.isEnabled = false
        menu.addItem(header)

        if !engineAvailable() {
            let warning = NSMenuItem(title: L10n.noEngine, action: nil, keyEquivalent: "")
            warning.isEnabled = false
            menu.addItem(warning)
        }

        let toggle = NSMenuItem(
            title: isCollapsed() ? L10n.expand : L10n.collapse,
            action: #selector(toggleAction),
            keyEquivalent: ""
        )
        toggle.target = self
        toggle.isEnabled = engineAvailable()
        menu.addItem(toggle)

        if settings.showNewIconHint {
            let count = newItemHintCount()
            if count > 0 {
                let hint = NSMenuItem(
                    title: L10n.t("新图标（\(count) 个未隐藏）", "New icons (\(count) not hidden)"),
                    action: nil,
                    keyEquivalent: ""
                )
                hint.toolTip = L10n.t(
                    "只会提示，不会自动移动；点一次才把新图标移入隐藏组。",
                    "This only hints; nothing moves until you choose it once."
                )
                let submenu = NSMenu(title: hint.title)
                let titles = newItemHintTitles()
                if !titles.isEmpty {
                    let names = NSMenuItem(
                        title: titles.prefix(5).joined(separator: L10n.t("、", ", ")),
                        action: nil,
                        keyEquivalent: ""
                    )
                    names.isEnabled = false
                    submenu.addItem(names)
                }
                let move = NSMenuItem(
                    title: L10n.t("移入隐藏组（短暂接管鼠标）", "Move to hidden group (pointer briefly taken over)"),
                    action: #selector(moveNewItems),
                    keyEquivalent: ""
                )
                move.target = self
                move.toolTip = L10n.t(
                    "只移动这些新图标；移动结束后光标回到原位，失败会说明原因。",
                    "Moves only these new icons; the pointer returns afterwards and failures explain why."
                )
                submenu.addItem(move)
                let dismiss = NSMenuItem(
                    title: L10n.t("暂时忽略", "Ignore for now"),
                    action: #selector(dismissNewItems),
                    keyEquivalent: ""
                )
                dismiss.target = self
                dismiss.toolTip = L10n.t(
                    "保留图标原样，不再为它们提示，直到它们重新出现。",
                    "Leaves the icons alone and stops hinting until they appear again."
                )
                submenu.addItem(dismiss)
                hint.submenu = submenu
                menu.addItem(hint)
            }
        }

        menu.addItem(.separator())

        let hover = NSMenuItem(
            title: L10n.t("悬停菜单栏空白处展开", "Expand when hovering empty menu bar"),
            action: #selector(toggleHover),
            keyEquivalent: ""
        )
        hover.target = self
        hover.state = settings.hoverEnabled ? .on : .off
        menu.addItem(hover)

        let autoCollapse = NSMenuItem(
            title: L10n.t("离开后自动收回", "Collapse after the pointer leaves"),
            action: #selector(toggleAutoCollapse),
            keyEquivalent: ""
        )
        autoCollapse.target = self
        autoCollapse.state = settings.autoCollapseEnabled ? .on : .off
        menu.addItem(autoCollapse)

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(title: L10n.settings, action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        let safeMode = NSMenuItem(
            title: safeModeActive() ? L10n.exitSafeMode : L10n.safeMode,
            action: #selector(toggleSafeMode),
            keyEquivalent: ""
        )
        safeMode.target = self
        safeMode.toolTip = L10n.safeModeHelp
        menu.addItem(safeMode)

        let updates = NSMenuItem(title: L10n.checkForUpdates, action: #selector(checkForUpdates), keyEquivalent: "")
        updates.target = self
        menu.addItem(updates)

        menu.addItem(.separator())

        let about = NSMenuItem(title: L10n.about, action: #selector(about), keyEquivalent: "")
        about.target = self
        menu.addItem(about)

        let quit = NSMenuItem(title: L10n.quit, action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)

        return menu
    }

    @objc private func toggleAction() { onToggle() }
    @objc private func moveNewItems() { onMoveNewItems() }
    @objc private func dismissNewItems() { onDismissNewItems() }
    @objc private func toggleHover() { settings.hoverEnabled.toggle() }
    @objc private func toggleAutoCollapse() { settings.autoCollapseEnabled.toggle() }
    @objc private func openSettings() { onOpenSettings() }
    @objc private func toggleSafeMode() { onToggleSafeMode() }
    @objc private func checkForUpdates() { onCheckForUpdates() }
    @objc private func about() { onAbout() }
    @objc private func quit() { onQuit() }
}

extension Notification.Name {
    static let barFoldStateDidChange = Notification.Name("BarFoldStateDidChange")
}
