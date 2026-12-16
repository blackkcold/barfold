import AppKit
import BarFoldProtocol
import XCTest
@testable import BarFold

/// An unproven handoff must never leave auto-collapse armed. The panel cannot
/// prove the native surface closed (`hasOpenMenu()` only recognizes layer-101
/// windows and answers `false` for everything else), so a later auto-fold could
/// hide a bar whose menu is still open. AGENTS.md invariant 6 requires the bar
/// to stay expanded until the user or a proven close ends it.
@MainActor
final class FoldedPanelUnconfirmedAbandonmentTests: XCTestCase {
    private let fakeIdentity = SurfaceProcessIdentity(
        pid: 4242,
        bundleID: "test.unconfirmed",
        launchDate: Date(timeIntervalSince1970: 1_000)
    )

    func testClosingUnconfirmedHandoffDisarmsAutoCollapse() {
        let controller = testController()
        var disarms = 0
        controller.onPreserveExpandedAfterUnconfirmedRelease = { disarms += 1 }
        // A hover/CLI/settings expansion means the transaction does not own the
        // expansion; closing the panel takes the abandonment path.
        XCTAssertNotNil(controller.installHandoffForTesting(
            phase: .unconfirmed,
            ownsExpansion: false,
            surfaceTarget: fakeIdentity
        ))

        controller.close(reason: "button")

        XCTAssertEqual(disarms, 1)
        XCTAssertFalse(controller.hasActiveHandoff)
        XCTAssertFalse(controller.hasPanel)
    }

    func testRetryUnconfirmedHandoffDisarmsAutoCollapse() {
        let controller = testController()
        var disarms = 0
        controller.onPreserveExpandedAfterUnconfirmedRelease = { disarms += 1 }
        XCTAssertNotNil(controller.installHandoffForTesting(
            phase: .unconfirmed,
            ownsExpansion: false,
            surfaceTarget: fakeIdentity
        ))

        // A retry is a new send. While the previous native surface is unproven
        // it is refused before the old transaction is torn down (fix 3), so
        // neither the handoff nor the hold is abandoned here.
        controller.retryUnresolvedItem()

        XCTAssertEqual(disarms, 0)
        XCTAssertTrue(controller.hasActiveHandoff)
        XCTAssertTrue(controller.hasSurfaceHold)
        XCTAssertEqual(controller.model.messageCode, "surfaceHoldBlocksNewAction")

        // Closing the shelf still abandons the unconfirmed transaction: the bar
        // stays expanded and auto-collapse is disarmed, without folding.
        controller.close(reason: "button")

        XCTAssertEqual(disarms, 1)
        XCTAssertFalse(controller.hasActiveHandoff)
        XCTAssertTrue(controller.hasSurfaceHold)
    }

    func testOpenSurfaceOffersRecoveryInsteadOfAnImpossibleRetry() {
        let controller = testController()
        let other = item()
        controller.model.installItemsForTesting([other])
        controller.model.activeItemID = "icon-a"
        controller.installSurfaceHoldForTesting(fakeIdentity)
        controller.exposeManualRestorationForTesting("unconfirmed", code: "surfaceOpenUnconfirmed")

        XCTAssertTrue(controller.model.canDeclareSurfaceClosed)
        XCTAssertTrue(controller.model.canRestoreFold)
        XCTAssertEqual(controller.model.unresolvedItemID, "icon-a")
        XCTAssertNil(controller.model.intentForRetry(itemID: "icon-a"))
        XCTAssertFalse(controller.model.isRowEnabled(other))
        XCTAssertEqual(controller.model.restrictedCount(in: [other]), 0, "the icon itself is not broken")
        controller.declareNativeSurfaceClosed()
        XCTAssertTrue(controller.model.isRowEnabled(other))
        XCTAssertNil(controller.model.unresolvedItemID)
        XCTAssertFalse(controller.hasActiveHandoff)
    }

    func testHoldPausesAReadRetryUntilTheUserDeclaresClosure() {
        let controller = testController()
        controller.model.invalidateSnapshot()
        XCTAssertTrue(controller.model.canRetryRead)
        controller.installSurfaceHoldForTesting(fakeIdentity)
        XCTAssertFalse(controller.model.canRetryRead)
        controller.declareNativeSurfaceClosed()
        XCTAssertTrue(controller.model.canRetryRead)
        XCTAssertFalse(controller.hasSurfaceHold)
    }

    func testSwitchingTargetWhileUnconfirmedDisarmsAutoCollapse() {
        let controller = testController()
        var disarms = 0
        controller.onPreserveExpandedAfterUnconfirmedRelease = { disarms += 1 }
        XCTAssertNotNil(controller.installHandoffForTesting(
            phase: .unconfirmed,
            ownsExpansion: false,
            surfaceTarget: fakeIdentity
        ))

        // Superseding the unresolved row would open a second native surface
        // while the first is unproven. Fix 3 refuses it before any AX and
        // leaves the old transaction intact, so nothing is abandoned.
        controller.activateForTesting(item(), intent: .press)

        XCTAssertEqual(disarms, 0)
        XCTAssertTrue(controller.hasActiveHandoff)
        XCTAssertTrue(controller.hasSurfaceHold)
        XCTAssertEqual(controller.model.messageCode, "surfaceHoldBlocksNewAction")
    }

    func testConfirmedCloseDoesNotDisarm() {
        // A proven close (linkedClosed) ends in `.finished`; it is not an
        // abandonment and must keep the normal arming/fold rules.
        XCTAssertFalse(FoldedPanelController.abandoningUnprovenTransaction(phase: .finished))
        XCTAssertFalse(FoldedPanelController.abandoningUnprovenTransaction(phase: .cancelled))
        XCTAssertTrue(FoldedPanelController.abandoningUnprovenTransaction(phase: .unconfirmed))
        XCTAssertTrue(FoldedPanelController.abandoningUnprovenTransaction(phase: .dispatched))
        XCTAssertTrue(FoldedPanelController.abandoningUnprovenTransaction(phase: .confirmed))

        // An explicit user fold ends the handoff too, but it is the user's own
        // decision: it must not be treated as an abandonment.
        let controller = testController()
        var disarms = 0
        controller.onPreserveExpandedAfterUnconfirmedRelease = { disarms += 1 }
        XCTAssertNotNil(controller.installHandoffForTesting(
            phase: .unconfirmed,
            ownsExpansion: true,
            surfaceTarget: fakeIdentity
        ))

        controller.close(reason: "collapse")

        XCTAssertEqual(disarms, 0)
        XCTAssertFalse(controller.hasActiveHandoff)
    }

    func testUnknownProcessKeepsHold() {
        let controller = testController()
        controller.processStatus = { _ in .unknown }
        XCTAssertNotNil(controller.installHandoffForTesting(
            phase: .dispatched,
            ownsExpansion: false,
            surfaceTarget: fakeIdentity
        ))

        controller.refreshSurfaceHold()

        XCTAssertTrue(controller.hasSurfaceHold)
        XCTAssertTrue(controller.hasActiveHandoff)
    }

    func testExitedProcessClearsHold() {
        let controller = testController()
        controller.processStatus = { _ in .exited }
        XCTAssertNotNil(controller.installHandoffForTesting(
            phase: .dispatched,
            ownsExpansion: false,
            surfaceTarget: fakeIdentity
        ))

        controller.refreshSurfaceHold()

        XCTAssertFalse(controller.hasSurfaceHold)
        XCTAssertFalse(controller.hasActiveHandoff)
    }

    private func testController() -> FoldedPanelController {
        let controller = FoldedPanelController()
        controller.processStatus = { _ in .same }
        controller.isAXTrusted = { true }
        return controller
    }

    private func item() -> FoldedPanelItem {
        panelTestItem(id: "other", bundleID: "test.other", appName: "Other", topology: "test")
    }
}
