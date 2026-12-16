import AppKit
import BarFoldProtocol
import XCTest
@testable import BarFold

/// The panel-local monitor may only turn a complete right-click or
/// Control-click on one enabled tile into one context-menu request. Ordinary
/// left clicks, the footer and other windows must keep their normal behaviour.
@MainActor
final class FoldedPanelInputRoutingTests: XCTestCase {
    func testRightClickRoutesShowMenuOnlyOnce() {
        var router = FoldedPanelInputRouter()
        let hit = enabledHit()

        XCTAssertEqual(
            router.handle(event(.rightDown), hit: hit),
            .consume
        )
        XCTAssertEqual(
            router.handle(event(.rightUp), hit: hit),
            .showMenu(itemID: "icon-a", origin: .tilePhysicalRightClick)
        )
        // A duplicate up after the gesture completed must not send again.
        XCTAssertEqual(
            router.handle(event(.rightUp), hit: hit),
            .passThrough
        )
    }

    func testModifiedRightButtonCannotArmPhysicalRelay() {
        var router = FoldedPanelInputRouter()
        let hit = enabledHit()
        _ = router.handle(event(.rightDown, control: true), hit: hit)
        XCTAssertNil(router.pendingRightClickItemID)
        XCTAssertEqual(router.handle(event(.rightUp), hit: hit), .passThrough)
        XCTAssertEqual(router.handle(event(.rightDown), hit: hit), .consume)
        XCTAssertEqual(router.handle(event(.rightUp, control: true), hit: hit), .consume)
        XCTAssertNil(router.pendingRightClickItemID)
        var invalid = event(.rightDown)
        invalid.physicalRightNumber = nil
        XCTAssertEqual(router.handle(invalid, hit: hit), .passThrough)
        XCTAssertNil(router.pendingRightClickItemID)
        XCTAssertEqual(router.handle(event(.rightDown), hit: hit), .consume)
        var different = event(.rightUp)
        different.physicalRightNumber = 22
        XCTAssertEqual(router.handle(different, hit: hit), .consume)
        XCTAssertNil(router.pendingRightClickItemID)
    }

    func testControlClickConsumesBothEventsAndNeverPresses() {
        var router = FoldedPanelInputRouter()
        let hit = enabledHit()

        XCTAssertEqual(
            router.handle(event(.leftDown, control: true), hit: hit),
            .consume
        )
        // The matched up is recognized without Control still being held.
        XCTAssertEqual(
            router.handle(event(.leftUp, control: false), hit: hit),
            .showMenu(itemID: "icon-a", origin: .tileControlClick)
        )
        // The router has no press decision at all; the following plain click
        // still passes through to the Button.
        XCTAssertEqual(
            router.handle(event(.leftDown, control: false), hit: hit),
            .passThrough
        )
        XCTAssertEqual(
            router.handle(event(.leftUp, control: false), hit: hit),
            .passThrough
        )
    }

    func testDragOutAndDisabledTileDoNotDispatch() {
        var router = FoldedPanelInputRouter()

        XCTAssertEqual(
            router.handle(event(.rightDown), hit: enabledHit()),
            .consume
        )
        var otherTile = enabledHit()
        otherTile.itemID = "icon-b"
        XCTAssertEqual(
            router.handle(event(.rightUp), hit: otherTile),
            .consume
        )

        var disabled = enabledHit()
        disabled.itemEnabled = false
        XCTAssertEqual(
            router.handle(event(.rightDown), hit: disabled),
            .passThrough
        )
        XCTAssertEqual(
            router.handle(event(.rightUp), hit: disabled),
            .passThrough
        )

        var busy = enabledHit()
        busy.busy = true
        XCTAssertEqual(
            router.handle(event(.rightDown), hit: busy),
            .passThrough
        )
    }

    func testOtherWindowFooterAndOrdinaryLeftClickPassThrough() {
        var router = FoldedPanelInputRouter()

        var otherWindow = event(.rightDown)
        otherWindow.windowNumber = 99
        XCTAssertEqual(
            router.handle(otherWindow, hit: enabledHit()),
            .passThrough
        )

        var footerHit = enabledHit()
        footerHit.itemID = nil
        footerHit.itemEnabled = false
        XCTAssertEqual(
            router.handle(event(.rightDown), hit: footerHit),
            .passThrough
        )
        XCTAssertEqual(
            router.handle(event(.leftDown, control: true), hit: footerHit),
            .passThrough
        )

        XCTAssertEqual(
            router.handle(event(.leftDown, control: false), hit: enabledHit()),
            .passThrough
        )
        XCTAssertEqual(
            router.handle(event(.leftUp, control: false), hit: enabledHit()),
            .passThrough
        )

        var hidden = enabledHit()
        hidden.panelVisible = false
        XCTAssertEqual(
            router.handle(event(.rightDown), hit: hidden),
            .passThrough
        )
    }

    func testShiftF10AndAccessibilityActionUseShowMenu() {
        XCTAssertTrue(FoldedPanelInteractionRoute.isShowMenuShortcut(
            character: FoldedPanelInteractionRoute.showMenuKey.character,
            modifiers: .shift
        ))
        XCTAssertFalse(FoldedPanelInteractionRoute.isShowMenuShortcut(
            character: FoldedPanelInteractionRoute.showMenuKey.character,
            modifiers: []
        ))
        XCTAssertFalse(FoldedPanelInteractionRoute.isShowMenuShortcut(
            character: "q",
            modifiers: .shift
        ))
        XCTAssertEqual(FoldedPanelInteractionRoute.showMenuIntent, .showMenu)
        XCTAssertFalse(FoldedPanelInteractionRoute.showMenuAccessibilityName.isEmpty)

        var router = FoldedPanelInputRouter()
        XCTAssertEqual(
            router.handle(event(.rightDown), hit: enabledHit()),
            .consume
        )
        XCTAssertEqual(
            router.handle(event(.rightUp), hit: enabledHit()),
            .showMenu(itemID: "icon-a", origin: .tilePhysicalRightClick)
        )
    }

    /// U+F70D is NSF10FunctionKey. The character is built here from the real
    /// key, never from the implementation's own constant: a shared wrong
    /// literal would otherwise make both sides agree on the wrong key.
    func testShiftF10UsesRealF10KeyEquivalent() {
        let realF10 = Character("\u{F70D}")
        XCTAssertTrue(FoldedPanelInteractionRoute.isShowMenuShortcut(
            character: realF10,
            modifiers: .shift
        ))
        XCTAssertFalse(FoldedPanelInteractionRoute.isShowMenuShortcut(
            character: realF10,
            modifiers: []
        ))
        XCTAssertEqual(FoldedPanelInteractionRoute.showMenuKey.character, realF10)
    }

    /// U+F709 is NSF6FunctionKey (F6). Shift-F6 must not be treated as the
    /// context-menu shortcut, and it must not dispatch a show-menu request.
    func testShiftF6DoesNotOpenContextMenu() {
        let realF6 = Character("\u{F709}")
        XCTAssertFalse(FoldedPanelInteractionRoute.isShowMenuShortcut(
            character: realF6,
            modifiers: .shift
        ))
    }

    func testMonitorRemovedWhenPanelDismisses() {
        _ = NSApplication.shared
        let controller = FoldedPanelController()
        controller.context = { nil }

        XCTAssertNil(controller.present(
            geometry: panelTestGeometry(),
            context: panelTestRequest()
        ))
        XCTAssertTrue(controller.isInputMonitorInstalled)

        controller.close(reason: "test")
        XCTAssertFalse(controller.isInputMonitorInstalled)
    }

    private func event(
        _ kind: FoldedPanelInputEventKind,
        control: Bool = false
    ) -> FoldedPanelInputEvent {
        FoldedPanelInputEvent(
            kind: kind,
            windowNumber: 1,
            controlPressed: control,
            physicalRightNumber: 11
        )
    }

    private func enabledHit() -> FoldedPanelInputHit {
        FoldedPanelInputHit(
            windowNumber: 1,
            panelVisible: true,
            busy: false,
            itemID: "icon-a",
            itemEnabled: true
        )
    }
}
