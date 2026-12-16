import BarFoldProtocol
import XCTest
@testable import BarFold

/// Diagnostics names and reasons are compatibility surface. These tests pin
/// their meaning without changing the event names or field shapes.
final class FoldedPanelDiagnosticsTests: XCTestCase {
    func testBudgetEventDoesNotClaimTimeout() {
        XCTAssertEqual(
            FoldedPanelDiagnostics.activationBudgetEvent,
            "panel_activation_timeout"
        )
        XCTAssertEqual(
            FoldedPanelDiagnostics.activationBudgetReason,
            "configuredBudget"
        )
        let reason = FoldedPanelDiagnostics.activationBudgetReason.lowercased()
        XCTAssertFalse(reason.contains("timeout"))
        XCTAssertFalse(reason.contains("failed"))
        XCTAssertFalse(reason.contains("0.7"))
    }

    func testRefusalAndHandoffEndAreDistinctLifecycleEvents() {
        XCTAssertEqual(
            FoldedPanelDiagnostics.activationRefusedEvent,
            "panel_activation_refused"
        )
        XCTAssertEqual(
            FoldedPanelDiagnostics.activationEndEvent,
            "panel_activation_end"
        )
        XCTAssertNotEqual(
            FoldedPanelDiagnostics.activationRefusedEvent,
            FoldedPanelDiagnostics.activationEndEvent
        )
        XCTAssertNotEqual(
            FoldedPanelDiagnostics.attemptEvent,
            FoldedPanelDiagnostics.unavailableEvent
        )
        XCTAssertEqual(
            FoldedPanelDiagnostics.attemptEvent,
            "panel_attempt"
        )
        XCTAssertEqual(
            FoldedPanelDiagnostics.unavailableEvent,
            "panel_unavailable"
        )
    }
}
