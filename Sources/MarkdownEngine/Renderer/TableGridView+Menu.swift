//
//  TableGridView+Menu.swift
//  MarkdownEngine
//
//  Fork: a live table's menu items, which the embedder draws (`RightClickMenuRequest`), and the row and column
//  bands they ring. On the Mac a grip's right-click sends them; on iOS the cell with the keyboard gives its row's,
//  its column's and the table's as `TableOptions`, through `SlashCommandProxy/tableOptions`.
//

#if canImport(AppKit)
import AppKit
#else
import UIKit
#endif
import MarkdownEngineSyntax

extension TableGridView {

    var border: CGFloat { MarkdownStyler.TableLayout.borderWidth }

    var rowEnds: [CGFloat] {
        layout.rowContentHeights.indices.map { layout.rowTop[$0] + layout.rowContentHeights[$0] + 2 * MarkdownStyler.TableLayout.cellVPadding }
    }

    var columnEnds: [CGFloat] {
        layout.columnWidths.indices.map { layout.columnLeft[$0] + layout.columnWidths[$0] + 2 * MarkdownStyler.TableLayout.cellHPadding }
    }

    /// The row's or column's rect, borders included, in this view's coordinates.
    func bandRect(_ handle: TableHandle) -> CGRect? {
        switch handle {
        case .row(let r):
            guard r < layout.rowContentHeights.count else { return nil }
            return CGRect(x: Self.gutter, y: Self.topMargin + layout.rowTop[r] - border, width: layout.size.width,
                          height: rowEnds[r] - layout.rowTop[r] + 2 * border)
        case .column(let c):
            guard c < layout.columnWidths.count else { return nil }
            return CGRect(x: Self.gutter + layout.columnLeft[c] - border, y: Self.topMargin,
                          width: columnEnds[c] - layout.columnLeft[c] + 2 * border, height: layout.size.height)
        }
    }

    // MARK: - Items

    /// A menu action that finds the grid again (it may have been rebuilt while the menu was open) and does nothing
    /// once the table has changed.
    private func action(_ body: @escaping @MainActor (TableGridView) -> Void) -> @MainActor () -> Void {
        let (ordinal, opened) = (ordinal, table)
        return { [weak host] in
            guard let grid = host?.tableGrid(ordinal: ordinal) else { return }
            if grid.table == opened { body(grid) }
        }
    }

    func rowMenuItems(_ r: Int) -> [RightClickMenuItem] {
        [
            RightClickMenuItem("Insert above", symbolName: "arrow.up.to.line", action: action { $0.insertRow(at: r) }),
            RightClickMenuItem("Insert below", symbolName: "arrow.down.to.line", action: action { $0.insertRow(at: r + 1) }),
            RightClickMenuItem("Delete row", symbolName: "trash", isDestructive: true, action: action { $0.deleteRow(r) }),
        ]
    }

    func columnMenuItems(_ c: Int) -> [RightClickMenuItem] {
        [
            RightClickMenuItem("Insert left", symbolName: "arrow.left.to.line", action: action { $0.insertColumn(at: c) }),
            RightClickMenuItem("Insert right", symbolName: "arrow.right.to.line", action: action { $0.insertColumn(at: c + 1) }),
            RightClickMenuItem("Delete column", symbolName: "trash", isDestructive: true, action: action { $0.deleteColumn(c) }),
        ]
    }

    /// The column's alignments, the current one checked.
    func alignmentMenuItems(_ c: Int) -> [RightClickMenuItem] {
        let current = table.alignments[c]
        func align(_ title: String, _ symbol: String, _ alignment: MarkdownTable.Alignment) -> RightClickMenuItem {
            RightClickMenuItem(title, symbolName: symbol, isChecked: current == alignment,
                               action: action { $0.setAlignment(alignment, column: c) })
        }
        return [
            align("Align left", "text.alignleft", .left),
            align("Align centre", "text.aligncenter", .center),
            align("Align right", "text.alignright", .right),
        ]
    }

    func deleteTableMenuItem(onHighlight: (@MainActor (Bool) -> Void)? = nil) -> RightClickMenuItem {
        RightClickMenuItem("Delete table", symbolName: "tablecells", isDestructive: true, onHighlight: onHighlight,
                           action: action { $0.deleteTable(actionName: "Delete Table") })
    }

    // MARK: - Actions

    func deleteRow(_ row: Int, actionName: String = "Delete Row") {
        guard table.rowCount > 1 else { return deleteTable(actionName: actionName) }
        var newTable = table
        newTable.deleteRow(at: row)
        structuralCommit(newTable, change: .deleteRow(row), actionName: actionName)
    }

    func deleteColumn(_ column: Int, actionName: String = "Delete Column") {
        guard table.columnCount > 1 else { return deleteTable(actionName: actionName) }
        var newTable = table
        newTable.deleteColumn(at: column)
        structuralCommit(newTable, change: .deleteColumn(column), actionName: actionName)
    }

    func insertRow(at index: Int) {
        var newTable = table
        newTable.insertRow(at: index)
        structuralCommit(newTable, change: .insertRow(index), actionName: "Insert Row")
    }

    func insertColumn(at index: Int) {
        var newTable = table
        newTable.insertColumn(at: index)
        structuralCommit(newTable, change: .insertColumn(index), actionName: "Insert Column")
    }

    func setAlignment(_ alignment: MarkdownTable.Alignment, column: Int) {
        var newTable = table
        newTable.setAlignment(alignment, column: column)
        structuralCommit(newTable, actionName: "Align Column")
    }

    /// One undo step. A cell with the keyboard keeps it, moved by an inserted or deleted row or column; a deleted
    /// cell's goes to the cell that takes its place.
    func structuralCommit(_ newTable: MarkdownTable, change: MarkdownTable.Change = .edit, actionName: String) {
        guard host?.tableRange(ordinal: ordinal) != nil else { return }
        host?.coalescingTableEdit = nil
        let focus = focusedCell
        let after = focus.map { Self.focus($0, after: change, in: newTable) }
        // The keyboard passes to the cell that will hold the caret before the change can drop the one that has it.
        if let focus, let after, focus.row != after.row || focus.column != after.column {
            self.focus(row: after.row, column: after.column)
        }
        commit(newTable, change: change, actionName: actionName, beforeFocus: focus, afterFocus: after)
        if let after { self.focus(row: after.row, column: after.column, selection: after.selection) }
        needsDisplay = true
    }

    /// Where a cell's caret goes after a change: the cell moved by an insert or delete before it, else the cell in its
    /// place (the last when it was past the end), at its end.
    static func focus(_ focus: CellFocus, after change: MarkdownTable.Change, in table: MarkdownTable) -> CellFocus {
        var (row, column) = (focus.row, focus.column)
        var kept = true
        switch change {
        case .insertRow(let index): if row >= index { row += 1 }
        case .deleteRow(let index):
            if row > index { row -= 1 } else if row == index { row = min(index, table.rowCount - 1); kept = false }
        case .insertColumn(let index): if column >= index { column += 1 }
        case .deleteColumn(let index):
            if column > index { column -= 1 } else if column == index { column = min(index, table.columnCount - 1); kept = false }
        case .edit, .moveRow, .moveColumn: break
        }
        let end = NSRange(location: (table.cell(row: row, column: column) as NSString).length, length: 0)
        return CellFocus(row: row, column: column, selection: kept ? focus.selection : end)
    }

    /// Removes the whole table, with the line break after it, as one undo step.
    func deleteTable(actionName: String) {
        guard let host, let range = host.tableRange(ordinal: ordinal) else { return }
        let text = host.string as NSString
        var removed = range
        if NSMaxRange(range) < text.length, text.character(at: NSMaxRange(range)) == 0x0A { removed.length += 1 }
        let edit = TableEdit(ordinal: ordinal, location: removed.location, before: text.substring(with: removed), after: "",
                             beforeFocus: nil, afterFocus: nil, actionName: actionName)
        host.coalescingTableEdit = nil
        #if os(iOS)
        // Fork: the text takes the keyboard only from the table's cell that had it.
        let hadKeyboard = focusedCell != nil
        if hadKeyboard { _ = focusedCell.flatMap { editor(row: $0.row, column: $0.column) }?.textView.resignFirstResponder() }
        #else
        host.window?.makeFirstResponder(host)
        #endif
        host.replaceTableText(removed, with: "")
        host.registerTableEdit(edit)
        host.setSelectedRange(NSRange(location: min(removed.location, (host.string as NSString).length), length: 0))
        #if os(iOS)
        if hadKeyboard { host.becomeFirstResponder() }
        #endif
    }

    /// The options for a cell: its row's items, its column's, the column's alignments and Delete table.
    func options(for editor: TableCellEditor) -> TableOptions? {
        let (row, column) = (editor.row, editor.column)
        guard row < table.rowCount, column < table.columnCount else { return nil }
        return TableOptions(row: row, columnTitle: table.cell(row: 0, column: column), rowItems: rowMenuItems(row),
                            columnItems: columnMenuItems(column), alignmentItems: alignmentMenuItems(column),
                            deleteTable: deleteTableMenuItem())
    }
}
