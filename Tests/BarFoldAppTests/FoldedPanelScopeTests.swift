import AppKit
import XCTest
@testable import BarFold

/// One failed row must not turn the whole grid into "unavailable".
@MainActor
final class FoldedPanelScopeTests: XCTestCase {
    func testUnresolvedOnlyDisablesItsOwnRow() {
        let model = FoldedPanelModel()
        let failed = item("failed")
        let other = item("other")

        model.setScopedUnresolved(itemID: failed.id, intent: .press)

        XCTAssertTrue(model.awaitsUserResolution)
        XCTAssertTrue(model.acceptsActions)
        XCTAssertFalse(model.isRowEnabled(failed))
        XCTAssertTrue(model.isRowEnabled(other))
        XCTAssertEqual(model.unresolvedCount(in: [failed, other]), 1)
        XCTAssertEqual(model.restrictedCount(in: [failed, other]), 0)
    }

    func testCapacitySummaryPrefersOneUnconfirmedOverEighteenUnavailable() {
        XCTAssertEqual(
            FoldedPanelCapacitySummary.kind(
                hiddenCount: 0,
                unresolvedCount: 1,
                restrictedCount: 0,
                itemCount: 18
            ),
            .unresolved(1)
        )
        XCTAssertEqual(
            FoldedPanelCapacitySummary.kind(
                hiddenCount: 0,
                unresolvedCount: 0,
                restrictedCount: 18,
                itemCount: 18
            ),
            .restricted(18)
        )
    }

    func testOtherRowCanSupersedeUnresolved() {
        XCTAssertTrue(FoldedPanelActivationPolicy.canSupersedeUnresolved(
            unresolvedItemID: "failed",
            awaitsUserResolution: true,
            targetItemID: "other"
        ))
        XCTAssertFalse(FoldedPanelActivationPolicy.canSupersedeUnresolved(
            unresolvedItemID: "failed",
            awaitsUserResolution: true,
            targetItemID: "failed"
        ))
        XCTAssertFalse(FoldedPanelActivationPolicy.canSupersedeUnresolved(
            unresolvedItemID: "failed",
            awaitsUserResolution: false,
            targetItemID: "other"
        ))
        XCTAssertFalse(FoldedPanelActivationPolicy.canSupersedeUnresolved(
            unresolvedItemID: nil,
            awaitsUserResolution: true,
            targetItemID: "other"
        ))
    }

    func testActionFailureDoesNotDisableOtherRows() {
        let model = FoldedPanelModel()
        let other = item("other")

        model.setActionFailure("已有菜单打开，未执行", code: "menuOpen")

        XCTAssertTrue(model.acceptsActions)
        XCTAssertTrue(model.isRowEnabled(other))
        XCTAssertEqual(model.messageCode, "menuOpen")
    }

    func testBadgeDistinguishesUnresolvedFromExpand() {
        let unresolved = FoldedPanelItemBadge.kind(
            canRequestOpen: true,
            isUnresolved: true,
            acceptsActions: true,
            opensAfterExpansion: true
        )
        let expand = FoldedPanelItemBadge.kind(
            canRequestOpen: true,
            isUnresolved: false,
            acceptsActions: true,
            opensAfterExpansion: true
        )

        XCTAssertEqual(unresolved, .unresolved)
        XCTAssertEqual(expand, .expands)
        XCTAssertNotEqual(unresolved.systemImage, expand.systemImage)
    }

    func testActionMessagingTimeoutIsWithinTheWidenedBudget() {
        XCTAssertGreaterThanOrEqual(FoldedPanelActionService.actionMessagingTimeout, 0.6)
        XCTAssertLessThanOrEqual(FoldedPanelActionService.actionMessagingTimeout, 0.8)
    }

    func testVisibleSummaryDoesNotCountUndisplayedUnresolvedItem() {
        let model = FoldedPanelModel()
        let visible = item("visible")
        model.setScopedUnresolved(itemID: "hidden", intent: .showMenu)

        XCTAssertEqual(model.unresolvedCount(in: [visible]), 0)
        XCTAssertTrue(model.hasUndisplayedUnresolvedItem(displayed: [visible]))
        XCTAssertEqual(
            FoldedPanelCapacitySummary.kind(
                hiddenCount: 0,
                unresolvedCount: model.unresolvedCount(in: [visible]),
                restrictedCount: model.restrictedCount(in: [visible]),
                itemCount: 1
            ),
            .total(1)
        )
    }

    func testHiddenUnresolvedStillHasRecoveryGuidance() {
        let model = FoldedPanelModel()
        let visible = item("visible")
        model.setScopedUnresolved(itemID: "hidden", intent: .showMenu)
        model.canRestoreFold = true

        // The footer's retry/restore entries stay available even when the
        // unresolved id is outside the visible grid, and the id is not swapped
        // for another row.
        XCTAssertTrue(model.hasUndisplayedUnresolvedItem(displayed: [visible]))
        XCTAssertEqual(model.unresolvedItemID, "hidden")
        XCTAssertTrue(model.acceptsActions)
        XCTAssertTrue(model.canRestoreFold)
    }

    private func item(_ id: String) -> FoldedPanelItem {
        panelTestItem(
            id: id,
            bundleID: "test.\(id)",
            appName: id,
            opensAfterExpansion: true,
            topology: "test"
        )
    }
}
