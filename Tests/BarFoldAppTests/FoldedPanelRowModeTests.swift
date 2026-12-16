import AppKit
import XCTest
@testable import BarFold

/// A row the panel cannot actually open must not be built as a Button and must
/// not offer the "open context menu" accessibility action: the AX refusal only
/// arrives after the click, so the tile has to look and read as read-only.
@MainActor
final class FoldedPanelRowModeTests: XCTestCase {
    func testReadOnlyItemExposesNoButtonOrAccessibilityAction() {
        let model = FoldedPanelModel()
        // Covered by the notch: the row still belongs to a confirmed process
        // and is visible, but the icon cannot be opened from the panel.
        let covered = item(isUnderNotch: true, canRequestOpen: false)

        // The panel accepts actions and its own row policy enables the row; the
        // old tile condition stopped here and built a Button anyway.
        XCTAssertTrue(model.acceptsActions)
        XCTAssertTrue(model.isRowEnabled(covered))
        XCTAssertFalse(covered.canRequestOpen)
        XCTAssertNotNil(covered.unavailableReason, "the read-only branch needs a reason to show")

        let mode = FoldedPanelRowMode.resolve(
            isRowEnabled: model.isRowEnabled(covered),
            canRequestOpen: covered.canRequestOpen
        )
        XCTAssertEqual(mode, .readOnly)

        // An openable row keeps its Button and its named context-menu action.
        let openable = item(isUnderNotch: false, canRequestOpen: true)
        XCTAssertTrue(openable.canRequestOpen)
        XCTAssertEqual(
            FoldedPanelRowMode.resolve(
                isRowEnabled: model.isRowEnabled(openable),
                canRequestOpen: openable.canRequestOpen
            ),
            .actionable
        )
    }

    private func item(isUnderNotch: Bool, canRequestOpen: Bool) -> FoldedPanelItem {
        panelTestItem(
            id: isUnderNotch ? "covered" : "openable",
            bundleID: "test.icon",
            appName: "Test",
            isUnderNotch: isUnderNotch,
            canOpenDirectly: canRequestOpen,
            topology: "test"
        )
    }
}
