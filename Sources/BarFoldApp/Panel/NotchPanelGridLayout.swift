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
    static let minimumPanelWidth: CGFloat = 160
    /// Extra room for the "not enough space" explanation when no cell fits.
    static let shortageMessageHeight: CGFloat = 58

    static func make(itemCount: Int, available: CGSize) -> Result {
        let width = min(maxWidth, max(0, available.width))
        let contentWidth = max(0, width - padding * 2)
        let widthColumns = contentWidth >= cell.width
            ? Int((contentWidth + spacing) / (cell.width + spacing))
            : 0
        let columns = min(maxColumns, widthColumns)

        let chrome = padding * 2 + infoHeight + footerHeight
        let contentHeight = max(0, available.height - chrome)
        let rows = contentHeight >= cell.height
            ? Int((contentHeight + spacing) / (cell.height + spacing))
            : 0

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
                    height: min(available.height, chrome)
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
            visibleRows = rows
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
                height: min(available.height, desiredHeight)
            ),
            capacity: capacity,
            hiddenCount: hiddenCount
        )
    }
}
