import BarFoldProtocol
import XCTest
@testable import BarFold

/// Doctor must retain the last read result after the panel closes, without
/// leaking app names, titles, identifiers or coordinates.
final class FoldedPanelDoctorSummaryTests: XCTestCase {
    func testSummaryContainsOnlyStableVerdictAndCounts() {
        let load = JSONValue.object([
            "verdict": .string("completeLimited"),
            "hiddenItems": .number(18),
            "scannedApps": .number(62),
            "timedOutApps": .number(0),
            "failedApps": .number(0),
            "unreadableItems": .number(46),
            // These must never appear in the doctor detail.
            "appName": .string("OneDrive"),
            "title": .string("OneDrive — personal"),
            "identifier": .string("com.microsoft.OneDrive::id:secret"),
            "x": .number(-2961),
            "panelX": .number(100),
        ])

        XCTAssertEqual(
            FoldedPanelDoctorSummary.lastLoadDetail(load),
            "lastLoad=completeLimited hidden=18 scannedApps=62 timedOut=0 failed=0 unreadable=46"
        )
    }

    func testSummaryIsNilWhenNoReadHasHappened() {
        XCTAssertNil(FoldedPanelDoctorSummary.lastLoadDetail(.null))
    }
}
