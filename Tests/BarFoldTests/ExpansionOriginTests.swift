import XCTest
@testable import BarFoldProtocol

/// Auto-collapse may only be armed by a gesture the user made. The shelf reads
/// hidden icons by temporarily folding and expanding the bar; that transaction
/// must not create an arming, otherwise the bar folds again after the panel
/// closes even though the user never expanded it.
final class ExpansionOriginTests: XCTestCase {
    func testPanelTransactionExpansionDoesNotArmAutoCollapse() {
        let action = AutoCollapseArmingPolicy.action(
            collapsed: false,
            origin: .panelTransaction
        )
        XCTAssertEqual(action, .unchanged)
        XCTAssertFalse(AutoCollapseArmingPolicy.arming(action, wasArmed: false))
    }

    func testPanelTransactionPreservesExistingArming() {
        let action = AutoCollapseArmingPolicy.action(
            collapsed: false,
            origin: .panelTransaction
        )
        // A bar the user expanded by hover keeps its arming across the
        // temporary fold/expand the read performs.
        XCTAssertTrue(AutoCollapseArmingPolicy.arming(action, wasArmed: true))
    }

    func testUserInitiatedExpansionStillArms() {
        let action = AutoCollapseArmingPolicy.action(
            collapsed: false,
            origin: .userInitiated
        )
        XCTAssertEqual(action, .arm)
        XCTAssertTrue(AutoCollapseArmingPolicy.arming(action, wasArmed: false))

        // Every user gesture keeps resolving to the same origin.
        for reason in ["click", "hover", "hotkey", "menu", "hover-simulate"] {
            XCTAssertEqual(ExpansionOrigin.resolve(reason: reason), .userInitiated, reason)
        }
    }

    func testNonUserExpansionNeverStartsAnArming() {
        for origin in [ExpansionOrigin.startupRestore, .cli, .settings] {
            let action = AutoCollapseArmingPolicy.action(collapsed: false, origin: origin)
            XCTAssertEqual(action, .unchanged, "\(origin) must not arm")
            XCTAssertTrue(AutoCollapseArmingPolicy.arming(action, wasArmed: true))
            XCTAssertFalse(AutoCollapseArmingPolicy.arming(action, wasArmed: false))
        }
        for reason in ["cli", "items.move", "selftest", "settings", "restore", "sleep"] {
            XCTAssertNotEqual(ExpansionOrigin.resolve(reason: reason), .userInitiated, reason)
        }
        XCTAssertEqual(ExpansionOrigin.resolve(reason: "panel-transaction"), .panelTransaction)
    }

    func testFoldAlwaysDisarms() {
        for origin in [
            ExpansionOrigin.userInitiated, .panelTransaction, .startupRestore, .cli, .settings,
        ] {
            let action = AutoCollapseArmingPolicy.action(collapsed: true, origin: origin)
            XCTAssertEqual(action, .disarm, "\(origin)")
            XCTAssertFalse(AutoCollapseArmingPolicy.arming(action, wasArmed: true))
        }
    }

    /// An unproven native surface outranks every origin. This is the single
    /// decision that fixes "keep expanded" (`panel-keep-expanded` → `.settings`)
    /// and safety ends (lifecycle `.startupRestore` → `.unchanged`): both used
    /// to leave the old arming in place after the panel closed.
    func testUnprovenSurfaceHoldAlwaysDisarms() {
        for origin in [
            ExpansionOrigin.userInitiated, .panelTransaction, .startupRestore, .cli, .settings,
        ] {
            let action = AutoCollapseArmingPolicy.action(
                collapsed: false,
                origin: origin,
                unprovenSurfaceHold: true
            )
            XCTAssertEqual(action, .disarm, "\(origin)")
            XCTAssertFalse(AutoCollapseArmingPolicy.arming(action, wasArmed: true), "\(origin)")
        }
        XCTAssertEqual(ExpansionOrigin.resolve(reason: "panel-keep-expanded"), .settings)
        XCTAssertEqual(
            AutoCollapseArmingPolicy.action(
                collapsed: false,
                origin: .settings,
                unprovenSurfaceHold: true
            ),
            .disarm
        )
    }

    /// The read transaction is the one exception that may restore arming, and
    /// only from its own snapshot. An ordinary fold still disarms.
    func testOrdinaryFoldStillDisarms() {
        for origin in [
            ExpansionOrigin.userInitiated, .panelTransaction, .startupRestore, .cli, .settings,
        ] {
            XCTAssertEqual(
                AutoCollapseArmingPolicy.action(collapsed: true, origin: origin),
                .disarm,
                "\(origin)"
            )
            XCTAssertEqual(
                AutoCollapseArmingPolicy.action(
                    collapsed: true,
                    origin: origin,
                    unprovenSurfaceHold: false
                ),
                .disarm,
                "\(origin)"
            )
        }
    }
}
