import Foundation
import XCTest
@testable import BarFoldProtocol

final class FoldedPanelAutoPresentationTests: XCTestCase {
    private func decide(
        _ reason: String,
        panelEnabled: Bool = true,
        engineAvailable: Bool = true,
        safeMode: Bool = false,
        pendingRestoration: Bool = false,
        menuOpen: Bool = false,
        alreadyVisible: Bool = false
    ) -> FoldedPanelAutoPresentDecision {
        FoldedPanelAutoPresentation.decide(
            reason: reason,
            panelEnabled: panelEnabled,
            engineAvailable: engineAvailable,
            safeMode: safeMode,
            pendingRestoration: pendingRestoration,
            menuOpen: menuOpen,
            alreadyVisible: alreadyVisible
        )
    }

    // MARK: - Automatic presentation after expansion

    func testAutoPresentWhitelistIsExactlyHoverClickAndFoldHotkey() {
        XCTAssertEqual(decide("hover"), .present(.hover))
        XCTAssertEqual(decide("click"), .present(.click))
        XCTAssertEqual(decide("hotkey"), .present(.hotkey))
    }

    func testAutoPresentBlacklistKeepsMenuCLIRestoreAndTransactionsOut() {
        let reasons = [
            "menu", "cli", "restore", "panel-transaction", "panel-keep-expanded",
            "safe-mode", "screen-change", "auto", "hover-simulate", "launch", "wake",
        ]
        for reason in reasons {
            XCTAssertEqual(
                decide(reason),
                .suppress("reasonNotEligible"),
                "reason \(reason) must never auto-present the shelf"
            )
        }
    }

    func testAutoPresentReportsFirstGateFailureInPriorityOrder() {
        XCTAssertEqual(decide("hover", panelEnabled: false), .suppress("panelDisabled"))
        XCTAssertEqual(
            decide("hover", panelEnabled: false, engineAvailable: false),
            .suppress("panelDisabled")
        )
        XCTAssertEqual(decide("hover", engineAvailable: false), .suppress("engineUnavailable"))
        XCTAssertEqual(decide("hover", safeMode: true), .suppress("safeMode"))
        XCTAssertEqual(decide("hover", pendingRestoration: true), .suppress("handoffPending"))
        XCTAssertEqual(decide("hover", menuOpen: true), .suppress("menuOpen"))
    }

    func testAutoPresentRefusesMenuOpenAndPendingHandoffEvenWhenOtherwiseEligible() {
        XCTAssertEqual(
            decide("click", pendingRestoration: true, menuOpen: true),
            .suppress("handoffPending")
        )
        XCTAssertEqual(
            decide("hotkey", pendingRestoration: false, menuOpen: true),
            .suppress("menuOpen")
        )
    }

    func testAutoPresentRevealsExistingPanelWithoutRebuild() {
        XCTAssertEqual(decide("hover", alreadyVisible: true), .reveal)
        XCTAssertEqual(
            decide("menu", alreadyVisible: true),
            .suppress("reasonNotEligible")
        )
    }

    // MARK: - Pointer-leave close policy

    func testDwellDoesNotCloseBeforePointerEverEntersPanelOrMenuBar() {
        var policy = FoldedPanelDwellPolicy()
        let start = Date(timeIntervalSinceReferenceDate: 1000)
        XCTAssertFalse(policy.update(
            pointerInsidePanel: false,
            pointerInsideMenuBar: false,
            now: start
        ))
        XCTAssertFalse(policy.update(
            pointerInsidePanel: false,
            pointerInsideMenuBar: false,
            now: start.addingTimeInterval(5)
        ))
    }

    func testDwellClosesAfterPointerEntersThenLeavesBothRegions() {
        var policy = FoldedPanelDwellPolicy()
        let entered = Date(timeIntervalSinceReferenceDate: 2000)
        XCTAssertFalse(policy.update(
            pointerInsidePanel: true,
            pointerInsideMenuBar: false,
            now: entered
        ))
        let left = entered.addingTimeInterval(0.2)
        XCTAssertFalse(policy.update(
            pointerInsidePanel: false,
            pointerInsideMenuBar: false,
            now: left
        ))
        XCTAssertFalse(policy.update(
            pointerInsidePanel: false,
            pointerInsideMenuBar: false,
            now: left.addingTimeInterval(0.59)
        ))
        XCTAssertTrue(policy.update(
            pointerInsidePanel: false,
            pointerInsideMenuBar: false,
            now: left.addingTimeInterval(0.61)
        ))
    }

    func testDwellTreatsMenuBarAsInsideAndResetsLeaveTimerOnReentry() {
        var policy = FoldedPanelDwellPolicy()
        let menuBar = Date(timeIntervalSinceReferenceDate: 3000)
        XCTAssertFalse(policy.update(
            pointerInsidePanel: false,
            pointerInsideMenuBar: true,
            now: menuBar
        ))
        let left = menuBar.addingTimeInterval(0.5)
        XCTAssertFalse(policy.update(
            pointerInsidePanel: false,
            pointerInsideMenuBar: false,
            now: left
        ))
        XCTAssertFalse(policy.update(
            pointerInsidePanel: true,
            pointerInsideMenuBar: false,
            now: left.addingTimeInterval(0.5)
        ))
        XCTAssertFalse(policy.update(
            pointerInsidePanel: false,
            pointerInsideMenuBar: false,
            now: left.addingTimeInterval(1.0)
        ))
        XCTAssertTrue(policy.update(
            pointerInsidePanel: false,
            pointerInsideMenuBar: false,
            now: left.addingTimeInterval(1.61)
        ))

        policy.reset()
        XCTAssertFalse(policy.update(
            pointerInsidePanel: false,
            pointerInsideMenuBar: false,
            now: left.addingTimeInterval(10)
        ))
    }

    // MARK: - Cross-display leave grace and first-read protection

    func testDwellCrossScreenKeepsThePanelReachableWithLongerGrace() {
        // The shelf sits under the built-in notch while the pointer and the
        // arrow live on the external display. Crossing that gap takes far more
        // than the 0.6 s same-display grace, so the policy must use the
        // cross-display budget instead of closing mid-flight.
        var policy = FoldedPanelDwellPolicy()
        let entered = Date(timeIntervalSinceReferenceDate: 4000)
        XCTAssertFalse(policy.update(
            pointerInsidePanel: false,
            pointerInsideMenuBar: true,
            now: entered
        ))
        let left = entered.addingTimeInterval(0.2)
        XCTAssertFalse(policy.update(
            pointerInsidePanel: false,
            pointerInsideMenuBar: false,
            pointerOnPanelDisplay: false,
            now: left
        ))
        XCTAssertFalse(policy.update(
            pointerInsidePanel: false,
            pointerInsideMenuBar: false,
            pointerOnPanelDisplay: false,
            now: left.addingTimeInterval(0.61)
        ))
        XCTAssertFalse(policy.update(
            pointerInsidePanel: false,
            pointerInsideMenuBar: false,
            pointerOnPanelDisplay: false,
            now: left.addingTimeInterval(2.49)
        ))
        XCTAssertTrue(policy.update(
            pointerInsidePanel: false,
            pointerInsideMenuBar: false,
            pointerOnPanelDisplay: false,
            now: left.addingTimeInterval(2.51)
        ))
    }

    func testDwellNeverAutoClosesBeforeTheFirstReadCompletes() {
        // "Expand and read" is the only entry to a usable shelf. Closing the
        // untouched needsSnapshot prompt would make the feature unreachable.
        var policy = FoldedPanelDwellPolicy()
        let entered = Date(timeIntervalSinceReferenceDate: 5000)
        XCTAssertFalse(policy.update(
            pointerInsidePanel: true,
            pointerInsideMenuBar: false,
            now: entered
        ))
        let left = entered.addingTimeInterval(0.2)
        XCTAssertFalse(policy.update(
            pointerInsidePanel: false,
            pointerInsideMenuBar: false,
            awaitingFirstRead: true,
            now: left
        ))
        XCTAssertFalse(policy.update(
            pointerInsidePanel: false,
            pointerInsideMenuBar: false,
            awaitingFirstRead: true,
            now: left.addingTimeInterval(60)
        ))
        // Once the read produced rows, the normal same-display budget applies
        // and starts from the current tick, never from the protected period.
        XCTAssertFalse(policy.update(
            pointerInsidePanel: false,
            pointerInsideMenuBar: false,
            awaitingFirstRead: false,
            now: left.addingTimeInterval(61)
        ))
        XCTAssertTrue(policy.update(
            pointerInsidePanel: false,
            pointerInsideMenuBar: false,
            awaitingFirstRead: false,
            now: left.addingTimeInterval(61.61)
        ))
    }

    func testDwellReentryDuringCrossScreenGraceResetsTheTimer() {
        var policy = FoldedPanelDwellPolicy()
        let entered = Date(timeIntervalSinceReferenceDate: 6000)
        XCTAssertFalse(policy.update(
            pointerInsidePanel: false,
            pointerInsideMenuBar: true,
            now: entered
        ))
        let left = entered.addingTimeInterval(0.2)
        XCTAssertFalse(policy.update(
            pointerInsidePanel: false,
            pointerInsideMenuBar: false,
            pointerOnPanelDisplay: false,
            now: left
        ))
        XCTAssertFalse(policy.update(
            pointerInsidePanel: true,
            pointerInsideMenuBar: false,
            pointerOnPanelDisplay: false,
            now: left.addingTimeInterval(1.0)
        ))
        XCTAssertFalse(policy.update(
            pointerInsidePanel: false,
            pointerInsideMenuBar: false,
            pointerOnPanelDisplay: false,
            now: left.addingTimeInterval(1.1)
        ))
        XCTAssertFalse(policy.update(
            pointerInsidePanel: false,
            pointerInsideMenuBar: false,
            pointerOnPanelDisplay: false,
            now: left.addingTimeInterval(3.59)
        ))
        XCTAssertTrue(policy.update(
            pointerInsidePanel: false,
            pointerInsideMenuBar: false,
            pointerOnPanelDisplay: false,
            now: left.addingTimeInterval(3.61)
        ))
    }

    func testDwellMenuBarStillPausesTheCountdown() {
        var policy = FoldedPanelDwellPolicy()
        let entered = Date(timeIntervalSinceReferenceDate: 7000)
        XCTAssertFalse(policy.update(
            pointerInsidePanel: false,
            pointerInsideMenuBar: false,
            awaitingFirstRead: true,
            now: entered
        ))
        XCTAssertFalse(policy.update(
            pointerInsidePanel: false,
            pointerInsideMenuBar: true,
            awaitingFirstRead: true,
            now: entered.addingTimeInterval(1)
        ))
        // Menu open is represented as "inside both regions" by the caller; it
        // must reset even when the first read already succeeded.
        XCTAssertFalse(policy.update(
            pointerInsidePanel: true,
            pointerInsideMenuBar: true,
            now: entered.addingTimeInterval(2)
        ))
        XCTAssertFalse(policy.update(
            pointerInsidePanel: false,
            pointerInsideMenuBar: false,
            now: entered.addingTimeInterval(2.1)
        ))
        XCTAssertTrue(policy.update(
            pointerInsidePanel: false,
            pointerInsideMenuBar: false,
            now: entered.addingTimeInterval(2.71)
        ))
    }

    func testDwellStaysCloseTrueUntilTheCallerOwnsTheState() {
        // close(reason:) is idempotent in the controller; the policy must not
        // flip back to false after the threshold just because it is ticked
        // again before the window is torn down.
        var policy = FoldedPanelDwellPolicy()
        let entered = Date(timeIntervalSinceReferenceDate: 8000)
        XCTAssertFalse(policy.update(
            pointerInsidePanel: true,
            pointerInsideMenuBar: false,
            now: entered
        ))
        let left = entered.addingTimeInterval(0.1)
        XCTAssertFalse(policy.update(
            pointerInsidePanel: false,
            pointerInsideMenuBar: false,
            now: left
        ))
        XCTAssertTrue(policy.update(
            pointerInsidePanel: false,
            pointerInsideMenuBar: false,
            now: left.addingTimeInterval(0.7)
        ))
        XCTAssertTrue(policy.update(
            pointerInsidePanel: false,
            pointerInsideMenuBar: false,
            now: left.addingTimeInterval(1.4)
        ))
    }

    // MARK: - Resign-key close policy

    func testResignKeyNeverClosesBeforeTheFirstRead() {
        XCTAssertFalse(FoldedPanelResignPolicy.shouldClose(
            awaitingFirstRead: true,
            pointerOnPanelDisplay: true
        ))
        XCTAssertFalse(FoldedPanelResignPolicy.shouldClose(
            awaitingFirstRead: true,
            pointerOnPanelDisplay: false
        ))
    }

    func testResignKeyKeepsCrossDisplayPanelsAlive() {
        // Another app taking focus while the pointer is on the external display
        // must not dismiss a shelf that sits on the built-in display.
        XCTAssertFalse(FoldedPanelResignPolicy.shouldClose(
            awaitingFirstRead: false,
            pointerOnPanelDisplay: false
        ))
        // Same display, rows present: an outside click closes as before.
        XCTAssertTrue(FoldedPanelResignPolicy.shouldClose(
            awaitingFirstRead: false,
            pointerOnPanelDisplay: true
        ))
    }

    // MARK: - Read diagnostics events

    func testReadEventNamesAreStable() {
        XCTAssertEqual(FoldedPanelDiagnostics.readStartedEvent, "panel_read_started")
        XCTAssertEqual(FoldedPanelDiagnostics.readFinishedEvent, "panel_read_finished")
    }

    func testReadFinishedEventCarriesOnlyStableCountsAndEnums() {
        let details = FoldedPanelDiagnostics.readDetails(
            verdict: "completeLimited",
            reason: nil,
            scannedApps: 31,
            timedOut: 0,
            failed: 1,
            unreadable: 0,
            hidden: 17,
            offscreen: 0,
            bandCount: 2,
            structurallyComplete: false,
            integrityComplete: false
        )
        XCTAssertEqual(Set(details.keys), Set([
            "verdict", "reason", "scannedApps", "timedOut", "failed", "unreadable",
            "hidden", "offscreen", "bandCount", "structurallyComplete", "integrityComplete",
        ]))
        let forbidden = [
            "appName", "title", "identifier", "bundleID", "x", "y", "width", "height",
            "displayName", "screenName", "message", "menu",
        ]
        for key in forbidden {
            XCTAssertNil(details[key], "read events must not carry \(key)")
        }
        XCTAssertEqual(details["verdict"]?.stringValue, "completeLimited")
        XCTAssertEqual(details["scannedApps"]?.intValue, 31)
        XCTAssertEqual(details["failed"]?.intValue, 1)
        XCTAssertEqual(details["hidden"]?.intValue, 17)
        XCTAssertEqual(details["bandCount"]?.intValue, 2)
        XCTAssertTrue(details["reason"]?.isNull ?? false)
    }

    func testReadNotStartedEventCarriesItsReason() {
        let details = FoldedPanelDiagnostics.readDetails(
            verdict: "notStarted",
            reason: "layoutUnsettled",
            bandCount: 2
        )
        XCTAssertEqual(details["verdict"]?.stringValue, "notStarted")
        XCTAssertEqual(details["reason"]?.stringValue, "layoutUnsettled")
        XCTAssertEqual(details["scannedApps"]?.intValue, 0)
        XCTAssertEqual(details["hidden"]?.intValue, 0)
    }

    // MARK: - Auto-collapse hold

    func testAutoCollapseHoldsForVisiblePanelHandoffAndRead() {
        XCTAssertFalse(FoldedPanelAutoCollapsePolicy.shouldHold(
            panelVisible: false,
            handoffActive: false,
            reading: false
        ))
        XCTAssertTrue(FoldedPanelAutoCollapsePolicy.shouldHold(
            panelVisible: true,
            handoffActive: false,
            reading: false
        ))
        XCTAssertTrue(FoldedPanelAutoCollapsePolicy.shouldHold(
            panelVisible: false,
            handoffActive: true,
            reading: false
        ))
        XCTAssertTrue(FoldedPanelAutoCollapsePolicy.shouldHold(
            panelVisible: false,
            handoffActive: false,
            reading: true
        ))
    }

    // MARK: - Window lifecycle diagnostics

    func testWindowEventFieldSetIsExactAndExcludesSensitiveNames() {
        let details = FoldedPanelDiagnostics.windowDetails(
            trigger: "hover",
            reason: "present",
            displayID: 1,
            sameDisplay: false,
            bandCount: 2,
            collapsed: false,
            panelWidth: 392,
            panelHeight: 162
        )
        XCTAssertEqual(
            Set(details.keys),
            Set([
                "trigger", "reason", "displayID", "sameDisplay", "bandCount", "collapsed",
                "panelWidth", "panelHeight",
            ])
        )
        let forbidden = [
            "stage", "menuBarDisplayID", "screenName", "displayName", "appName",
            "title", "identifier", "x", "y", "width", "height", "panelX", "panelY",
            "menu", "message",
        ]
        for key in forbidden {
            XCTAssertNil(details[key], "window events must not carry \(key)")
        }
        XCTAssertEqual(details["trigger"]?.stringValue, "hover")
        XCTAssertEqual(details["reason"]?.stringValue, "present")
        XCTAssertEqual(details["displayID"]?.intValue, 1)
        XCTAssertEqual(details["sameDisplay"]?.boolValue, false)
        XCTAssertEqual(details["bandCount"]?.intValue, 2)
        XCTAssertEqual(details["collapsed"]?.boolValue, false)
        XCTAssertEqual(details["panelWidth"]?.doubleValue, 392)
        XCTAssertEqual(details["panelHeight"]?.doubleValue, 162)
    }

    func testWindowEventSizeFieldsAreNullWhenUnknown() {
        let details = FoldedPanelDiagnostics.windowDetails(
            trigger: "hover",
            reason: "outside",
            displayID: 1,
            sameDisplay: false,
            bandCount: 2,
            collapsed: false
        )
        XCTAssertTrue(details["panelWidth"]?.isNull ?? false)
        XCTAssertTrue(details["panelHeight"]?.isNull ?? false)
    }

    func testWindowEventNamesAreStable() {
        XCTAssertEqual(FoldedPanelDiagnostics.windowShownEvent, "panel_window_shown")
        XCTAssertEqual(FoldedPanelDiagnostics.windowClosedEvent, "panel_window_closed")
    }

    func testPresentRecordExposesDoctorStageAndCodeWithoutUserContent() {
        let refusal = FoldedPanelPresentRecord(
            stage: .screen,
            outcome: .unavailable,
            code: "noNotchScreen",
            displayID: nil
        )
        let refusalJSON = refusal.json()
        XCTAssertEqual(
            Set((refusalJSON.objectValue ?? [:]).keys),
            Set(["stage", "outcome", "code", "displayID", "panelWidth", "panelHeight"])
        )
        XCTAssertEqual(refusalJSON["stage"]?.stringValue, "screen")
        XCTAssertEqual(refusalJSON["outcome"]?.stringValue, "unavailable")
        XCTAssertEqual(refusalJSON["code"]?.stringValue, "noNotchScreen")
        XCTAssertTrue(refusalJSON["displayID"]?.isNull ?? false)
        XCTAssertTrue(refusalJSON["panelWidth"]?.isNull ?? false)
        XCTAssertTrue(refusalJSON["panelHeight"]?.isNull ?? false)

        let opened = FoldedPanelPresentRecord(
            stage: .opened,
            outcome: .opened,
            code: nil,
            displayID: 1,
            panelWidth: 392,
            panelHeight: 162
        )
        XCTAssertEqual(opened.json()["stage"]?.stringValue, "opened")
        XCTAssertEqual(opened.json()["displayID"]?.intValue, 1)
        XCTAssertTrue(opened.json()["code"]?.isNull ?? false)
        XCTAssertEqual(opened.json()["panelWidth"]?.doubleValue, 392)
        XCTAssertEqual(opened.json()["panelHeight"]?.doubleValue, 162)
    }

    // MARK: - Screen selection for restored entry points

    func testHoverAndClickScreenSelectionUseArrowBeforePrimary() {
        XCTAssertEqual(
            FoldedPanelScreenSelection.choose(
                trigger: .hover,
                candidates: .init(notchCount: 2, pointerIndex: 1, arrowIndex: 0, primaryIndex: 1)
            ),
            .arrow(0)
        )
        XCTAssertEqual(
            FoldedPanelScreenSelection.choose(
                trigger: .click,
                candidates: .init(notchCount: 2, pointerIndex: 0, arrowIndex: nil, primaryIndex: 1)
            ),
            .primary(1)
        )
        XCTAssertEqual(
            FoldedPanelScreenSelection.choose(
                trigger: .click,
                candidates: .init(notchCount: 1, pointerIndex: nil, arrowIndex: nil, primaryIndex: nil)
            ),
            .unique(0)
        )
    }
}
