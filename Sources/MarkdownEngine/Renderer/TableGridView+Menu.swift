//
//  TableGridView+Menu.swift
//  MarkdownEngine
//
//  Fork: a live table's menu items, which the embedder draws (`RightClickMenuRequest`), and the row and column
//  bands they ring. On the Mac a grip's right-click sends them; on iOS a press and hold on a cell sends its row's,
//  its column's and the table's, with its row and column ringed and the table lifted over the blurred page until
//  the menu closes.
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
    /// once the table has changed. On iOS it drops the menu's rings and lift first.
    private func action(_ body: @escaping @MainActor (TableGridView) -> Void) -> @MainActor () -> Void {
        let (ordinal, opened) = (ordinal, table)
        return { [weak host] in
            guard let grid = host?.tableGrid(ordinal: ordinal) else { return }
            #if os(iOS)
            grid.menuCell = nil
            grid.setNeedsDisplay()
            host?.dropLiftedTableGrid()
            #endif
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

    /// One undo step; the caret stays where it was.
    func structuralCommit(_ newTable: MarkdownTable, change: MarkdownTable.Change = .edit, actionName: String) {
        host?.coalescingTableEdit = nil
        let focus = focusedCell
        commit(newTable, change: change, actionName: actionName, beforeFocus: focus, afterFocus: focus)
        needsDisplay = true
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

    #if os(iOS)
    // MARK: - Press and hold

    /// The cell's menu: its row's items, its column's, the column's alignments and Delete table. Its row and column
    /// are ringed and the table lifted over the blurred page until the menu closes.
    func showMenu(for editor: TableCellEditor) {
        guard let host, let onRightClickMenu = host.onRightClickMenu, editor.column < table.columnCount else { return }
        let (row, column) = (editor.row, editor.column)
        menuCell = (row, column)
        setNeedsDisplay()
        let blur = host.liftTableGrid(self)
        // The cell's part on screen, in a table scrolled sideways.
        var cellRect = editor.textView.convert(editor.textView.bounds, to: superview)
        if let overlay = superview { cellRect = cellRect.intersection(overlay.bounds).isNull ? cellRect : cellRect.intersection(overlay.bounds) }
        let anchor = (superview ?? self).convert(cellRect, to: nil)
        let ordinal = ordinal
        onRightClickMenu(RightClickMenuRequest(
            sections: [rowMenuItems(row), columnMenuItems(column), alignmentMenuItems(column), [deleteTableMenuItem()]],
            anchorRect: anchor,
            close: { [weak host] in
                // Only this menu's: a later menu has its own.
                guard let host, host.liftedTableBlur === blur else { return }
                host.dropLiftedTableGrid()
                guard let grid = host.tableGrid(ordinal: ordinal) else { return }
                grid.menuCell = nil
                grid.setNeedsDisplay()
            }
        ))
    }

    /// The menu cell's row and column: a 2pt accent ring over an accent fill.
    func drawMenuRings() {
        guard let host, let menuCell else { return }
        let configuration = host.configuration
        let accent = (configuration.tableAccent ?? configuration.theme.link).resolved(under: traitCollection)
        let fill = accent.withAlphaComponent(traitCollection.userInterfaceStyle == .dark ? 0.12 : 0.07)
        for band in [bandRect(.row(menuCell.row)), bandRect(.column(menuCell.column))].compactMap({ $0 }) {
            let ring = UIBezierPath(roundedRect: band.insetBy(dx: 1, dy: 1), cornerRadius: 2)
            fill.setFill()
            ring.fill()
            accent.setStroke()
            ring.lineWidth = 2
            ring.stroke()
        }
    }
    #endif
}

#if os(iOS)
extension NativeTextView {

    /// Blurs the page on screen under a table's grid, which is drawn as a card over it. Returns the blur.
    @discardableResult
    func liftTableGrid(_ grid: TableGridView) -> UIView? {
        dropLiftedTableGrid()
        guard let overlay = grid.superview else { return nil }
        let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterial))
        let onScreen = window.map { convert($0.bounds, from: $0) } ?? bounds
        blur.frame = onScreen.intersection(CGRect(x: bounds.minX, y: 0, width: bounds.width, height: max(contentSize.height, bounds.maxY)))
        blur.isUserInteractionEnabled = false
        addSubview(blur)
        bringSubviewToFront(overlay)
        liftedTableBlur = blur
        // The card is the page's colour, else the system's (a page drawn behind a clear text view).
        grid.backgroundColor = backgroundColor.flatMap { $0.cgColor.alpha > 0 ? $0 : nil } ?? .systemBackground
        grid.layer.cornerRadius = 12
        return blur
    }

    func dropLiftedTableGrid() {
        guard let blur = liftedTableBlur else { return }
        blur.removeFromSuperview()
        liftedTableBlur = nil
        for (_, overlay) in wideTableOverlays {
            overlay.documentView?.backgroundColor = .clear
            overlay.documentView?.layer.cornerRadius = 0
        }
    }
}
#endif
