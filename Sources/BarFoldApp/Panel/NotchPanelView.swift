import AppKit
import SwiftUI

/// A compact multi-row grid of hidden menu bar icons. It is meant to read like
/// an extension of the menu bar: small cells, no scrolling, no paging.
///
/// The grid is mostly read-only. A row whose capability is `.supported` may ask
/// the real status item to open its own menu/popup; a row that is
/// unverified/blocked stays focusable but never claims to open anything. Names
/// appear only while hovering or moving keyboard focus; the bounded info block
/// keeps the status and capacity notices readable even when the panel is narrow
/// or short.
struct NotchPanelView: View {
    @ObservedObject var model: NotchPanelModel
    let layout: NotchPanelGridLayout.Result?
    /// Opens the real status item for a `.supported` row. Restricted rows never
    /// call it.
    let onActivate: (NotchPanelItem) -> Void
    let onClose: () -> Void
    let onRetry: () -> Void
    let onOpenAccessibilitySettings: () -> Void

    @FocusState private var focusedID: String?
    @State private var hoveredID: String?

    private var displayedItems: [NotchPanelItem] {
        guard let layout, layout.capacity > 0 else { return [] }
        return Array(model.items.prefix(layout.capacity))
    }

    private var restrictedCount: Int {
        displayedItems.filter { !$0.isAvailable }.count
    }

    private var hiddenCount: Int {
        layout?.hiddenCount ?? 0
    }

    /// The controller's latest failure feedback takes priority over the static
    /// hint, so a blocked result is visible in the bounded status line instead
    /// of only in hover help.
    private var statusNotice: String {
        model.message ?? L10n.t(
            "点击图标打开真实菜单",
            "Click an icon to open its real menu"
        )
    }

    private var infoHeight: CGFloat {
        layout?.infoHeight ?? NotchPanelGridLayout.infoHeight
    }

    /// Capacity is the highest-priority line: it is first in the panel, alone on
    /// its row, and never shares width with the name or the close button.
    private var capacitySummary: (text: String, isWarning: Bool) {
        if hiddenCount > 0 {
            return (L10n.t("还有 \(hiddenCount) 个未显示", "\(hiddenCount) not shown"), true)
        }
        if restrictedCount > 0 {
            return (
                L10n.t(
                    "\(restrictedCount) 项受限 · 共 \(displayedItems.count) 项",
                    "\(restrictedCount) restricted · \(displayedItems.count) total"
                ),
                false
            )
        }
        return (
            L10n.t("全部 \(displayedItems.count) 项已显示", "All \(displayedItems.count) items shown"),
            false
        )
    }

    /// The item whose name should be visible right now. Hover wins over focus
    /// so moving the pointer reads the item under it.
    private var namedItem: NotchPanelItem? {
        let id = hoveredID ?? focusedID
        guard let id else { return nil }
        return displayedItems.first { $0.id == id }
    }

    var body: some View {
        VStack(spacing: 0) {
            if model.state == .ready {
                infoBlock
            }
            content
            footer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            .regularMaterial,
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.primary.opacity(0.12), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onAppear {
            focusInitialItem()
            // The window becomes key just after the hosting view appears; a
            // second pass keeps the initial focus reliable without a timer.
            DispatchQueue.main.async {
                focusInitialItem(keepingCurrent: true)
            }
        }
        .onChange(of: model.state) { _, _ in
            focusInitialItem()
        }
        .onChange(of: model.items) { _, _ in
            focusInitialItem(keepingCurrent: true)
        }
        .onMoveCommand(perform: moveFocus)
    }

    // MARK: - Bounded info block

    private var infoBlock: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 3) {
                if capacitySummary.isWarning {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(.orange)
                        .accessibilityHidden(true)
                }
                Text(capacitySummary.text)
                    .font(.system(size: 10, weight: capacitySummary.isWarning ? .semibold : .regular))
                    .foregroundStyle(capacitySummary.isWarning ? Color.primary : Color.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .layoutPriority(3)
            .frame(
                maxWidth: .infinity,
                minHeight: NotchPanelGridLayout.infoLineHeight,
                maxHeight: NotchPanelGridLayout.infoLineHeight,
                alignment: .leading
            )

            Text(statusNotice)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .minimumScaleFactor(0.9)
                .truncationMode(.tail)
                .layoutPriority(2)
                .help(statusNotice)
                .frame(
                    maxWidth: .infinity,
                    minHeight: NotchPanelGridLayout.infoStatusHeight,
                    maxHeight: NotchPanelGridLayout.infoStatusHeight,
                    alignment: .leading
                )

            Group {
                if let namedItem {
                    Text(L10n.t(
                        "替代图 · \(namedName(namedItem))",
                        "Substitute · \(namedName(namedItem))"
                    ))
                    .help(namedName(namedItem))
                } else {
                    Text(L10n.t(
                        "替代图 · 悬停或聚焦查看名称",
                        "Substitute · hover or focus for name"
                    ))
                }
            }
            .font(.system(size: 10))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(
                maxWidth: .infinity,
                minHeight: NotchPanelGridLayout.infoLineHeight,
                maxHeight: NotchPanelGridLayout.infoLineHeight,
                alignment: .leading
            )
        }
        .padding(.horizontal, layout?.padding ?? 8)
        .frame(height: infoHeight, alignment: .topLeading)
    }

    @ViewBuilder
    private var content: some View {
        switch model.state {
        case .ready:
            if let layout, layout.capacity > 0 {
                grid(layout)
            } else {
                shortageStatus
            }
        case .loading, .idle:
            loadingStatus
        case .permissionDenied:
            permissionStatus
        case .timedOut:
            timeoutStatus
        case .failed(let message):
            failureStatus(message)
        case .empty:
            emptyStatus
        }
    }

    // MARK: - Grid

    private func grid(_ layout: NotchPanelGridLayout.Result) -> some View {
        LazyVGrid(
            columns: Array(
                repeating: GridItem(.fixed(layout.cellSize.width), spacing: layout.spacing),
                count: max(1, layout.columns)
            ),
            alignment: .leading,
            spacing: layout.spacing
        ) {
            ForEach(displayedItems) { item in
                itemView(item, layout: layout)
            }
        }
        .padding(layout.padding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onKeyPress(.return) {
            activateFocusedItem()
        }
    }

    /// A `.supported` row is a real button that asks the target status item to
    /// open its own menu/popup; every other row stays focusable but read-only.
    @ViewBuilder
    private func itemView(_ item: NotchPanelItem, layout: NotchPanelGridLayout.Result) -> some View {
        if item.isAvailable {
            Button {
                onActivate(item)
            } label: {
                tile(item, layout: layout, restricted: false)
            }
            .buttonStyle(.plain)
            .focused($focusedID, equals: item.id)
            .focusEffectDisabled()
            .help(helpText(for: item))
            .onHover { inside in
                updateHover(item, inside: inside)
            }
            .accessibilityLabel(accessibilityLabel(item))
            .accessibilityValue(statusText(for: item))
            .accessibilityHint(L10n.t(
                "打开该图标的真实菜单/弹窗",
                "Open this icon's real menu or popup"
            ))
        } else {
            tile(item, layout: layout, restricted: true)
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .focusable()
                .focused($focusedID, equals: item.id)
                .focusEffectDisabled()
                .help(helpText(for: item))
                .onHover { inside in
                    updateHover(item, inside: inside)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(accessibilityLabel(item))
                .accessibilityValue(statusText(for: item))
        }
    }

    private func tile(
        _ item: NotchPanelItem,
        layout: NotchPanelGridLayout.Result,
        restricted: Bool
    ) -> some View {
        let highlighted = hoveredID == item.id
        return ZStack {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.primary.opacity(highlighted ? 0.07 : (restricted ? 0.03 : 0)))
            icon(for: item)
                .frame(width: layout.iconSize, height: layout.iconSize)
        }
        .frame(width: layout.cellSize.width, height: layout.cellSize.height)
        .overlay(alignment: .bottomTrailing) {
            if restricted {
                Image(systemName: unavailableSymbol(item))
                    .font(.system(size: 7, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(2)
                    .background(Circle().fill(.regularMaterial))
                    .offset(x: 2, y: 2)
            }
        }
        .overlay {
            if focusedID == item.id {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(Color.accentColor, lineWidth: 1.5)
            } else if highlighted {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(Color.primary.opacity(0.18), lineWidth: 1)
            }
        }
        // Keep the app icon recognizable; only identity/screen-restricted rows
        // are slightly softened and badged.
        .opacity(restricted ? 0.8 : 1)
    }

    @ViewBuilder
    private func icon(for item: NotchPanelItem) -> some View {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: item.bundleID) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
        } else {
            Image(systemName: "square.dashed")
                .resizable()
                .aspectRatio(contentMode: .fit)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Status

    private var loadingStatus: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(L10n.t("读取隐藏图标…", "Reading hidden icons…"))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var shortageStatus: some View {
        statusContent(
            symbol: "rectangle.compress.vertical",
            title: L10n.t("空间不足", "Not enough space"),
            detail: L10n.t(
                "当前可用高度放不下图标网格。",
                "The available height cannot fit the icon grid."
            )
        ) {
            EmptyView()
        }
    }

    private var permissionStatus: some View {
        statusContent(
            symbol: "hand.raised.fill",
            title: L10n.t("需要辅助功能", "Accessibility required"),
            detail: L10n.t(
                "读取隐藏图标需要辅助功能。折叠、悬停、点击和热键仍然零权限。",
                "Reading hidden icons needs Accessibility. Folding, hover, click and the hotkey remain permission-free."
            )
        ) {
            Button(L10n.t("打开系统设置", "Open System Settings"), action: onOpenAccessibilitySettings)
                .controlSize(.small)
        }
    }

    private var timeoutStatus: some View {
        statusContent(
            symbol: "clock.badge.exclamationmark",
            title: L10n.t("读取超时（3 秒）", "Read timed out (3 s)"),
            detail: L10n.t(
                "没有显示可能不完整的列表。可手动重试一次。",
                "No possibly incomplete list was shown. You can retry once."
            )
        ) {
            Button(L10n.t("重试", "Retry"), action: onRetry)
                .controlSize(.small)
        }
    }

    private func failureStatus(_ message: String) -> some View {
        statusContent(
            symbol: "exclamationmark.triangle.fill",
            title: L10n.t("读取失败", "Read failed"),
            detail: message.isEmpty
                ? L10n.t("没有显示不完整或猜测的列表。", "No incomplete or guessed list was shown.")
                : message
        ) {
            Button(L10n.t("重试", "Retry"), action: onRetry)
                .controlSize(.small)
        }
    }

    private var emptyStatus: some View {
        statusContent(
            symbol: "eye.slash",
            title: L10n.t("没有隐藏图标", "No hidden icons"),
            detail: L10n.t(
                "当前没有可读取的隐藏组图标。",
                "There are no readable hidden-group icons right now."
            )
        ) {
            EmptyView()
        }
    }

    private func statusContent<Actions: View>(
        symbol: String,
        title: String,
        detail: String,
        @ViewBuilder actions: () -> Actions
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 20)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.system(size: 12, weight: .semibold))
                    Text(detail)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            HStack {
                actions()
                Spacer()
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Footer

    /// The footer carries only the read-only note for status screens and the
    /// close affordance. Capacity, capability and names live in the bounded
    /// info block above, so nothing here can squeeze out the shortage count.
    private var footer: some View {
        HStack(spacing: 6) {
            if model.state != .ready {
                Text(L10n.t("只读；不会移动图标", "Read-only; icons are not moved"))
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .semibold))
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.t("关闭面板", "Close panel"))
            Text("Esc")
        }
        .font(.system(size: 10))
        .foregroundStyle(.secondary)
        .padding(.horizontal, layout?.padding ?? 8)
        .frame(height: layout?.footerHeight ?? 18)
    }

    // MARK: - Focus and keyboard

    private func focusInitialItem(keepingCurrent: Bool = false) {
        guard model.state == .ready else {
            focusedID = nil
            hoveredID = nil
            return
        }
        if keepingCurrent,
           let focusedID,
           displayedItems.contains(where: { $0.id == focusedID }) {
            return
        }
        guard !displayedItems.isEmpty else {
            focusedID = nil
            return
        }
        focusedID = displayedItems.first(where: \.isAvailable)?.id
            ?? displayedItems.first?.id
    }

    private func moveFocus(_ direction: MoveCommandDirection) {
        guard let layout, layout.capacity > 0 else { return }
        let items = displayedItems
        guard !items.isEmpty else { return }
        let columns = max(1, layout.columns)
        let current = focusedID.flatMap { id in
            items.firstIndex { $0.id == id }
        } ?? 0
        var target = current

        switch direction {
        case .left:
            if current % columns > 0 { target = current - 1 }
        case .right:
            if current % columns < columns - 1, current + 1 < items.count { target = current + 1 }
        case .up:
            if current >= columns { target = current - columns }
        case .down:
            if current + columns < items.count { target = current + columns }
        @unknown default:
            return
        }

        if target != current || focusedID == nil {
            focusedID = items[target].id
        }
    }

    private func updateHover(_ item: NotchPanelItem, inside: Bool) {
        if inside {
            hoveredID = item.id
        } else if hoveredID == item.id {
            hoveredID = nil
        }
    }

    private func activateFocusedItem() -> KeyPress.Result {
        guard let id = focusedID,
              let item = displayedItems.first(where: { $0.id == id }),
              item.isAvailable else {
            return .ignored
        }
        onActivate(item)
        return .handled
    }

    // MARK: - Text

    private func namedName(_ item: NotchPanelItem) -> String {
        var parts: [String] = []
        if item.bundleCount > 1 {
            parts.append(L10n.t(
                "\(item.appName)（第 \(item.bundleOrdinal) 个，共 \(item.bundleCount) 个）",
                "\(item.appName) (item \(item.bundleOrdinal) of \(item.bundleCount))"
            ))
        } else {
            parts.append(item.appName)
        }
        if !item.title.isEmpty {
            parts.append(item.title)
        } else if !item.detail.isEmpty {
            parts.append(item.detail)
        }
        if let reason = item.unavailableReason {
            parts.append(reason)
        }
        return parts.joined(separator: " · ")
    }

    /// Status for every row. `.supported` means the real status item passed the
    /// identity/screen guards and can be asked to open its own menu/popup.
    private func statusText(for item: NotchPanelItem) -> String {
        switch item.capability.level {
        case .supported:
            return L10n.t(
                "打开该图标的真实菜单/弹窗",
                "Open this icon's real menu or popup"
            )
        case .unverified:
            let reason = item.unavailableReason
                ?? L10n.t("尚未验证", "Not yet verified")
            return L10n.t("\(reason)；当前不可打开", "\(reason); currently cannot open")
        case .blocked:
            let reason = item.unavailableReason
                ?? L10n.t(
                    "无法唯一确认目标；请重新打开面板",
                    "Cannot confirm a unique target; reopen the panel"
                )
            return L10n.t("\(reason)；当前不可打开", "\(reason); currently cannot open")
        }
    }

    private func unavailableSymbol(_ item: NotchPanelItem) -> String {
        if !item.isOnScreen || item.isUnderNotch { return "eye.slash" }
        if item.isDuplicateID { return "square.on.square" }
        return "lock"
    }

    private func helpText(for item: NotchPanelItem) -> String {
        var parts: [String] = []
        if item.bundleCount > 1 {
            parts.append(L10n.t(
                "\(item.appName)，第 \(item.bundleOrdinal) 个，共 \(item.bundleCount) 个",
                "\(item.appName), item \(item.bundleOrdinal) of \(item.bundleCount)"
            ))
        } else {
            parts.append(item.appName)
        }
        if !item.title.isEmpty {
            parts.append(item.title)
        } else if !item.detail.isEmpty {
            parts.append(item.detail)
        }
        parts.append(statusText(for: item))
        return parts.joined(separator: " · ")
    }

    private func accessibilityLabel(_ item: NotchPanelItem) -> String {
        var parts: [String] = []
        if item.bundleCount > 1 {
            parts.append(L10n.t(
                "\(item.appName)，第 \(item.bundleOrdinal) 个，共 \(item.bundleCount) 个",
                "\(item.appName), item \(item.bundleOrdinal) of \(item.bundleCount)"
            ))
        } else {
            parts.append(item.appName)
        }
        if !item.title.isEmpty {
            parts.append(item.title)
        } else if !item.detail.isEmpty {
            parts.append(item.detail)
        }
        return parts.joined(separator: "，")
    }
}
