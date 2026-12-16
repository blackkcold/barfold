import AppKit
import BarFoldProtocol
import XCTest
@testable import BarFold

/// One explicit surface-hold state must carry "a native surface may still be
/// open" for every protective rule. These tests drive the four defects through
/// the controller's real entry points: keep-expanded, safety finish, read,
/// disable, and temporary-fold arming restore.
@MainActor
final class FoldedPanelSurfaceHoldTests: XCTestCase {
    // MARK: - Defect 1: keep-expanded / safety must not revive an old arming

    func testKeepExpandedKeepsUnprovenSurfaceDisarmed() {
        let controller = makeController()
        var armed = true
        controller.isAutoCollapseArmed = { armed }
        controller.onRestoreAutoCollapseArming = { armed = $0 }
        XCTAssertNotNil(controller.installHandoffForTesting(
            phase: .unconfirmed,
            ownsExpansion: true
        ))

        controller.keepExpanded()

        XCTAssertFalse(controller.hasActiveHandoff)
        XCTAssertTrue(controller.hasSurfaceHold)
        // The app then re-applies the expansion as `panel-keep-expanded`, which
        // resolves to `.settings`. With the hold pending that must disarm, not
        // leave the old arming in place.
        let action = AutoCollapseArmingPolicy.action(
            collapsed: false,
            origin: ExpansionOrigin.resolve(reason: "panel-keep-expanded"),
            unprovenSurfaceHold: controller.hasSurfaceHold
        )
        XCTAssertEqual(action, .disarm)
        XCTAssertFalse(AutoCollapseArmingPolicy.arming(action, wasArmed: armed))
        XCTAssertFalse(armed)
    }

    func testSafetyFinishKeepsUnprovenSurfaceDisarmed() {
        let controller = makeController()
        var armStates: [Bool] = []
        controller.onRestoreAutoCollapseArming = { armStates.append($0) }
        XCTAssertNotNil(controller.installHandoffForTesting(
            phase: .confirmed,
            ownsExpansion: true
        ))

        controller.close(reason: "sleep")

        XCTAssertFalse(controller.hasActiveHandoff)
        XCTAssertTrue(controller.hasSurfaceHold)
        XCTAssertEqual(armStates, [false])
        // A lifecycle expansion resolves to `.startupRestore` → `.unchanged`
        // everywhere else; the hold must override it.
        let action = AutoCollapseArmingPolicy.action(
            collapsed: false,
            origin: .startupRestore,
            unprovenSurfaceHold: controller.hasSurfaceHold
        )
        XCTAssertEqual(action, .disarm)
    }

    // MARK: - Defect 2: reads may not fold an unproven surface

    func testReadRefusedWhileSurfaceHoldPending() {
        let controller = readTestController()
        var folds: [Bool] = []
        controller.setTemporaryCollapsed = { folds.append($0); return true }
        XCTAssertNotNil(controller.installHandoffForTesting(
            phase: .unconfirmed,
            ownsExpansion: false
        ))
        controller.close(reason: "button")
        XCTAssertTrue(controller.hasSurfaceHold)

        controller.beginReadForTesting()

        XCTAssertTrue(folds.isEmpty)
        XCTAssertFalse(controller.isReadingItems)
        XCTAssertEqual(controller.model.messageCode, "readSurfaceHoldPending")
        XCTAssertTrue(controller.model.canDeclareSurfaceClosed)
    }

    func testExplicitClosedActionClearsHoldAndAllowsRead() {
        let controller = readTestController()
        var folds: [Bool] = []
        controller.setTemporaryCollapsed = { folds.append($0); return true }
        XCTAssertNotNil(controller.installHandoffForTesting(
            phase: .unconfirmed,
            ownsExpansion: false
        ))
        controller.close(reason: "button")
        controller.beginReadForTesting()
        XCTAssertTrue(folds.isEmpty)

        controller.declareNativeSurfaceClosed()

        XCTAssertFalse(controller.hasSurfaceHold)
        XCTAssertFalse(controller.model.canDeclareSurfaceClosed)
        controller.beginReadForTesting()
        XCTAssertEqual(folds, [true])
        XCTAssertTrue(controller.isReadingItems)

        controller.close(reason: "test")
    }

    // MARK: - Defect 3: temporary read must restore only the prior arming

    func testTemporaryReadRestoresPriorArming() {
        let controller = readTestController()
        var folds: [Bool] = []
        var armed = true
        controller.isAutoCollapseArmed = { armed }
        controller.onRestoreAutoCollapseArming = { armed = $0 }
        controller.setTemporaryCollapsed = { collapsed in
            folds.append(collapsed)
            // The real app disarms on the temporary fold; a panel-transaction
            // expansion leaves the arming alone.
            if collapsed { armed = false }
            return true
        }

        controller.beginReadForTesting()
        XCTAssertEqual(folds, [true])
        XCTAssertFalse(armed)

        controller.completeReadForTesting()

        XCTAssertEqual(folds, [true, false])
        XCTAssertTrue(armed)
        XCTAssertFalse(controller.isReadingItems)
    }

    func testTemporaryReadDoesNotRestoreArmingUnderSurfaceHold() {
        let controller = readTestController()
        var folds: [Bool] = []
        var armed = true
        controller.isAutoCollapseArmed = { armed }
        controller.onRestoreAutoCollapseArming = { armed = $0 }
        controller.setTemporaryCollapsed = { collapsed in
            folds.append(collapsed)
            if collapsed { armed = false }
            return true
        }

        controller.beginReadForTesting()
        XCTAssertEqual(folds, [true])
        // A surface becomes unproven during the read transaction.
        controller.installSurfaceHoldForTesting()

        controller.completeReadForTesting()

        XCTAssertEqual(folds, [true, false])
        XCTAssertFalse(armed)
        XCTAssertTrue(controller.hasSurfaceHold)
    }

    // MARK: - Defect 4: disable suppresses display without folding

    func testDisableSuppressesLaterAsyncRestorationShown() {
        _ = NSApplication.shared
        let controller = makeController()
        controller.context = { nil }
        XCTAssertNil(controller.present(geometry: panelTestGeometry(), context: panelTestRequest()))
        XCTAssertNotNil(controller.installHandoffForTesting(
            phase: .dispatched,
            ownsExpansion: true
        ))

        // The app's disable path. It must suppress display synchronously, not
        // only when a close reason happens to be routed elsewhere.
        controller.close(reason: "disable")

        XCTAssertFalse(controller.canRevealShelf)
        // The arrow-menu recovery entry survives: the pending handoff is kept
        // and only the window is ordered aside.
        XCTAssertTrue(controller.model.canRestoreFold)

        // A late observation deadline would have called exactly this.
        controller.exposeManualRestorationForTesting("late", code: "late")
        XCTAssertFalse(controller.isWindowVisible)

        controller.close(reason: "collapse")
    }

    func testDisableDoesNotFoldUnprovenSurface() {
        let controller = makeController()
        var folds: [Bool] = []
        controller.setTemporaryCollapsed = { folds.append($0); return true }
        XCTAssertNotNil(controller.installHandoffForTesting(
            phase: .unconfirmed,
            ownsExpansion: false
        ))
        controller.close(reason: "button")
        XCTAssertTrue(controller.hasSurfaceHold)
        XCTAssertEqual(folds, [])

        // A new transaction is being prepared when the panel is disabled. Its
        // cancellation must not fold the bar whose earlier surface is unproven.
        XCTAssertNotNil(controller.installHandoffForTesting(
            phase: .preparing,
            ownsExpansion: true
        ))
        controller.setDisplayEnabled(false)

        XCTAssertEqual(folds, [])
        XCTAssertTrue(controller.hasSurfaceHold)
    }

    // MARK: - Helpers

    /// Tests drive rule (d) themselves; a unit-test process is not reliably
    /// visible through NSRunningApplication, so inject "same instance".
    private func makeController() -> FoldedPanelController {
        let controller = FoldedPanelController()
        controller.processStatus = { _ in .same }
        return controller
    }

    private func readTestController() -> FoldedPanelController {
        let controller = makeController()
        controller.isAXTrusted = { true }
        controller.context = { self.panelTestRequest() }
        return controller
    }
}
