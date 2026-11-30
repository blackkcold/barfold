import AppKit
import SwiftUI

/// A compact horizontal strip of hidden menu bar icons. It deliberately avoids
/// a tall list: names are available through hover help and accessibility labels,
/// while the visible row stays close to the menu bar.
struct NotchPanelView: View {
    @ObservedObject var model: NotchPanelModel
    let onActivate: (NotchPanelItem) -> Void
    let onClose: () -> Void

    private var unavailableCount: Int {
        model.items.filter { !$0.isOnScreen || $0.isUnderNotch || !$0.isStableID }.count
    }

    var body: some View {
        VStack(spacing: 0) {
            if model.state == .ready {
                strip
            } else {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(L10n.t("读取隐藏图标…", "Reading hidden icons…"))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Divider().opacity(0.3)
            Spacer(minLength: 0)
            footer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            .regularMaterial,
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.primary.opacity(0.12), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var strip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 6) {
                ForEach(model.items) { item in
                    if isAvailable(item) {
                        Button {
                            onActivate(item)
                        } label: {
                            tile(item, interactive: true)
                        }
                        .buttonStyle(.plain)
                        .help(helpText(for: item))
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel(accessibilityLabel(item))
                        .accessibilityHint(L10n.t("打开该图标的菜单", "Open this icon's menu"))
                    } else {
                        tile(item, interactive: false)
                            .help(helpText(for: item))
                            .accessibilityElement(children: .combine)
                            .accessibilityLabel(accessibilityLabel(item))
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
        }
        .frame(height: 58)
    }

    private func tile(_ item: NotchPanelItem, interactive: Bool) -> some View {
        ZStack(alignment: .bottomTrailing) {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(interactive ? 0.07 : 0.035))
            icon(for: item)
                .frame(width: 26, height: 26)
                .padding(7)
            if !interactive {
                Image(systemName: unavailableSymbol(item))
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(3)
                    .background(Circle().fill(.regularMaterial))
                    .padding(2)
            }
        }
        .frame(width: 42, height: 42)
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .opacity(interactive ? 1 : 0.55)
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
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 1) {
            if let message = model.message {
                Text(message)
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            HStack(spacing: 4) {
                Text(L10n.t("App 替代图，非实时图标", "App substitutes, not live icons"))
                Text("·")
                Text(L10n.t("悬停查看名称", "Hover for names"))
                if unavailableCount > 0 {
                    Text("·")
                    Text(L10n.t("\(unavailableCount) 项不可安全打开", "\(unavailableCount) unavailable"))
                }
                Spacer(minLength: 4)
                Text("Esc")
            }
            .font(.system(size: 9))
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func isAvailable(_ item: NotchPanelItem) -> Bool {
        item.isOnScreen && !item.isUnderNotch && item.isStableID
    }

    private func unavailableSymbol(_ item: NotchPanelItem) -> String {
        if !item.isOnScreen { return "eye.slash" }
        if item.isUnderNotch { return "eye.slash" }
        return "lock"
    }

    private func helpText(for item: NotchPanelItem) -> String {
        var parts = [item.appName]
        if !item.title.isEmpty {
            parts.append(item.title)
        } else if !item.detail.isEmpty {
            parts.append(item.detail)
        }
        if !item.isOnScreen {
            parts.append(L10n.t("屏幕外，无法安全打开", "Off-screen; cannot open safely"))
        } else if item.isUnderNotch {
            parts.append(L10n.t("被刘海遮挡，无法安全打开", "Covered by the notch; cannot open safely"))
        } else if !item.isStableID {
            parts.append(L10n.t("缺少稳定标识，无法安全打开", "No stable identifier; cannot open safely"))
        }
        return parts.joined(separator: " · ")
    }

    private func accessibilityLabel(_ item: NotchPanelItem) -> String {
        helpText(for: item)
    }
}
