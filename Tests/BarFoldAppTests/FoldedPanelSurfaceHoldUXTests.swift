import BarFoldProtocol
import XCTest
@testable import BarFold

/// The hold needs visible exits and visible risk: the restore label names the
/// risk in the body (not only a tooltip) and doctor reports the pending state
/// with the entries that clear it.
final class FoldedPanelSurfaceHoldUXTests: XCTestCase {
    func testRestoreFoldWarningIsVisibleInBody() {
        XCTAssertEqual(
            FoldedPanelRestoreFoldEntry.label(holdPending: false),
            L10n.t("恢复折叠", "Restore folding")
        )
        let riskyLabel = FoldedPanelRestoreFoldEntry.label(holdPending: true)
        XCTAssertEqual(
            riskyLabel,
            L10n.t("确认已关闭，恢复折叠", "Confirm closed, restore folding")
        )
        // The visible button label itself (not the tooltip) must carry the
        // confirmation, in both languages.
        XCTAssertTrue(riskyLabel.contains(L10n.t("确认", "Confirm")))
    }

    func testDoctorReportsSurfaceHoldPending() throws {
        let panel = JSONValue.object([
            "enabled": .bool(true),
            "surfaceHold": .string("pendingUnproven"),
        ])
        let detail = try XCTUnwrap(FoldedPanelDoctorSummary.surfaceHoldDetail(panel))
        XCTAssertTrue(detail.contains("surfaceHold=pendingUnproven"))
        // The next step names every entry that can clear the hold.
        XCTAssertTrue(detail.contains("shelf footer"))
        XCTAssertTrue(detail.contains("arrow menu"))
        XCTAssertTrue(detail.contains("folding"))

        XCTAssertNil(FoldedPanelDoctorSummary.surfaceHoldDetail(.object([
            "surfaceHold": .string("none"),
        ])))
        XCTAssertNil(FoldedPanelDoctorSummary.surfaceHoldDetail(.object([:])))
    }
}
