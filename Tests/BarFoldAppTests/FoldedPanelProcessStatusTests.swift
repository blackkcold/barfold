import AppKit
import BarFoldProtocol
import XCTest
@testable import BarFold

/// `.unknown` process identity is not an exit. Only `.exited` may clear the
/// hold, end the handoff or allow a fold; `.unknown` keeps the bar expanded and
/// says so honestly. An exited target settles the hold, the handoff and the
/// unconfirmed row together without folding.
@MainActor
final class FoldedPanelProcessStatusTests: XCTestCase {
    func testUnknownProcessIdentityKeepsHold() {
        let controller = FoldedPanelController()
        controller.processStatus = { _ in .unknown }
        XCTAssertNotNil(controller.installHandoffForTesting(
            phase: .confirmed,
            ownsExpansion: false
        ))

        controller.refreshSurfaceHold()

        XCTAssertTrue(controller.hasSurfaceHold)
    }

    func testExitedProcessClearsHold() {
        let controller = FoldedPanelController()
        controller.processStatus = { _ in .exited }
        XCTAssertNotNil(controller.installHandoffForTesting(
            phase: .dispatched,
            ownsExpansion: false
        ))

        controller.refreshSurfaceHold()

        XCTAssertFalse(controller.hasSurfaceHold)
    }

    func testUnknownProcessKeepsBarExpanded() {
        let controller = FoldedPanelController()
        controller.processStatus = { _ in .unknown }
        var folds: [Bool] = []
        controller.setTemporaryCollapsed = { folds.append($0); return true }
        XCTAssertNotNil(controller.installHandoffForTesting(
            phase: .unconfirmed,
            ownsExpansion: true
        ))

        controller.releaseUnconfirmedHandoffIfSafe()

        XCTAssertTrue(controller.hasSurfaceHold)
        XCTAssertTrue(controller.hasActiveHandoff)
        XCTAssertTrue(folds.isEmpty)
        XCTAssertEqual(controller.model.messageCode, "processStateUnknown")
        // The copy must not claim the app quit.
        XCTAssertFalse(controller.model.message?.contains("已退出") ?? false)
        XCTAssertFalse(controller.model.message?.contains("quit") ?? false)
    }

    func testUnknownDoesNotEndHandoffAsExited() {
        let controller = FoldedPanelController()
        controller.processStatus = { _ in .unknown }
        var events: [String] = []
        controller.onPanelEvent = { event, code in events.append("\(event):\(code)") }
        XCTAssertNotNil(controller.installHandoffForTesting(
            phase: .unconfirmed,
            ownsExpansion: false
        ))

        controller.refreshSurfaceHold()

        XCTAssertTrue(controller.hasActiveHandoff)
        XCTAssertTrue(controller.hasSurfaceHold)
        XCTAssertEqual(controller.model.unresolvedItemID, "icon-a")
        XCTAssertFalse(events.contains("panel_process_exited:processExited"))
    }

    func testExitedProcessClearsHandoffAndUnresolved() {
        let controller = FoldedPanelController()
        controller.processStatus = { _ in .exited }
        XCTAssertNotNil(controller.installHandoffForTesting(
            phase: .unconfirmed,
            ownsExpansion: false
        ))

        controller.refreshSurfaceHold()

        XCTAssertFalse(controller.hasSurfaceHold)
        XCTAssertFalse(controller.hasActiveHandoff)
        XCTAssertNil(controller.model.unresolvedItemID)
        XCTAssertNil(controller.model.message)
        XCTAssertFalse(controller.model.awaitsUserResolution)
    }

    func testExitedProcessDoesNotFold() {
        let controller = FoldedPanelController()
        controller.processStatus = { _ in .exited }
        var folds: [Bool] = []
        controller.setTemporaryCollapsed = { folds.append($0); return true }
        XCTAssertNotNil(controller.installHandoffForTesting(
            phase: .confirmed,
            ownsExpansion: true
        ))

        controller.refreshSurfaceHold()

        XCTAssertTrue(folds.isEmpty)
        XCTAssertFalse(controller.hasSurfaceHold)
        XCTAssertFalse(controller.hasActiveHandoff)
    }

    func testActiveNewTransactionSurvivesOldProcessExit() {
        let controller = FoldedPanelController()
        let old = SurfaceProcessIdentity(
            pid: 4242,
            bundleID: "com.example.old",
            launchDate: Date(timeIntervalSince1970: 1000)
        )
        let new = SurfaceProcessIdentity(
            pid: 4343,
            bundleID: "com.example.new",
            launchDate: Date(timeIntervalSince1970: 2000)
        )
        controller.processStatus = { identity in identity == old ? .exited : .same }

        controller.installSurfaceHoldForTesting(old)
        XCTAssertNotNil(controller.installHandoffForTesting(
            phase: .dispatched,
            ownsExpansion: false,
            unresolvedItemID: "icon-new",
            surfaceTarget: new,
            withHold: false
        ))
        XCTAssertEqual(controller.model.unresolvedItemID, "icon-new")

        controller.refreshSurfaceHold()

        // The old hold is gone (that process exited), but the newer
        // transaction and its unconfirmed row survive untouched.
        XCTAssertFalse(controller.hasSurfaceHold)
        XCTAssertTrue(controller.hasActiveHandoff)
        XCTAssertEqual(controller.model.unresolvedItemID, "icon-new")
    }
}
