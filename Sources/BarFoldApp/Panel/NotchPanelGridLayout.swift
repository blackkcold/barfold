import CoreGraphics
import Foundation

/// Pure geometry for the compact hidden-icon grid.
///
/// The panel is meant to feel like an extension of the menu bar: small cells,
/// no scrolling and no paging. This type only does arithmetic on the item count
/// and the available content size. It never reads AX, screens or windows, so it
/// stays easy to reason about and cannot move a real icon.
struct NotchPanelGridLayout: Equatable {
    struct Result: Equatable {
        var columns: Int
        var rows: Int
        var cellSize: CGSize
        var iconSize: CGFloat
        var spacing: CGFloat
        var padding: CGFloat
        var footerHeight: CGFloat
        var infoHeight: CGFloat
        var panelSize: CGSize
        var capacity: Int
        var hiddenCount: Int
    }

    /// About 34pt is the smallest comfortable click target that still reads as
    /// menu-bar density rather than a card grid.
    static let cell = CGSize(width: 34, height: 34)
    static let iconSize: CGFloat = 20
    static let spacing: CGFloat = 4
    static let padding: CGFloat = 8
    static let footerHeight: CGFloat = 18
    static let infoLineHeight: CGFloat = 14
    /// The capability notice may wrap to two lines on a narrow panel instead of
    /// being truncated, so the reason stays readable.
    static let infoStatusHeight: CGFloat = 28
    static let infoHeight: CGFloat = infoLineHeight * 2 + infoStatusHeight
    static let maxWidth: CGFloat = 640
    /// Keeps the panel a compact menu-like block instead of one very wide strip.
    static let maxColumns: Int = 10
    /// Four rows (up to 40 icons at 10 columns) is the most a shelf may show
    /// before it stops growing and reports the rest as "not shown". Without
    /// this cap the row count was derived from the whole screen height and a
    /// large hidden list could produce a strip hundreds of points tall.
    static let maxRows: Int = 4
    /// Independent ceiling even if a future cell/metric change raises maxRows.
    static let maxPanelHeight: CGFloat = 420
    /// Extra clearance above the 12pt edge inset so the panel never reads as
    /// touching the bottom of the display.
    static let bottomSlack: CGFloat = 24
    static let minimumPanelWidth: CGFloat = 160
    /// Extra room for the "not enough space" explanation when no cell fits.
    static let shortageMessageHeight: CGFloat = 58

    /// Compact heights for states that have no icon grid. They replace the old
    /// universal 190pt fallback: the loading strip is just the status block,
    /// and states with a message/action keep room for two wrapped lines and a
    /// button without matching the height of a four-row grid.
    enum StatusKind: Equatable {
        case loading
        case message
        case needsSnapshot
        case permission
    }

    static let statusWidth: CGFloat = 360
    static let statusLoadingHeight: CGFloat = 76
    static let statusMessageHeight: CGFloat = 148

    static func statusSize(for kind: StatusKind) -> CGSize {
        let height: CGFloat
        switch kind {
        case .loading:
            height = statusLoadingHeight
        case .message, .needsSnapshot, .permission:
            height = statusMessageHeight
        }
        return CGSize(width: statusWidth, height: height)
    }

    /// The tallest the panel may become: the explicit compact ceiling, and at
    /// least `bottomSlack` shorter than the space the screen offers.
    private static func heightBudget(_ available: CGSize) -> CGFloat {
        max(0, min(maxPanelHeight, available.height - bottomSlack))
    }

    static func make(itemCount: Int, available: CGSize) -> Result {
        let width = min(maxWidth, max(0, available.width))
        let contentWidth = max(0, width - padding * 2)
        let widthColumns = contentWidth >= cell.width
            ? Int((contentWidth + spacing) / (cell.width + spacing))
            : 0
        let columns = min(maxColumns, widthColumns)

        let chrome = padding * 2 + infoHeight + footerHeight
        let budget = heightBudget(available)
        let contentHeight = max(0, budget - chrome)
        let availableRows = contentHeight >= cell.height
            ? Int((contentHeight + spacing) / (cell.height + spacing))
            : 0
        let rows = min(maxRows, availableRows)

        let capacity = max(0, columns * rows)
        let count = max(0, itemCount)

        if count == 0 {
            return Result(
                columns: columns,
                rows: 0,
                cellSize: cell,
                iconSize: iconSize,
                spacing: spacing,
                padding: padding,
                footerHeight: footerHeight,
                infoHeight: infoHeight,
                panelSize: CGSize(
                    width: min(width, minimumPanelWidth),
                    height: min(budget, chrome)
                ),
                capacity: 0,
                hiddenCount: 0
            )
        }

        let visibleColumns: Int
        let visibleRows: Int
        let hiddenCount: Int

        if capacity > 0 && count <= capacity {
            visibleColumns = min(columns, count)
            visibleRows = Int(ceil(Double(count) / Double(columns)))
            hiddenCount = 0
        } else {
            visibleColumns = columns
            // With zero columns there is no grid to show; the view renders the
            // explicit "not enough space" notice instead. Keeping `rows` here
            // would add a phantom grid height below that notice.
            visibleRows = capacity == 0 ? 0 : rows
            hiddenCount = count - capacity
        }

        let gridWidth: CGFloat = visibleColumns > 0
            ? CGFloat(visibleColumns) * cell.width + CGFloat(visibleColumns - 1) * spacing
            : 0
        let gridHeight: CGFloat = visibleRows > 0
            ? CGFloat(visibleRows) * cell.height + CGFloat(visibleRows - 1) * spacing
            : 0

        let desiredWidth = padding * 2 + gridWidth
        let shortageExtra = capacity == 0 ? shortageMessageHeight : 0
        let desiredHeight = chrome + gridHeight + shortageExtra

        return Result(
            columns: visibleColumns,
            rows: visibleRows,
            cellSize: cell,
            iconSize: iconSize,
            spacing: spacing,
            padding: padding,
            footerHeight: footerHeight,
            infoHeight: infoHeight,
            panelSize: CGSize(
                width: min(width, max(minimumPanelWidth, desiredWidth)),
                height: min(budget, desiredHeight)
            ),
            capacity: capacity,
            hiddenCount: hiddenCount
        )
    }
}
