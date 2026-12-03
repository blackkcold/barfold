import CoreGraphics
import XCTest
@testable import BarFoldProtocol

final class MenuBarTargetMatcherTests: XCTestCase {
    private func fingerprint(
        bundle: String = "com.example.app",
        x: CGFloat = 900,
        y: CGFloat = 0,
        width: CGFloat = 24,
        height: CGFloat = 24,
        title: String = "",
        detail: String = "",
        identifier: String = ""
    ) -> MenuBarItemFingerprint {
        MenuBarItemFingerprint(
            bundleID: bundle,
            frame: CGRect(x: x, y: y, width: width, height: height),
            title: title,
            detail: detail,
            identifier: identifier
        )
    }

    // MARK: - Unique

    func testExactlyOneCandidateIsUnique() {
        let snapshot = fingerprint(title: "Battery", identifier: "com.example.app.battery")
        let candidates = [
            fingerprint(x: 300),
            fingerprint(title: "Battery", identifier: "com.example.app.battery"),
        ]
        XCTAssertEqual(
            MenuBarTargetMatcher.match(snapshot: snapshot, candidates: candidates),
            .unique(1)
        )
    }

    func testSameBundleIconsAtDifferentXResolveToTheRightOne() {
        let snapshot = fingerprint(x: 1200, identifier: "item-b")
        let candidates = [
            fingerprint(x: 1100, identifier: "item-a"),
            fingerprint(x: 1200, identifier: "item-b"),
            fingerprint(x: 1300, identifier: "item-c"),
        ]
        XCTAssertEqual(
            MenuBarTargetMatcher.match(snapshot: snapshot, candidates: candidates),
            .unique(1)
        )
    }

    // MARK: - Fail closed

    func testNoCandidatesIsNone() {
        XCTAssertEqual(
            MenuBarTargetMatcher.match(snapshot: fingerprint(), candidates: []),
            .none
        )
    }

    func testIndistinguishableCandidatesAreAmbiguous() {
        let snapshot = fingerprint(title: "Sync")
        let candidates = [fingerprint(title: "Sync"), fingerprint(title: "Sync")]
        XCTAssertEqual(
            MenuBarTargetMatcher.match(snapshot: snapshot, candidates: candidates),
            .ambiguous
        )
    }

    func testDifferentBundleIsNotACandidate() {
        let snapshot = fingerprint(bundle: "com.example.one")
        XCTAssertEqual(
            MenuBarTargetMatcher.match(
                snapshot: snapshot,
                candidates: [fingerprint(bundle: "com.example.two")]
            ),
            .none
        )
    }

    // MARK: - Text evidence

    func testMismatchedTitleRejectsCandidate() {
        let snapshot = fingerprint(title: "Battery")
        XCTAssertEqual(
            MenuBarTargetMatcher.match(
                snapshot: snapshot,
                candidates: [fingerprint(title: "Wi-Fi")]
            ),
            .none
        )
    }

    func testEmptyTitleOnEitherSideAddsNoConstraint() {
        let noTitle = fingerprint(title: "")
        let withTitle = fingerprint(title: "Battery")
        XCTAssertEqual(
            MenuBarTargetMatcher.match(snapshot: noTitle, candidates: [withTitle]),
            .unique(0)
        )
        XCTAssertEqual(
            MenuBarTargetMatcher.match(snapshot: withTitle, candidates: [noTitle]),
            .unique(0)
        )
    }

    func testMismatchedIdentifierRejectsCandidate() {
        let snapshot = fingerprint(identifier: "com.example.app.one")
        XCTAssertEqual(
            MenuBarTargetMatcher.match(
                snapshot: snapshot,
                candidates: [fingerprint(identifier: "com.example.app.two")]
            ),
            .none
        )
    }

    func testEmptyIdentifierOnEitherSideAddsNoConstraint() {
        let noID = fingerprint(identifier: "")
        let withID = fingerprint(identifier: "com.example.app.one")
        XCTAssertEqual(
            MenuBarTargetMatcher.match(snapshot: noID, candidates: [withID]),
            .unique(0)
        )
        XCTAssertEqual(
            MenuBarTargetMatcher.match(snapshot: withID, candidates: [noID]),
            .unique(0)
        )
    }

    func testMismatchedDetailRejectsCandidate() {
        let snapshot = fingerprint(detail: "Syncing")
        XCTAssertEqual(
            MenuBarTargetMatcher.match(
                snapshot: snapshot,
                candidates: [fingerprint(detail: "Paused")]
            ),
            .none
        )
    }

    func testWhitespaceOnlyDifferenceIsIgnored() {
        let snapshot = fingerprint(title: "  Battery\n")
        XCTAssertEqual(
            MenuBarTargetMatcher.match(
                snapshot: snapshot,
                candidates: [fingerprint(title: "Battery ")]
            ),
            .unique(0)
        )
    }

    // MARK: - Geometry and tolerance

    func testToleranceBoundaryIsInclusive() {
        let snapshot = fingerprint(x: 900)
        XCTAssertEqual(
            MenuBarTargetMatcher.match(
                snapshot: snapshot,
                candidates: [fingerprint(x: 902)],
                tolerance: 2
            ),
            .unique(0)
        )
        XCTAssertEqual(
            MenuBarTargetMatcher.match(
                snapshot: snapshot,
                candidates: [fingerprint(x: 903)],
                tolerance: 2
            ),
            .none
        )
    }

    func testYAndWidthAlsoUseTolerance() {
        let snapshot = fingerprint(x: 900, y: 0, width: 24)
        XCTAssertEqual(
            MenuBarTargetMatcher.match(
                snapshot: snapshot,
                candidates: [fingerprint(x: 900, y: 2, width: 26)]
            ),
            .unique(0)
        )
        XCTAssertEqual(
            MenuBarTargetMatcher.match(
                snapshot: snapshot,
                candidates: [fingerprint(x: 900, y: 3, width: 24)]
            ),
            .none
        )
        XCTAssertEqual(
            MenuBarTargetMatcher.match(
                snapshot: snapshot,
                candidates: [fingerprint(x: 900, y: 0, width: 27)]
            ),
            .none
        )
    }

    func testHeightIsComparedOnlyWhenBothSidesArePositive() {
        let snapshot = fingerprint(height: 24)
        XCTAssertEqual(
            MenuBarTargetMatcher.match(
                snapshot: snapshot,
                candidates: [fingerprint(height: 0)]
            ),
            .unique(0)
        )
        XCTAssertEqual(
            MenuBarTargetMatcher.match(
                snapshot: snapshot,
                candidates: [fingerprint(height: 30)]
            ),
            .none
        )
    }
}
