import CoreGraphics
import Foundation

/// One display's menu bar band, in global AX coordinates (top-left origin).
///
/// The shelf display and the band that owns the fold separator are allowed to
/// be different displays. Icons are assigned to bands by their own AX frame;
/// they are never filtered by whether they fit inside the shelf's display.
public struct MenuBarBand: Sendable, Equatable {
    public var displayID: UInt32
    /// User-facing display name. Never written to diagnostics.
    public var displayName: String
    /// Full display rectangle in global AX coordinates.
    public var displayRect: Rect
    /// The menu bar band rectangle in global AX coordinates.
    public var bandRect: Rect
    /// The notch rectangle in global AX coordinates, when this display has one.
    public var notchRect: Rect?

    public init(
        displayID: UInt32,
        displayName: String,
        displayRect: Rect,
        bandRect: Rect,
        notchRect: Rect?
    ) {
        self.displayID = displayID
        self.displayName = displayName
        self.displayRect = displayRect
        self.bandRect = bandRect
        self.notchRect = notchRect
    }

    /// Whether an AX frame is fully inside this band, allowing the same small
    /// tolerance the rest of the menu bar code uses for AppKit/AX rounding.
    public func contains(_ frame: CGRect, tolerance: CGFloat = 2) -> Bool {
        frame.minX >= CGFloat(bandRect.minX) - tolerance
            && frame.maxX <= CGFloat(bandRect.maxX) + tolerance
            && frame.minY >= CGFloat(bandRect.minY) - tolerance
            && frame.maxY <= CGFloat(bandRect.maxY) + tolerance
    }

    /// Whether a frame truly overlaps this display's notch cutout.
    ///
    /// A band without a notch can never cover anything. Edge contact is not an
    /// intersection: a frame whose `maxX` equals the notch's `minX` is still
    /// fully outside. The display layer and the action gate must share this one
    /// rule, or one will offer a row the other refuses.
    public func intersectsNotch(_ frame: CGRect) -> Bool {
        guard let notchRect else { return false }
        let notch = CGRect(
            x: CGFloat(notchRect.x),
            y: CGFloat(notchRect.y),
            width: CGFloat(notchRect.width),
            height: CGFloat(notchRect.height)
        )
        return frame.maxX > notch.minX && frame.minX < notch.maxX
            && frame.maxY > notch.minY && frame.minY < notch.maxY
    }
}

public enum MenuBarBandLocator {
    /// Assigns one AX frame to the menu bar band it belongs to.
    ///
    /// Vertical position is the primary signal because the notch and external
    /// bars can be at different heights. Horizontal position breaks ties when
    /// displays sit side by side at the same height. A frame that is not near a
    /// band (for example, content on the desktop) returns nil and fails closed.
    public static func locate(
        _ frame: CGRect,
        among bands: [MenuBarBand],
        tolerance: CGFloat = 2
    ) -> MenuBarBand? {
        guard !bands.isEmpty,
              frame.width > 0, frame.height > 0,
              [frame.minX, frame.minY, frame.width, frame.height].allSatisfy(\.isFinite)
        else { return nil }

        let midX = frame.midX
        let midY = frame.midY

        func verticalGap(_ band: MenuBarBand) -> CGFloat {
            let minY = CGFloat(band.bandRect.minY)
            let maxY = CGFloat(band.bandRect.maxY)
            if midY >= minY - tolerance, midY <= maxY + tolerance { return 0 }
            return min(abs(midY - minY), abs(midY - maxY))
        }

        func horizontalGap(_ band: MenuBarBand) -> CGFloat {
            let minX = CGFloat(band.displayRect.minX)
            let maxX = CGFloat(band.displayRect.maxX)
            if midX >= minX - tolerance, midX <= maxX + tolerance { return 0 }
            return min(abs(midX - minX), abs(midX - maxX))
        }

        let viable = bands.filter { band in
            let minY = CGFloat(band.bandRect.minY)
            let maxY = CGFloat(band.bandRect.maxY)
            // A real menu bar item overlaps the band. A frame in the content
            // area just below the bar must not be mistaken for a bar item.
            let overlaps = frame.maxY >= minY - tolerance && frame.minY <= maxY + tolerance
            return overlaps && verticalGap(band) <= CGFloat(band.bandRect.height) + tolerance
        }
        guard !viable.isEmpty else { return nil }

        return viable.min { lhs, rhs in
            let left = (verticalGap(lhs), horizontalGap(lhs))
            let right = (verticalGap(rhs), horizontalGap(rhs))
            if left != right { return left < right }
            return lhs.displayID < rhs.displayID
        }
    }

    /// Assigns a separator to the band that owns its **right edge**, the hidden
    /// group's boundary.
    ///
    /// A collapsed separator is several thousand points wide and its midpoint
    /// can sit on another display. The boundary is the edge next to the arrow,
    /// so that is the only stable horizontal signal. `FoldedPanelClassification`
    /// already classifies hidden items by the boundary for the same reason.
    public static func locateBoundary(
        _ separator: CGRect,
        among bands: [MenuBarBand],
        tolerance: CGFloat = 2
    ) -> MenuBarBand? {
        guard separator.width > 0, separator.height > 0,
              [separator.minX, separator.minY, separator.width, separator.height]
                  .allSatisfy(\.isFinite)
        else { return nil }
        // A one-point probe just inside the right edge keeps the same vertical
        // matching rules as an item frame.
        let probe = CGRect(
            x: separator.maxX - 1,
            y: separator.midY - 0.5,
            width: 1,
            height: 1
        )
        return locate(probe, among: bands, tolerance: tolerance)
    }
}

/// Projects a folded (parked) frame back to the layout the user sees when the
/// separator expands.
///
/// While folded, every item left of the separator is shifted left by the
/// separator's extra window width; its gap to the separator's left edge stays
/// constant. The expanded separator's right edge is anchored next to the arrow,
/// so adding the extra width back recovers the item's expanded position. The
/// notch decision must use that position, not the parked one, or a covered row
/// looks available in the panel and is refused only at activation time.
public enum FoldedPanelExpandedGeometry {
    public static func expandedFrame(
        folded frame: CGRect,
        separator: CGRect?,
        collapsed: Bool,
        expandedSeparatorWidth: CGFloat = CGFloat(MenuBarGeometry.expandedSeparatorWindowWidth)
    ) -> CGRect {
        guard collapsed,
              let separator,
              separator.width > 0,
              separator.width > expandedSeparatorWidth,
              [frame.minX, frame.maxX, separator.width].allSatisfy(\.isFinite)
        else { return frame }
        return frame.offsetBy(
            dx: separator.width - expandedSeparatorWidth,
            dy: 0
        )
    }

    public static func band(
        folded frame: CGRect,
        separator: CGRect?,
        collapsed: Bool,
        bands: [MenuBarBand]
    ) -> MenuBarBand? {
        MenuBarBandLocator.locate(
            expandedFrame(folded: frame, separator: separator, collapsed: collapsed),
            among: bands
        )
    }

    public static func isUnderNotch(
        folded frame: CGRect,
        separator: CGRect?,
        collapsed: Bool,
        bands: [MenuBarBand]
    ) -> Bool {
        let expanded = expandedFrame(
            folded: frame,
            separator: separator,
            collapsed: collapsed
        )
        return MenuBarBandLocator.locate(expanded, among: bands)?
            .intersectsNotch(expanded) ?? false
    }
}

public enum HiddenBoundaryFailure: String, Sendable, Equatable {
    case collapsed
    case noSeparator
    case widthOutOfRange
    case notLeftOfArrow
    case separatorBandUnassigned
    case arrowBandUnassigned
    case differentBands
}

/// The hidden-group boundary is the separator itself, and it must be validated
/// against the menu bar band it actually belongs to. The shelf's display band
/// is deliberately not involved: the separator can live in another display's
/// bar while the shelf sits under the notch.
public enum HiddenBoundaryPolicy {
    public static func failure(
        separator: CGRect?,
        arrow: CGRect,
        bands: [MenuBarBand],
        collapsed: Bool,
        maximumExpandedWidth: CGFloat = 24
    ) -> HiddenBoundaryFailure? {
        guard !collapsed else { return .collapsed }
        guard let separator else { return .noSeparator }
        guard separator.width > 0,
              separator.width <= maximumExpandedWidth,
              [separator.minX, separator.minY, separator.width, separator.height].allSatisfy(\.isFinite)
        else { return .widthOutOfRange }
        guard separator.maxX <= arrow.minX + 1 else { return .notLeftOfArrow }
        guard let separatorBand = MenuBarBandLocator.locateBoundary(separator, among: bands) else {
            return .separatorBandUnassigned
        }
        guard let arrowBand = MenuBarBandLocator.locate(arrow, among: bands) else {
            return .arrowBandUnassigned
        }
        guard separatorBand.displayID == arrowBand.displayID else {
            return .differentBands
        }
        return nil
    }

    public static func boundary(
        separator: CGRect?,
        arrow: CGRect,
        bands: [MenuBarBand],
        collapsed: Bool,
        maximumExpandedWidth: CGFloat = 24
    ) -> CGRect? {
        guard failure(
            separator: separator,
            arrow: arrow,
            bands: bands,
            collapsed: collapsed,
            maximumExpandedWidth: maximumExpandedWidth
        ) == nil, let separator else { return nil }
        return separator
    }
}

/// Whether one folded-panel row may be acted on.
///
/// A folded bar never exposes a directly clickable item: every actionable row
/// takes the bounded temporary-expansion path. A row with no band assignment or
/// a duplicate identity is read-only.
///
/// A folded snapshot's row whose only known disqualifier is the *predicted*
/// notch is special: the prediction comes from the folded scan, while the
/// action path re-reads the expanded frame. That row may enter the
/// temporary-expansion and live-verification path from one complete physical
/// right-click, but it is never directly clickable. The live check can still
/// refuse it as `.underNotch`; this flag does not assert visibility.
///
/// The current panel's `collapsed` state is not a measurement: presenting an
/// old folded snapshot after a hover expansion must not turn the prediction
/// into a live occlusion claim.
public struct FoldedPanelItemAccess: Sendable, Equatable {
    public let canOpenDirectly: Bool
    public let opensAfterExpansion: Bool
    /// Predicted notch only. The live check still decides.
    public let canVerifyWithPhysicalRightClick: Bool

    public init(
        isDuplicate: Bool,
        isUnderNotch: Bool,
        hasBand: Bool,
        hasIdentity: Bool = true,
        folded: Bool
    ) {
        let eligible = hasBand && hasIdentity && !isDuplicate && !isUnderNotch
        canOpenDirectly = eligible && !folded
        opensAfterExpansion = eligible && folded
        canVerifyWithPhysicalRightClick =
            hasBand && hasIdentity && !isDuplicate && isUnderNotch
    }
}

public enum FoldedPanelTargetCheck: Sendable, Equatable {
    case reachable
    case invalidGeometry
    case targetUnassigned
    case separatorUnassigned
    case differentBand(targetDisplayID: UInt32, separatorDisplayID: UInt32)
    case outsideBand
    case underNotch
}

/// Re-checks a target with its real-time AX frame. The target and the
/// separator must belong to the same menu bar band; otherwise no action is
/// sent. The shelf display is irrelevant here.
public enum FoldedPanelTargetPolicy {
    public static func check(
        target: CGRect,
        separator: CGRect,
        bands: [MenuBarBand],
        tolerance: CGFloat = 2
    ) -> FoldedPanelTargetCheck {
        guard [target.minX, target.minY, target.width, target.height].allSatisfy(\.isFinite),
              target.width > 2, target.height > 2
        else { return .invalidGeometry }

        guard let targetBand = MenuBarBandLocator.locate(target, among: bands, tolerance: tolerance) else {
            return .targetUnassigned
        }
        guard let separatorBand = MenuBarBandLocator.locateBoundary(
            separator,
            among: bands,
            tolerance: tolerance
        ) else {
            return .separatorUnassigned
        }
        guard targetBand.displayID == separatorBand.displayID else {
            return .differentBand(
                targetDisplayID: targetBand.displayID,
                separatorDisplayID: separatorBand.displayID
            )
        }
        guard targetBand.contains(target, tolerance: tolerance) else {
            return .outsideBand
        }
        if targetBand.intersectsNotch(target) { return .underNotch }
        return .reachable
    }
}
