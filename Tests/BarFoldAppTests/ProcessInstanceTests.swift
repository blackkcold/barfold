import Foundation
import XCTest
@testable import BarFold

/// Launch-date evidence for cache freshness.
///
/// Agent-style menu bar owners keep `NSRunningApplication.launchDate == nil`
/// for their whole lifetime. A snapshot of one of them must not be declared
/// stale forever; only an observed difference may invalidate it.
final class ProcessInstanceTests: XCTestCase {
    private let base = Date(timeIntervalSince1970: 1_700_000_000)

    func testMissingLaunchDatesOnBothSidesAreSame() {
        XCTAssertEqual(
            MenuBarItemCatalog.launchDateMatch(recorded: nil, current: nil),
            .same
        )
    }

    func testOneSidedMissingLaunchDateStaysUnknown() {
        XCTAssertEqual(
            MenuBarItemCatalog.launchDateMatch(recorded: nil, current: base),
            .unknown
        )
        XCTAssertEqual(
            MenuBarItemCatalog.launchDateMatch(recorded: base, current: nil),
            .unknown
        )
    }

    func testCloseLaunchDatesAreSame() {
        XCTAssertEqual(
            MenuBarItemCatalog.launchDateMatch(
                recorded: base,
                current: base.addingTimeInterval(0.2)
            ),
            .same
        )
    }

    func testDifferentLaunchDatesAreReplaced() {
        XCTAssertEqual(
            MenuBarItemCatalog.launchDateMatch(
                recorded: base,
                current: base.addingTimeInterval(0.6)
            ),
            .exited
        )
    }

    func testConfirmedIdentityUsesLiveProcessStatus() {
        guard let app = NSWorkspace.shared.runningApplications.first(where: {
            $0.bundleIdentifier != nil && $0.launchDate != nil
        }), let bundleID = app.bundleIdentifier, let launchDate = app.launchDate else {
            XCTFail("expected at least one live app with a bundle id and launch date")
            return
        }
        let pid = app.processIdentifier

        XCTAssertTrue(FoldedPanelModel.hasConfirmedIdentity(
            pid: pid,
            bundleID: bundleID,
            launchDate: launchDate
        ))
        XCTAssertFalse(FoldedPanelModel.hasConfirmedIdentity(
            pid: -1,
            bundleID: bundleID,
            launchDate: launchDate
        ))
        // A recorded launch date with no live counterpart is not provable.
        XCTAssertFalse(FoldedPanelModel.hasConfirmedIdentity(
            pid: pid,
            bundleID: bundleID,
            launchDate: nil
        ))
    }
}
