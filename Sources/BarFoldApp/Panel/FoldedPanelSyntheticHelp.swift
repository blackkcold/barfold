import SwiftUI

/// In-app help for the optional synthetic right-click relay. The same content
/// is mirrored in `docs/panel-right-click.md`; this embedded copy keeps the
/// settings sheet readable offline without bundling resources or adding a
/// Markdown dependency.
enum FoldedPanelSyntheticHelp {
    struct Section: Identifiable {
        let id: String
        let title: String
        let paragraphs: [String]
    }

    static var sections: [Section] {
        L10n.isChinese ? chineseSections : englishSections
    }

    /// Plain text for diagnostics/tests. It must keep the key topics: the
    /// permission, the pointer, the target display, the disable path and the
    /// no-copy/no-background boundary.
    static var plainText: String {
        sections.map { section in
            ([section.title] + section.paragraphs).joined(separator: "\n")
        }.joined(separator: "\n\n")
    }

    private static var chineseSections: [Section] {
        [
            Section(
                id: "status",
                title: "这是什么",
                paragraphs: [
                    "默认关闭。开启后，若图标没有提供原生菜单动作，在面板图标上按下并松开物理右键，BarFold 会尝试在目标屏幕的菜单栏按位置代发一次右键。",
                    "指针会移到图标中心，只有确认你没有操作鼠标时才尝试归位。系统不能锁定接收窗口，最后一刻布局变化仍可能误点。只想使用应用提供的菜单动作，请保持关闭。",
                ]
            ),
            Section(
                id: "why",
                title: "哪些图标支持右键",
                paragraphs: [
                    "图标或其唯一可核实的按钮提供 AXShowMenu 时，只调用该动作，失败不改用模拟右键。中继只适用于展开后可见、与分隔符同屏的图标。图标或窗口无法核实时，请求会在发送前被拒绝。不会移动图标、补发或改用左键。",
                ]
            ),
            Section(
                id: "permission",
                title: "权限",
                paragraphs: [
                    "读取图标需要辅助功能权限。若中继缺少事件合成权限，只有点「请求事件合成权限」才会申请。授权后请重新右键，不会自动执行上一次操作。",
                ]
            ),
            Section(
                id: "failure",
                title: "出错时",
                paragraphs: [
                    "如果无法确认菜单或弹窗是否已关闭，你仍可浏览图标，但不能操作或重新读取。隐藏面板不会解除保护。请先关闭菜单或弹窗，再点面板底部的「我已关闭该原生界面」，或用箭头菜单中的「确认原生界面已关闭」。手动确认不会重发动作，也不会自动折叠。",
                ]
            ),
            Section(
                id: "disable",
                title: "如何关闭",
                paragraphs: [
                    "在设置 → 菜单栏 → 刘海下方图标面板中关闭「面板右键中继」。关闭后不会模拟右键，也不会请求事件合成权限。",
                ]
            ),
            Section(
                id: "privacy",
                title: "隐私",
                paragraphs: [
                    "不复制、不绘制原生菜单；不新增屏幕录制、输入监控、私有 API 或后台输入。",
                ]
            ),
        ]
    }

    private static var englishSections: [Section] {
        [
            Section(
                id: "status",
                title: "What this is",
                paragraphs: [
                    "Off by default. If the icon has no native menu action, a complete physical right-click on its panel tile can relay one right-click by position in the menu bar on the target display.",
                    "The pointer moves to the icon’s centre. BarFold tries to return it only if it can rule out intervening mouse activity. The system cannot lock the receiving window. A last-moment layout change could click the wrong icon. Leave this off to use only native actions.",
                ]
            ),
            Section(
                id: "why",
                title: "Which icons support right-clicks",
                paragraphs: [
                    "If the icon or its sole verified button offers AXShowMenu, only that action is attempted, even on failure. The relay requires an expanded, visible icon on the separator’s display. If the icon or window cannot be verified, the request is refused before sending. BarFold never moves icons, retries or substitutes a left click.",
                ]
            ),
            Section(
                id: "permission",
                title: "Permission",
                paragraphs: [
                    "Reading icons needs Accessibility. If the relay lacks event-synthesis permission, only the “Request event synthesis permission” button requests it. Right-click again after granting access. The previous click is never replayed.",
                ]
            ),
            Section(
                id: "failure",
                title: "If something goes wrong",
                paragraphs: [
                    "If a menu or pop-up may still be open, you can browse icons but cannot activate or reload them. Hiding the panel does not clear the protection. Close the menu or pop-up, then choose \"I closed the native surface\" at the bottom of the panel, or \"Confirm the native surface is closed\" in the arrow menu. Manual confirmation does not resend the action or fold the bar automatically.",
                ]
            ),
            Section(
                id: "disable",
                title: "How to disable",
                paragraphs: [
                    "Turn off \"Panel right-click relay\" in Settings → Menu Bar → Panel below the notch. With it off, no right-click is simulated and no event-synthesis permission is requested.",
                ]
            ),
            Section(
                id: "privacy",
                title: "Privacy",
                paragraphs: [
                    "No copied or drawn native menus; no screen recording, input monitoring, private APIs or background input.",
                ]
            ),
        ]
    }
}

/// Scrollable in-app help sheet. It uses plain SwiftUI text, so light/dark,
/// increased contrast and text scaling all work without a Markdown renderer or
/// a third-party dependency.
struct FoldedPanelSyntheticHelpView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Text(L10n.t("面板右键说明", "Panel right-click help"))
                    .font(.system(size: 15, weight: .semibold))
                Spacer(minLength: 8)
                Button(L10n.t("关闭", "Close")) { dismiss() }
                    .controlSize(.small)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(FoldedPanelSyntheticHelp.sections) { section in
                        VStack(alignment: .leading, spacing: 5) {
                            Text(section.title)
                                .font(.system(size: 13, weight: .semibold))
                            ForEach(section.paragraphs, id: \.self) { paragraph in
                                Text(paragraph)
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .textSelection(.enabled)
                            }
                        }
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(minWidth: 520, idealWidth: 560, minHeight: 420, idealHeight: 540)
    }
}
