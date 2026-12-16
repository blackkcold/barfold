import AppKit
import BarFoldProtocol
import SwiftUI

struct FoldedPanelView: View {
    @ObservedObject var model: FoldedPanelModel
    let layout: NotchPanelGridLayout.Result?
    let tileRegistry: FoldedPanelTileRegistry
    let onActivate: (FoldedPanelItem, FoldedPanelActionIntent, FoldedPanelActionOrigin) -> Void
    let onRead: () -> Void
    let onRetryUnresolved: () -> Void
    let onClose: () -> Void
    let onOpenAccessibilitySettings: () -> Void
    let onKeepExpanded: () -> Void
    let onRestoreFold: () -> Void
    let onDeclareSurfaceClosed: () -> Void
    let onRequestEventPermission: () -> Void

    @FocusState private var focusedID: String?
    @State private var hoveredID: String?
    @State private var lastActivatedID: String?
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    private var displayedItems: [FoldedPanelItem] {
        guard let layout, layout.capacity > 0 else { return [] }
        return Array(model.items.prefix(layout.capacity))
    }

    private var hiddenCount: Int { layout?.hiddenCount ?? 0 }
    private var unresolvedCount: Int { model.unresolvedCount(in: displayedItems) }
    private var restrictedCount: Int { model.restrictedCount(in: displayedItems) }
    private var isBusy: Bool {
        model.activeItemID != nil
    }

    private var pendingSurfaceHint: String {
        L10n.t(
            "图标操作已暂停。请先关闭原生菜单或弹窗，再在下方确认。",
            "Icon actions are paused. Close the menu or pop-up, then confirm below."
        )
    }

    private var statusNotice: String {
        let notice: String
        if model.canDeclareSurfaceClosed {
            return model.message.map { $0 + " " + pendingSurfaceHint } ?? pendingSurfaceHint
        }
        if model.awaitsUserResolution {
            let base = model.message ?? L10n.t("未能确认原生界面。", "The native surface could not be confirmed.")
            notice = model.unresolvedItemID != nil
                ? base
                : base + " " + L10n.t("请选择下方操作继续。", "Choose an action below to continue.")
        } else if let message = model.message, !message.isEmpty {
            notice = message
        } else if model.activeItemID != nil {
            notice = L10n.t("正在等待原生界面…", "Waiting for the native surface…")
        } else if model.isWorking {
            notice = L10n.t("正在核对图标…", "Checking icons…")
        } else if model.canKeepExpanded {
            notice = L10n.t("真实图标已露出；也可在菜单栏手动打开。", "The real icons are exposed; you can open them in the menu bar.")
        } else {
            notice = L10n.t("点击图标会短暂展开菜单栏，再尝试打开目标原生界面。", "Clicking an icon briefly expands the bar, then tries the target's native surface.")
        }
        if let guidance = hiddenUnresolvedGuidance {
            return notice + " " + guidance
        }
        return notice
    }

    /// The unresolved row may be outside the visible grid (the layout shows
    /// only a prefix). Say so instead of counting it as a visible tile or
    /// retrying a different id; the footer still offers retry/restore.
    private var hiddenUnresolvedGuidance: String? {
        guard model.hasUndisplayedUnresolvedItem(displayed: displayedItems) else {
            return nil
        }
        return L10n.t(
            "未确认的图标未显示在当前网格；可在下方重试该项或恢复折叠。",
            "The unconfirmed icon is not shown in the current grid; retry that item or restore folding below."
        )
    }

    /// The status strip is only two lines tall. A cross-display refusal gets a
    /// short, non-truncated headline; the full explanation stays in the tooltip
    /// and the accessibility label, and the footer keeps "keep expanded".
    private var statusLine: String {
        if model.canDeclareSurfaceClosed, !isBusy { return pendingSurfaceHint }
        if FoldedPanelGuidance.isCrossDisplayRefusal(model.messageCode) {
            return L10n.t(
                "目标在另一块屏幕的菜单栏；未发送动作。",
                "The target is in another display's menu bar; nothing was sent."
            )
        }
        return statusNotice
    }

    var body: some View {
        VStack(spacing: 0) {
            if !model.items.isEmpty { infoBlock }
            content
            footer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(panelBackground)
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(
                    Color.primary.opacity(contrast == .increased ? 0.3 : 0.12),
                    lineWidth: contrast == .increased ? 1.5 : 1
                )
        )
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onAppear { restoreFocus() }
        .onChange(of: model.state) { _, _ in restoreFocus() }
        .onChange(of: model.items) { _, _ in restoreFocus() }
        .onChange(of: model.focusRevision) { _, _ in restoreFocus() }
        .onChange(of: model.awaitsUserResolution) { _, _ in restoreFocus() }
        .onMoveCommand(perform: moveFocus)
    }

    @ViewBuilder
    private var panelBackground: some View {
        if reduceTransparency {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(nsColor: .windowBackgroundColor))
        } else {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(.regularMaterial)
        }
    }

    private var infoBlock: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                if hiddenCount > 0 {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(.orange)
                        .accessibilityHidden(true)
                }
                Text(capacitySummary)
                    .font(.system(size: 10, weight: hiddenCount > 0 ? .semibold : .regular))
                    .foregroundStyle(hiddenCount > 0 ? Color.primary : Color.secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .frame(height: NotchPanelGridLayout.infoLineHeight)

            HStack(spacing: 4) {
                if isBusy || model.isWorking {
                    ProgressView().controlSize(.mini).accessibilityHidden(true)
                }
                Text(statusLine)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .minimumScaleFactor(0.9)
                    .help(statusNotice)
                    .accessibilityLabel(statusNotice)
                Spacer(minLength: 0)
            }
            .frame(height: NotchPanelGridLayout.infoStatusHeight, alignment: .leading)

            Text(namedItem.map(substituteLine) ?? L10n.t(
                "替代图（非原图） · 悬停或聚焦查看名称",
                "Substitute (not the original) · hover or focus for name"
            ))
            .font(.system(size: 10))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            .frame(height: NotchPanelGridLayout.infoLineHeight, alignment: .leading)
        }
        .padding(.horizontal, layout?.padding ?? 8)
        .frame(height: layout?.infoHeight ?? NotchPanelGridLayout.infoHeight, alignment: .topLeading)
    }

    private var capacitySummary: String {
        switch FoldedPanelCapacitySummary.kind(
            hiddenCount: hiddenCount,
            unresolvedCount: unresolvedCount,
            restrictedCount: restrictedCount,
            itemCount: displayedItems.count
        ) {
        case .hidden(let count):
            return L10n.t("还有 \(count) 个未显示", "\(count) not shown")
        case .unresolved(let count):
            return L10n.t("\(count) 项未确认", "\(count) unconfirmed")
        case .restricted(let count):
            return L10n.t("\(count) 项暂不可打开", "\(count) unavailable")
        case .total(let count):
            return L10n.t("共 \(count) 项", "\(count) items")
        }
    }

    @ViewBuilder
    private var content: some View {
        if !model.items.isEmpty, let layout, layout.capacity > 0 {
            grid(layout)
        } else if !model.items.isEmpty {
            statusContent(
                "rectangle.compress.vertical",
                L10n.t("空间不足", "Not enough space"),
                L10n.t("当前空间放不下图标网格；没有伪造可点击图标。", "The grid does not fit; no clickable icons are invented.")
            )
        } else if model.canDeclareSurfaceClosed {
            statusContent("pause.circle", L10n.t("等待确认关闭", "Waiting for confirmation"), pendingSurfaceHint)
        } else {
            switch model.state {
            case .idle, .loading:
                loadingStatus
            case .needsSnapshot:
                needsSnapshotStatus
            case .permissionDenied:
                permissionStatus
            case .failed(let message):
                retryStatus(failureHeadline, message)
            case .ready:
                retryStatus(
                    L10n.t("没有可显示的图标", "No icons to show"),
                    model.message ?? L10n.t("请重新读取。", "Read again.")
                )
            }
        }
    }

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
        .allowsHitTesting(!isBusy)
        .onKeyPress(.return) { activateFocused(origin: .keyboard) }
        .onKeyPress(phases: .down) { press in
            guard FoldedPanelInteractionRoute.isShowMenuShortcut(
                character: press.key.character,
                modifiers: press.modifiers
            ) else { return .ignored }
            return activateFocused(
                intent: FoldedPanelInteractionRoute.showMenuIntent,
                origin: .keyboard
            )
        }
    }

    private var menuHint: String {
        L10n.t(
            "右键或 Control-点击可尝试打开图标提供的原生菜单。",
            "Right-click or Control-click to request the icon’s native menu, if available."
        )
    }

    @ViewBuilder
    private func itemView(_ item: FoldedPanelItem, layout: NotchPanelGridLayout.Result) -> some View {
        switch FoldedPanelRowMode.resolve(
            isRowEnabled: model.isRowEnabled(item),
            canRequestOpen: item.canRequestOpen
        ) {
        case .actionable:
            Button { activate(item, intent: .press, origin: .tilePress) } label: { tile(item, layout: layout) }
                .buttonStyle(.plain)
                .focused($focusedID, equals: item.id)
                .focusEffectDisabled()
                .help(helpText(item) + " · " + menuHint)
                .onHover { updateHover(item, inside: $0) }
                .accessibilityLabel(accessibilityLabel(item))
                .accessibilityValue(statusText(item))
                .accessibilityHint(
                    (item.opensAfterExpansion
                        ? L10n.t("会先短暂展开菜单栏，再尝试打开；不是锁定项。", "Briefly expands the bar first, then tries to open; not locked.")
                        : L10n.t("尝试打开图标的真实原生界面。", "Tries to open the icon's real native surface."))
                        + " " + menuHint
                )
                .accessibilityAction(named: Text(FoldedPanelInteractionRoute.showMenuAccessibilityName)) {
                    activate(
                        item,
                        intent: FoldedPanelInteractionRoute.showMenuIntent,
                        origin: .voiceOver
                    )
                }
                .background(FoldedPanelTileMarker(itemID: item.id, registry: tileRegistry))
        case .readOnly:
            tile(item, layout: layout)
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .focusable()
                .focused($focusedID, equals: item.id)
                .focusEffectDisabled()
                .help(helpText(item))
                .onHover { updateHover(item, inside: $0) }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(accessibilityLabel(item))
                .accessibilityValue(statusText(item))
                .accessibilityHint(readOnlyHint(item))
                .background(FoldedPanelTileMarker(itemID: item.id, registry: tileRegistry))
        }
    }

    private func tile(_ item: FoldedPanelItem, layout: NotchPanelGridLayout.Result) -> some View {
        let highlighted = hoveredID == item.id
        let active = model.activeItemID == item.id
        return ZStack {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.primary.opacity(highlighted ? 0.07 : 0))
            icon(item)
                .frame(width: layout.iconSize, height: layout.iconSize)
        }
        .frame(width: layout.cellSize.width, height: layout.cellSize.height)
        .overlay(alignment: .bottomTrailing) {
            if active {
                ProgressView().controlSize(.mini)
                    .padding(2)
                    .background(Circle().fill(.regularMaterial))
                    .offset(x: 2, y: 2)
                    .accessibilityHidden(true)
            } else {
                let badge = FoldedPanelItemBadge.kind(
                    canRequestOpen: item.canRequestOpen,
                    isUnresolved: model.isItemAwaitingResolution(item),
                    acceptsActions: model.acceptsActions,
                    opensAfterExpansion: item.opensAfterExpansion
                )
                if badge != .none {
                    Image(systemName: item.isDuplicateID && badge == .locked
                        ? "square.on.square"
                        : badge.systemImage)
                        .font(.system(size: 7, weight: badge == .expands ? .bold : .semibold))
                        .foregroundStyle(badge == .unresolved ? Color.orange : Color.secondary)
                        .padding(2)
                        .background(Circle().fill(.regularMaterial))
                        .offset(x: 2, y: 2)
                        .accessibilityHidden(true)
                }
            }
        }
        .overlay {
            if active {
                RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(Color.accentColor, lineWidth: 2)
            } else if focusedID == item.id {
                RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(Color.accentColor, lineWidth: 1.5)
            }
        }
        .opacity(item.canRequestOpen ? 1 : 0.8)
    }

    @ViewBuilder
    private func icon(_ item: FoldedPanelItem) -> some View {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: item.bundleID) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                .resizable().interpolation(.high).aspectRatio(contentMode: .fit)
        } else {
            Image(systemName: "square.dashed").resizable().aspectRatio(contentMode: .fit).foregroundStyle(.secondary)
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            if let id = model.unresolvedItemID, model.intentForRetry(itemID: id) != nil,
               model.acceptsActions, !model.isWorking {
                let hiddenUnresolved = model.hasUndisplayedUnresolvedItem(displayed: displayedItems)
                Button(action: onRetryUnresolved) {
                    Label(
                        hiddenUnresolved
                            ? L10n.t("重试未显示项", "Retry hidden item")
                            : L10n.t("重试该项", "Retry item"),
                        systemImage: "arrow.clockwise"
                    )
                        .font(.system(size: 10))
                }.buttonStyle(.plain)
                .help(hiddenUnresolved
                    ? L10n.t(
                        "该未确认项不在当前网格；重试仍只针对原图标，不会换一个 ID。",
                        "The unconfirmed item is not in the current grid; retry still targets the original icon, never another id."
                    )
                    : L10n.t(
                        "只重试这一个图标；这次点击仍只发送一次动作。",
                        "Retries only this icon; this click still sends one action at most."
                    ))
            }
            if model.canKeepExpanded {
                Button(action: onKeepExpanded) {
                    Label(
                        model.unresolvedItemID != nil
                            ? L10n.t("保持展开", "Keep expanded")
                            : L10n.t("保持展开，手动打开", "Keep expanded"),
                        systemImage: "arrow.up.left.and.arrow.down.right"
                    )
                        .font(.system(size: 10))
                }.buttonStyle(.plain)
            }
            if model.canRequestEventSynthesisPermission {
                // Only this explicit button may call CGRequestPostEventAccess.
                // It never replays the original right-click.
                Button(action: onRequestEventPermission) {
                    Label(
                        L10n.t("请求事件合成权限", "Request event synthesis permission"),
                        systemImage: "hand.point.up.left"
                    )
                        .font(.system(size: 10))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }.buttonStyle(.plain)
                .help(L10n.t(
                    "只有点这里才会请求事件合成权限，可能弹出系统提示；授权后需要重新右键该图标，不会自动重发。",
                    "Only this button requests event-synthesis permission and may show a system prompt; after granting it, right-click the icon again. Nothing is resent automatically."
                ))
                .accessibilityLabel(L10n.t(
                    "请求事件合成权限，不会自动重发上次请求",
                    "Request event synthesis permission; the last request is not resent"
                ))
            }
            if model.canDeclareSurfaceClosed {
                // Clear condition (c): the user explicitly states the native
                // surface is closed. This is what makes reading and folding
                // available again while the app itself cannot prove closure.
                Button(action: onDeclareSurfaceClosed) {
                    Label(
                        L10n.t("我已关闭该原生界面", "I closed the native surface"),
                        systemImage: "checkmark.circle"
                    )
                        .font(.system(size: 10))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }.buttonStyle(.plain)
                .help(L10n.t(
                    "确认原生菜单已关闭后点此项：恢复读取与折叠。不会自动重发上一次动作。",
                    "Choose this after confirming the native menu is closed: reading and folding become available again. The last action is not resent."
                ))
                .accessibilityLabel(L10n.t(
                    "我已关闭该原生界面，恢复读取与折叠",
                    "I closed the native surface; restore reading and folding"
                ))
            }
            if model.canRestoreFold {
                // The risk is visible in the label while the native surface is
                // unproven; a hover tooltip alone is not a visible warning.
                let holdPending = model.canDeclareSurfaceClosed
                Button(action: onRestoreFold) {
                    Label(
                        FoldedPanelRestoreFoldEntry.label(holdPending: holdPending),
                        systemImage: "chevron.left"
                    )
                        .font(.system(size: 10))
                }.buttonStyle(.plain)
                .help(FoldedPanelRestoreFoldEntry.help(holdPending: holdPending))
            }
            if !model.isWorking, !model.items.isEmpty,
               model.canRetryRead,
               !FoldedPanelGuidance.isCrossDisplayRefusal(model.messageCode) {
                Button(action: onRead) {
                    Label(L10n.t("重新读取", "Read again"), systemImage: "arrow.clockwise")
                        .font(.system(size: 10))
                }.buttonStyle(.plain)
            }
            if model.items.isEmpty {
                Text(L10n.t("只读；不会移动图标", "Read-only; icons are not moved")).lineLimit(1)
            }
            Spacer(minLength: 4)
            Button(action: onClose) {
                Image(systemName: "xmark").font(.system(size: 9, weight: .semibold)).frame(width: 18, height: 18)
            }.buttonStyle(.plain)
            .accessibilityLabel(L10n.t("关闭面板", "Close panel"))
            Text("Esc")
        }
        .font(.system(size: 10))
        .foregroundStyle(.secondary)
        .padding(.horizontal, layout?.padding ?? 8)
        .frame(height: layout?.footerHeight ?? NotchPanelGridLayout.footerHeight)
    }

    private var loadingStatus: some View {
        statusContent("hourglass", L10n.t("正在读取隐藏图标…", "Reading hidden icons…"), L10n.t("读取在折叠态完成，不会展开菜单栏。", "The read runs folded and does not expand the bar."))
    }

    private var needsSnapshotStatus: some View {
        VStack(alignment: .leading, spacing: 8) {
            statusContent(
                "square.dashed",
                needsSnapshotHeadline,
                model.message ?? L10n.t(
                    "面板打开后会自动读取一次；读取在折叠态完成，不会展开菜单栏。",
                    "The shelf reads once when it opens; the read runs folded and does not expand the bar."
                )
            )
            Button(L10n.t("重新读取", "Read again"), action: onRead).controlSize(.small)
        }
    }

    /// The headline names the actual failure step instead of a generic "not
    /// read yet" that hides every distinct read verdict.
    private var needsSnapshotHeadline: String {
        switch model.messageCode {
        case "readEmptyUnconfirmed":
            return L10n.t("没有找到隐藏图标", "No hidden icons found")
        case "readUnstable":
            return L10n.t("两次读取结果不一致", "Two reads disagreed")
        case "readIdentityChanged":
            return L10n.t("图标身份发生变化", "Icon identity changed")
        case "readFoldUnsettled":
            return L10n.t("读取未稳定", "Read did not settle")
        case "readLayoutUnsettled":
            return L10n.t("菜单栏布局未稳定", "The menu bar did not settle")
        case "readNoContext":
            return L10n.t("无法读取菜单栏几何", "Menu bar geometry unavailable")
        case "readExpandFailed":
            return L10n.t("未能临时展开菜单栏", "Could not expand the menu bar")
        case "readHandoffPending":
            return L10n.t("菜单交接未结束", "A menu handoff is pending")
        case "identityUnreliable":
            return L10n.t("图标身份不可靠", "Icon identity is unreliable")
        default:
            return L10n.t("还未读取到隐藏图标", "Hidden icons have not been read yet")
        }
    }

    private var failureHeadline: String {
        switch model.messageCode {
        case "readFoldUnsettled":
            return L10n.t("读取未稳定", "Read did not settle")
        default:
            return L10n.t("读取失败", "Read failed")
        }
    }

    private var permissionStatus: some View {
        VStack(alignment: .leading, spacing: 8) {
            statusContent("hand.raised.fill", L10n.t("需要辅助功能", "Accessibility required"), L10n.t("折叠、悬停和热键仍然零权限。", "Folding, hover and the shortcut remain permission-free."))
            HStack(spacing: 6) {
                Button(L10n.t("打开系统设置", "Open System Settings"), action: onOpenAccessibilitySettings).controlSize(.small)
                Button(L10n.t("已授权，重试", "Granted, retry"), action: onRead).controlSize(.small)
            }
        }
    }

    private func retryStatus(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            statusContent("exclamationmark.triangle.fill", title, detail)
            Button(L10n.t("重试", "Retry"), action: onRead).controlSize(.small)
        }
    }

    private func statusContent(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: symbol).font(.system(size: 16, weight: .medium)).foregroundStyle(.secondary).frame(width: 20)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 12, weight: .semibold))
                Text(detail).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }

    private var namedItem: FoldedPanelItem? {
        guard let id = hoveredID ?? focusedID else { return nil }
        return displayedItems.first { $0.id == id }
    }

    private func substituteLine(_ item: FoldedPanelItem) -> String {
        var value = L10n.t(
            "替代图 · \(item.caption)（非菜单栏原图）",
            "Substitute · \(item.caption) (not the original menu bar image)"
        )
        if model.canDeclareSurfaceClosed { return value }
        if item.opensAfterExpansion {
            value += L10n.t(" · 打开时短暂展开", " · opens with a brief expansion")
        }
        if item.canVerifyWithPhysicalRightClick {
            value += L10n.t(
                " · 仅右键检查遮挡",
                " · right-click only: verify coverage"
            )
        }
        return value
    }

    private func statusText(_ item: FoldedPanelItem) -> String {
        if model.canDeclareSurfaceClosed {
            return L10n.t("等待确认原生界面已关闭", "Waiting for confirmation that the native surface is closed")
        }
        if model.isItemAwaitingResolution(item) {
            return L10n.t(
                "上一次动作未确认；可重试该项、保持展开或恢复折叠",
                "The last action is unconfirmed; retry this item, keep expanded, or restore folding"
            )
        }
        if !model.acceptsActions {
            if FoldedPanelGuidance.isCrossDisplayRefusal(model.messageCode) {
                return L10n.t(
                    "目标在其他屏幕的菜单栏；保持展开后手动打开",
                    "The target is in another display's menu bar; keep expanded and open it manually"
                )
            }
            return L10n.t("需要重新读取后才能打开", "Read again before opening")
        }
        if item.canVerifyWithPhysicalRightClick {
            return L10n.t(
                "预判遮挡未实测；仅右键可检查",
                "Predicted coverage, not measured; right-click to check"
            )
        }
        if item.opensAfterExpansion {
            return L10n.t("将短暂展开菜单栏并尝试打开；不保证目标一定响应", "Briefly expands and tries to open; the target may not respond")
        }
        if item.canOpenDirectly {
            return L10n.t("可尝试打开真实原生界面", "Tries to open the real native surface")
        }
        return item.unavailableReason ?? L10n.t("当前不可打开", "Currently cannot open")
    }

    private func readOnlyHint(_ item: FoldedPanelItem) -> String {
        if model.canDeclareSurfaceClosed { return pendingSurfaceHint }
        if model.isItemAwaitingResolution(item) {
            return L10n.t(
                "上一次动作未确认；可重试该项、保持展开手动打开或恢复折叠；不会自动重发。",
                "The last action is unconfirmed; retry this item, keep expanded to open it manually, or restore folding. It is not retried automatically."
            )
        }
        if !model.acceptsActions {
            if FoldedPanelGuidance.isCrossDisplayRefusal(model.messageCode) {
                return L10n.t(
                    "目标在其他屏幕的菜单栏；请保持展开后在该菜单栏手动打开。",
                    "The target is in another display's menu bar; keep expanded and open it in that menu bar."
                )
            }
            return L10n.t("需要重新读取后才能打开。", "Read again before opening.")
        }
        if item.canVerifyWithPhysicalRightClick {
            return L10n.t(
                "遮挡判断来自旧快照；右键后由系统实测确认，已展开时不会再次展开。左键不会发送。",
                "The coverage prediction comes from an older snapshot. Right-click to let the system verify it; an already expanded bar is not expanded again. Left click sends nothing."
            )
        }
        return L10n.t("只读项；当前不会打开内容，也不会移动图标。", "Read-only; nothing opens and no icon moves.")
    }

    private func helpText(_ item: FoldedPanelItem) -> String {
        [item.bundleCount > 1 ? "\(item.appName) \(item.bundleOrdinal)/\(item.bundleCount)" : item.appName,
         item.caption,
         statusText(item)].joined(separator: " · ")
    }

    private func accessibilityLabel(_ item: FoldedPanelItem) -> String {
        [item.appName, item.title, item.detail].filter { !$0.isEmpty }.joined(separator: "，")
    }

    private func restoreFocus() {
        guard let layout, layout.capacity > 0, !displayedItems.isEmpty else {
            focusedID = nil
            hoveredID = nil
            return
        }
        if let preferred = model.activeItemID ?? lastActivatedID,
           displayedItems.contains(where: { $0.id == preferred }) {
            focusedID = preferred
            return
        }
        if let focusedID, displayedItems.contains(where: { $0.id == focusedID }) { return }
        focusedID = displayedItems.first(where: \.canRequestOpen)?.id ?? displayedItems.first?.id
    }

    private func moveFocus(_ direction: MoveCommandDirection) {
        guard let layout, layout.capacity > 0, !displayedItems.isEmpty else { return }
        let columns = max(1, layout.columns)
        let current = focusedID.flatMap { id in displayedItems.firstIndex { $0.id == id } } ?? 0
        var target = current
        switch direction {
        case .left: if current % columns > 0 { target = current - 1 }
        case .right: if current % columns < columns - 1, current + 1 < displayedItems.count { target = current + 1 }
        case .up: if current >= columns { target = current - columns }
        case .down: if current + columns < displayedItems.count { target = current + columns }
        @unknown default: return
        }
        if target != current || focusedID == nil { focusedID = displayedItems[target].id }
    }

    private func updateHover(_ item: FoldedPanelItem, inside: Bool) {
        if inside { hoveredID = item.id }
        else if hoveredID == item.id { hoveredID = nil }
    }

    private func activate(
        _ item: FoldedPanelItem,
        intent: FoldedPanelActionIntent,
        origin: FoldedPanelActionOrigin
    ) {
        guard !isBusy, model.isRowEnabled(item), item.canRequestOpen else { return }
        lastActivatedID = item.id
        onActivate(item, intent, origin)
    }

    private func activateFocused(
        intent: FoldedPanelActionIntent = .press,
        origin: FoldedPanelActionOrigin
    ) -> KeyPress.Result {
        guard !isBusy, let id = focusedID, let item = displayedItems.first(where: { $0.id == id }),
              item.canRequestOpen, model.isRowEnabled(item) else { return .ignored }
        activate(item, intent: intent, origin: origin)
        return .handled
    }
}

/// Visible copy for the footer's "restore folding" entry.
///
/// While a native surface is unproven, folding is the risky action. The warning
/// must live in the visible button label, not only in a hover tooltip: a
/// tooltip is not a warning a pointer-averse user will ever see.
enum FoldedPanelRestoreFoldEntry {
    static func label(holdPending: Bool) -> String {
        holdPending
            ? L10n.t("确认已关闭，恢复折叠", "Confirm closed, restore folding")
            : L10n.t("恢复折叠", "Restore folding")
    }

    static func help(holdPending: Bool) -> String {
        holdPending
            ? L10n.t(
                "若原生菜单可能仍打开，请先确认；上次动作可能已发出。",
                "If a native menu may still be open, confirm first; the last action may have been sent."
            )
            : L10n.t(
                "恢复菜单栏折叠；不会重发任何图标动作。",
                "Restore menu bar folding; no icon action is resent."
            )
    }
}

/// How one grid tile is built. `isRowEnabled` alone is not enough: a row can
/// be enabled for the panel's action policy while its icon cannot actually be
/// opened (covered by the notch, unconfirmed identity, unknown menu bar band).
/// Such a row must stay read-only — no Button and no "open context menu"
/// accessibility action — because the AX refusal would only arrive after the
/// click, when nothing can explain it.
enum FoldedPanelRowMode: Equatable {
    case actionable
    case readOnly

    static func resolve(isRowEnabled: Bool, canRequestOpen: Bool) -> FoldedPanelRowMode {
        // A row the panel cannot open must stay read-only even while the
        // panel's action policy still enables it.
        isRowEnabled && canRequestOpen ? .actionable : .readOnly
    }
}

/// One named route for every "open the context menu" entry: right-click,
/// Control-click, Shift-F10 and the VoiceOver named action all resolve here.
enum FoldedPanelInteractionRoute {
    static let showMenuIntent: FoldedPanelActionIntent = .showMenu
    /// Shift-F10, the standard context-menu key equivalent on macOS.
    /// U+F70D is `NSF10FunctionKey`; U+F709 would be `NSF6FunctionKey` (F6)
    /// and would open the menu on the wrong key.
    static let showMenuKey = KeyEquivalent(Character("\u{F70D}"))

    static var showMenuAccessibilityName: String {
        L10n.t("打开右键菜单", "Open context menu")
    }

    static func isShowMenuShortcut(
        character: Character,
        modifiers: EventModifiers
    ) -> Bool {
        character == showMenuKey.character && modifiers.contains(.shift)
    }
}

/// Invisible geometry marker behind one tile.
///
/// SwiftUI still owns the Button, its focus and its accessibility node. The
/// marker only reports where that tile is so the panel-local event monitor can
/// turn a window point into an item id. It returns nil from hitTest, cannot
/// become first responder and is not an accessibility element.
private struct FoldedPanelTileMarker: NSViewRepresentable {
    let itemID: String
    let registry: FoldedPanelTileRegistry

    func makeNSView(context: Context) -> MarkerView {
        let view = MarkerView()
        view.setAccessibilityElement(false)
        view.attach(itemID: itemID, registry: registry)
        return view
    }

    func updateNSView(_ nsView: MarkerView, context: Context) {
        nsView.attach(itemID: itemID, registry: registry)
    }

    static func dismantleNSView(_ nsView: MarkerView, coordinator: ()) {
        nsView.detach()
    }

    final class MarkerView: NSView {
        private weak var registry: FoldedPanelTileRegistry?
        private var itemID: String = ""

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override var acceptsFirstResponder: Bool { false }

        func attach(itemID: String, registry: FoldedPanelTileRegistry) {
            if self.itemID != itemID || self.registry !== registry {
                detach()
            }
            self.itemID = itemID
            self.registry = registry
            registry.register(itemID, view: self)
        }

        func detach() {
            guard !itemID.isEmpty else { return }
            registry?.unregister(itemID, view: self)
            itemID = ""
            registry = nil
        }
    }
}
