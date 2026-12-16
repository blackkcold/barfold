import AppKit
import BarFoldProtocol
import XCTest
@testable import BarFold

/// Releasing an unconfirmed hold is conservative screening, not proof of
/// closure. A failed fold must also keep its panel, button and message.
@MainActor
final class FoldedPanelRecoveryTests: XCTestCase {
    func testRevealReleasesOnlyReadableNoCandidateUnconfirmed() {
        XCTAssertEqual(
            FoldedPanelUnconfirmedReleasePolicy.decide(
                phaseIsUnconfirmed: true,
                barrierBusy: false,
                processSame: true,
                baseline: snapshot(visible: [1], menus: []),
                current: snapshot(visible: [1], menus: [])
            ),
            .release
        )
        // A previously open menu that is now gone is also a readable no-candidate
        // state; the current snapshot, not the baseline, decides.
        XCTAssertEqual(
            FoldedPanelUnconfirmedReleasePolicy.decide(
                phaseIsUnconfirmed: true,
                barrierBusy: false,
                processSame: true,
                baseline: snapshot(visible: [1], menus: [9]),
                current: snapshot(visible: [1], menus: [])
            ),
            .release
        )
    }

    func testRevealKeepsHoldForMenuNewWindowUnknownOrBusy() {
        let baseline = snapshot(visible: [1], menus: [])
        XCTAssertEqual(
            FoldedPanelUnconfirmedReleasePolicy.decide(
                phaseIsUnconfirmed: false,
                barrierBusy: false,
                processSame: true,
                baseline: baseline,
                current: baseline
            ),
            .keep("notUnconfirmed")
        )
        XCTAssertEqual(
            FoldedPanelUnconfirmedReleasePolicy.decide(
                phaseIsUnconfirmed: true,
                barrierBusy: true,
                processSame: true,
                baseline: baseline,
                current: baseline
            ),
            .keep("foldGateBusy")
        )
        XCTAssertEqual(
            FoldedPanelUnconfirmedReleasePolicy.decide(
                phaseIsUnconfirmed: true,
                barrierBusy: false,
                processSame: false,
                baseline: baseline,
                current: baseline
            ),
            .keep("processChanged")
        )
        XCTAssertEqual(
            FoldedPanelUnconfirmedReleasePolicy.decide(
                phaseIsUnconfirmed: true,
                barrierBusy: false,
                processSame: true,
                baseline: nil,
                current: baseline
            ),
            .keep("baselineUnreadable")
        )
        XCTAssertEqual(
            FoldedPanelUnconfirmedReleasePolicy.decide(
                phaseIsUnconfirmed: true,
                barrierBusy: false,
                processSame: true,
                baseline: baseline,
                current: nil
            ),
            .keep("windowListUnreadable")
        )
        XCTAssertEqual(
            FoldedPanelUnconfirmedReleasePolicy.decide(
                phaseIsUnconfirmed: true,
                barrierBusy: false,
                processSame: true,
                baseline: baseline,
                current: snapshot(visible: [1], menus: [9])
            ),
            .keep("menuWindowPresent")
        )
        XCTAssertEqual(
            FoldedPanelUnconfirmedReleasePolicy.decide(
                phaseIsUnconfirmed: true,
                barrierBusy: false,
                processSame: true,
                baseline: baseline,
                current: snapshot(visible: [1, 2], menus: [])
            ),
            .keep("candidateWindow")
        )
    }

    func testReleaseDisarmsAutoCollapseAfterPanelDismissal() {
        let controller = FoldedPanelController()
        var disarms = 0
        controller.onPreserveExpandedAfterUnconfirmedRelease = { disarms += 1 }

        // The panel is already gone; the expansion must still be preserved.
        XCTAssertFalse(controller.hasPanel)
        controller.preserveExpandedAfterUnconfirmedRelease()

        XCTAssertEqual(disarms, 1)
    }

    func testSuccessfulReadDoesNotResolvePriorHandoff() {
        let model = FoldedPanelModel()
        model.setScopedUnresolved(itemID: "icon-a", intent: .showMenu)

        // This is the same model projection handleReadComplete performs after a
        // successful read. It proves the icon snapshot, not that a previously
        // opened native surface closed.
        model.present(request: request())

        XCTAssertEqual(model.unresolvedItemID, "icon-a")
        XCTAssertEqual(model.unresolvedIntent, .showMenu)
        XCTAssertTrue(model.awaitsUserResolution)
    }

    func testRestoreWithoutGenerationRetriesFold() {
        let controller = FoldedPanelController()
        var folds: [Bool] = []
        controller.setTemporaryCollapsed = { collapsed in
            folds.append(collapsed)
            return true
        }
        controller.model.canRestoreFold = true

        controller.restoreFold()

        XCTAssertEqual(folds, [true])
        XCTAssertFalse(controller.model.canRestoreFold)
        XCTAssertEqual(controller.model.state, .idle)
    }

    func testFailedFoldKeepsWindowButtonAndMessage() {
        _ = NSApplication.shared
        let controller = FoldedPanelController()
        controller.context = { nil }
        XCTAssertNil(controller.present(geometry: panelTestGeometry(), context: panelTestRequest()))
        controller.setTemporaryCollapsed = { _ in false }
        controller.model.canRestoreFold = true

        controller.restoreFold()

        XCTAssertTrue(controller.hasPanel)
        XCTAssertTrue(controller.isWindowVisible)
        XCTAssertTrue(controller.model.canRestoreFold)
        XCTAssertEqual(controller.model.messageCode, "foldFailed")

        controller.close(reason: "test")
    }

    func testRestoreRefusesBusyBarrier() {
        let token = UUID()
        XCTAssertTrue(AXDispatchBarrier.shared.begin(token))
        defer { _ = AXDispatchBarrier.shared.cancel(token) }

        let controller = FoldedPanelController()
        controller.model.canRestoreFold = true

        controller.restoreFold()

        XCTAssertTrue(controller.model.canRestoreFold)
        XCTAssertEqual(controller.model.messageCode, "foldGateBusy")
        XCTAssertTrue(controller.model.awaitsUserResolution)
    }

    func testLateObservationCannotRestoreAfterRelease() {
        var handoff = NotchPanelHandoff()
        let id = UUID()
        XCTAssertTrue(handoff.begin(id))
        XCTAssertTrue(handoff.awaitTarget(id, ownsExpansion: true))
        XCTAssertTrue(handoff.dispatch(id))
        XCTAssertTrue(handoff.deferRestoration(id))
        XCTAssertEqual(handoff.phase, .unconfirmed)

        XCTAssertEqual(handoff.finish(id, .userOverride), .none)
        XCTAssertNil(handoff.generation)
        XCTAssertFalse(handoff.holdsExpansion)

        // A late linked close can still be observed by the tracker, but there
        // is no handoff left to authorize a fold.
        var tracker = NativeSurfaceTracker()
        XCTAssertEqual(tracker.receive(.linkedOpen(token: "late")), .waiting)
        XCTAssertEqual(tracker.receive(.linkedClosed(token: "late")), .closed("late"))
        XCTAssertEqual(handoff.finish(id, .finished), .none)
        XCTAssertFalse(handoff.holdsExpansion)
    }

    private func snapshot(
        visible: Set<UInt32>,
        menus: Set<UInt32>
    ) -> SurfaceWindowSnapshot {
        SurfaceWindowSnapshot(
            targetPID: 100,
            visibleWindowIDs: visible,
            menuWindowIDs: menus
        )
    }

    private func request() -> FoldedPanelRequest {
        let screen = Rect(x: 0, y: 0, width: 1440, height: 900)
        return FoldedPanelRequest(
            screens: [screen],
            bands: [],
            screen: screen,
            screenName: "test",
            selectedDisplayID: 1,
            notch: .zero,
            arrow: .zero,
            separator: nil,
            collapsed: false
        )
    }
}
