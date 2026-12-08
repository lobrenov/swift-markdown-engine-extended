//
//  TableGridView+Strips.swift
//  MarkdownEngine
//
//  Fork: a live table's add strips. With the pointer over the table, a strip fades in beside its right edge and
//  below its bottom edge. Over a strip it fills, its plus takes the accent and a line marks where the column or row
//  goes; a click adds a blank column after the last, or a row after the last, with the caret in its first cell.
//  The strips hide while a cell is edited until the pointer moves. Tooltips are the Mac's. On iOS, with no pointer,
//  the strips show while a cell of the table has the keyboard, each with a 32pt touch target; a tap adds.
//

#if canImport(AppKit)
import AppKit
#else
import UIKit
#endif
import MarkdownEngineSyntax

/// The strip beside a table's right edge (adds a column) or below its bottom edge (adds a row).
enum TableStrip: Equatable {
    case column
    case row
}

extension TableGridView {

    /// The gap between the table and a strip, and a strip's breadth.
    static let stripGap: CGFloat = 4
    static let stripBreadth: CGFloat = 16
    #if os(iOS)
    /// The room past a strip its touch target takes: 32pt with the gap.
    static let stripTouchExtra: CGFloat = 12
    #else
    static let stripTouchExtra: CGFloat = 0
    #endif
    /// The room right of and below the table that the strips (and on iOS their touch targets) take.
    static var stripReach: CGFloat { stripGap + stripBreadth + stripTouchExtra }
    static let stripFadeDuration: TimeInterval = 0.15

    /// The strip's rect in this view's coordinates.
    func stripRect(_ strip: TableStrip) -> CGRect {
        let (left, top) = (Self.gutter, Self.topMargin)
        switch strip {
        case .column:
            return CGRect(x: left + layout.size.width + Self.stripGap, y: top, width: Self.stripBreadth, height: layout.size.height)
        case .row:
            return CGRect(x: left, y: top + layout.size.height + Self.stripGap, width: layout.size.width, height: Self.stripBreadth)
        }
    }

    /// Whether a click at `point` is the grid's: on its grips (on the Mac), its strips or anywhere in the table,
    /// borders and padding included; the margins around them belong to the text.
    func claims(_ point: CGPoint) -> Bool {
        #if os(macOS)
        if handle(at: point) != nil { return true }
        #endif
        #if os(iOS)
        let onStrip = stripsShown && strip(at: point) != nil   // Fork: only shown strips take taps
        #else
        let onStrip = strip(at: point) != nil
        #endif
        return onStrip
            || CGRect(x: Self.gutter, y: Self.topMargin, width: layout.size.width, height: layout.size.height).contains(point)
    }

    /// The strip at `point` (in this view's coordinates): on iOS anywhere in its touch target, the gap included.
    func strip(at point: CGPoint) -> TableStrip? {
        guard layout.columnWidths.isEmpty == false else { return nil }
        return [TableStrip.column, .row].first { stripTarget($0).contains(point) }
    }

    func stripTarget(_ strip: TableStrip) -> CGRect {
        let rect = stripRect(strip)
        #if os(iOS)
        switch strip {
        case .column: return CGRect(x: rect.minX - Self.stripGap, y: rect.minY, width: rect.width + Self.stripGap + Self.stripTouchExtra, height: rect.height)
        case .row: return CGRect(x: rect.minX, y: rect.minY - Self.stripGap, width: rect.width, height: rect.height + Self.stripGap + Self.stripTouchExtra)
        }
        #else
        return rect
        #endif
    }

    // MARK: - Hover

    /// Shows the strips while the pointer is over the table (`point` nil: it left), and marks the one under it.
    func updateStrips(atViewPoint point: CGPoint?) {
        let hovered = point.flatMap { strip(at: $0) }
        if hovered != stripHover {
            stripHover = hovered
            needsDisplay = true
        }
        setStripsShown(point.map { bounds.contains($0) } ?? false)
    }

    /// Hides the strips until the pointer next moves: a cell is being edited.
    func hideStripsWhileEditing() {
        stripHover = nil
        setStripsShown(false)
    }

    /// The strips fade in or out over `stripFadeDuration`.
    func setStripsShown(_ shown: Bool) {
        guard shown != stripsShown else { return }
        stripsShown = shown
        stripsTimer?.invalidate()
        let started = Date()
        let from = stripsAlpha
        let target: CGFloat = shown ? 1 : 0
        stripsTimer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else { return timer.invalidate() }
                let progress = min(1, Date().timeIntervalSince(started) / Self.stripFadeDuration)
                self.stripsAlpha = from + (target - from) * CGFloat(progress)
                self.needsDisplay = true
                if progress >= 1 { timer.invalidate() }
            }
        }
        RunLoop.main.add(stripsTimer!, forMode: .common)
    }

    // MARK: - Drawing

    func drawStrips(host: NativeTextView) {
        guard stripsAlpha > 0, layout.columnWidths.isEmpty == false else { return }
        #if os(macOS)
        let appearance = effectiveAppearance
        #else
        let appearance = traitCollection
        #endif
        let configuration = host.configuration
        let muted = configuration.theme.mutedText.resolved(under: appearance)
        let accent = (configuration.tableAccent ?? configuration.theme.link).resolved(under: appearance)
        let outline = configuration.table.border?.resolved(under: appearance) ?? muted.withAlphaComponent(0.5)
        let fill = configuration.table.headerFill?.resolved(under: appearance) ?? muted.withAlphaComponent(0.08)
        for strip in [TableStrip.column, .row] {
            let rect = stripRect(strip)
            let hovered = strip == stripHover
            let shape = Self.roundedPath(rect.insetBy(dx: 0.5, dy: 0.5), radius: 6)
            if hovered {
                fill.withAlphaComponent(fill.alphaComponent * stripsAlpha).setFill()
                shape.fill()
            }
            outline.withAlphaComponent(outline.alphaComponent * stripsAlpha).setStroke()
            shape.lineWidth = 1
            shape.stroke()
            (hovered ? accent : muted).withAlphaComponent(stripsAlpha).setFill()
            let (arm, weight): (CGFloat, CGFloat) = (8, 1.5)
            PlatformBezierPath(rect: CGRect(x: rect.midX - arm / 2, y: rect.midY - weight / 2, width: arm, height: weight)).fill()
            PlatformBezierPath(rect: CGRect(x: rect.midX - weight / 2, y: rect.midY - arm / 2, width: weight, height: arm)).fill()
            guard hovered else { continue }
            // Where the new column or row goes: along the table's right or bottom edge.
            accent.withAlphaComponent(stripsAlpha).setFill()
            let table = CGRect(x: Self.gutter, y: Self.topMargin, width: layout.size.width, height: layout.size.height)
            switch strip {
            case .column: PlatformBezierPath(rect: CGRect(x: table.maxX - 1.5, y: table.minY, width: 2, height: table.height)).fill()
            case .row: PlatformBezierPath(rect: CGRect(x: table.minX, y: table.maxY - 1.5, width: table.width, height: 2)).fill()
            }
        }
    }

    private static func roundedPath(_ rect: CGRect, radius: CGFloat) -> PlatformBezierPath {
        #if os(macOS)
        NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        #else
        UIBezierPath(roundedRect: rect, cornerRadius: radius)
        #endif
    }

    #if os(macOS)
    /// The strips' tooltips, at their current places; the grid answers them (`view(_:stringForToolTip:…)`).
    func updateStripToolTips() {
        let rects = layout.columnWidths.isEmpty ? [] : [stripRect(.column), stripRect(.row)]
        guard rects != stripToolTipRects else { return }
        stripToolTipRects = rects
        removeAllToolTips()
        for rect in rects { addToolTip(rect, owner: self, userData: nil) }
    }
    #endif

    #if os(iOS)
    /// Fork: a tap on a shown strip adds its column or row.
    @objc func stripTapped(_ recognizer: UITapGestureRecognizer) {
        guard stripsShown else { return }
        switch strip(at: recognizer.location(in: self)) {
        case .column?: addColumn()
        case .row?: addRow()
        case nil: break
        }
    }
    #endif

    // MARK: - Adding

    /// A blank column after the last, as one undo step, with the caret in its header cell.
    func addColumn() {
        var newTable = table
        let column = table.columnCount
        newTable.insertColumn(at: column)
        host?.coalescingTableEdit = nil
        commit(newTable, change: .insertColumn(column), actionName: "Add Column", beforeFocus: focusedCell ?? lastFocusedCell,
               afterFocus: CellFocus(row: 0, column: column, selection: NSRange(location: 0, length: 0)))
        focus(row: 0, column: column)
    }

    /// A blank row after the last, as one undo step, with the caret in its first cell.
    func addRow() {
        var newTable = table
        newTable.insertRow(at: newTable.rowCount)
        host?.coalescingTableEdit = nil
        commit(newTable, change: .insertRow(table.rowCount), actionName: "Add Row", beforeFocus: focusedCell ?? lastFocusedCell,
               afterFocus: CellFocus(row: newTable.rowCount - 1, column: 0, selection: NSRange(location: 0, length: 0)))
        focus(row: newTable.rowCount - 1, column: 0)
    }
}

#if os(macOS)
extension TableGridView: NSViewToolTipOwner {
    func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint,
              userData data: UnsafeMutableRawPointer?) -> String {
        switch strip(at: point) {
        case .column?: "Add column"
        case .row?: "Add row"
        case nil: ""
        }
    }
}
#endif
