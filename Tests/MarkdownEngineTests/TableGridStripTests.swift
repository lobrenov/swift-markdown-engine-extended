//
//  TableGridStripTests.swift
//  MarkdownEngineTests
//
//  Fork: a live table's add strips: their room beside and below the table, hover, a click adding a column or row
//  as one undo step with the caret in its first cell, hiding while a cell is edited, and a wide table's scroll.
//

#if os(macOS)
import AppKit
import Testing
@testable import MarkdownEngine
@testable import MarkdownEngineSyntax

@MainActor
@Suite("Fork — Live table add strips")
struct TableGridStripTests {
    static let source = "Before\n\n| h1 | h2 |\n|---|---:|\n| r1 | a |\n\nAfter\n"

    private func moved(_ h: GridHarness, to point: CGPoint) {
        let event = NSEvent.mouseEvent(with: .mouseMoved, location: h.grid.convert(point, to: nil), modifierFlags: [], timestamp: 0,
                                       windowNumber: h.window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!
        h.host.mouseMoved(with: event)
    }

    private func click(_ h: GridHarness, at point: CGPoint) {
        let event = NSEvent.mouseEvent(with: .leftMouseDown, location: h.grid.convert(point, to: nil), modifierFlags: [],
                                       timestamp: 0, windowNumber: h.window.windowNumber, context: nil, eventNumber: 0,
                                       clickCount: 1, pressure: 1)!
        h.grid.mouseDown(with: event)
    }

    private func centre(_ rect: CGRect) -> CGPoint { CGPoint(x: rect.midX, y: rect.midY) }

    private func focused(_ h: GridHarness) -> (row: Int, column: Int)? {
        h.grid.focusedCell.map { ($0.row, $0.column) }
    }

    @Test func theGridKeepsRoomForTheStripsRightOfAndBelowTheTable() {
        let h = GridHarness(Self.source)
        let grid = h.grid
        let reach = TableGridView.stripReach
        #expect(grid.frame.width == TableGridView.gutter + grid.layout.size.width + reach)
        #expect(grid.frame.height == TableGridView.topMargin + grid.layout.size.height + reach)
        #expect(grid.stripRect(.column).minX == TableGridView.gutter + grid.layout.size.width + TableGridView.stripGap)
        #expect(grid.stripRect(.row).minY == TableGridView.topMargin + grid.layout.size.height + TableGridView.stripGap)
        #expect(grid.claims(centre(grid.stripRect(.column))))
        #expect(grid.claims(centre(grid.stripRect(.row))))
    }

    @Test func theStripsShowWhileThePointerIsOverTheTableAndMarkTheOneUnderIt() {
        let h = GridHarness(Self.source)
        let grid = h.grid
        moved(h, to: CGPoint(x: TableGridView.gutter + 10, y: TableGridView.topMargin + 10))
        #expect(grid.stripsShown)
        #expect(grid.stripHover == nil)
        moved(h, to: centre(grid.stripRect(.column)))
        #expect(grid.stripHover == .column)
        #expect(NSCursor.current == NSCursor.arrow)
        moved(h, to: centre(grid.stripRect(.row)))
        #expect(grid.stripHover == .row)
        grid.updateHover(atViewPoint: nil)
        #expect(grid.stripsShown == false)
        #expect(grid.stripHover == nil)
    }

    @Test func clickingTheRightStripAddsAColumnWithTheCaretInItsHeaderCellAsOneUndoStep() {
        let h = GridHarness(Self.source)
        let before = h.host.string
        click(h, at: centre(h.grid.stripRect(.column)))
        #expect(h.grid.table.header == ["h1", "h2", ""])
        #expect(h.host.string == "Before\n\n| h1 | h2 |  |\n|---|---:|----|\n| r1 | a |  |\n\nAfter\n")
        #expect(focused(h)! == (0, 2))
        #expect(h.grid.stripsShown == false)
        h.host.undoManager?.undo()
        #expect(h.host.string == before)
    }

    @Test func clickingTheBottomStripAddsARowWithTheCaretInItsFirstCellAsOneUndoStep() {
        let h = GridHarness(Self.source)
        let before = h.host.string
        click(h, at: centre(h.grid.stripRect(.row)))
        #expect(h.grid.table.rows == [["r1", "a"], ["", ""]])
        #expect(focused(h)! == (2, 0))
        h.host.undoManager?.undo()
        #expect(h.host.string == before)
        #expect(h.grid.table.rows == [["r1", "a"]])
    }

    @Test func overAStripNoGripShows() {
        let h = GridHarness(Self.source)
        moved(h, to: centre(h.grid.stripRect(.column)))
        #expect(h.grid.hoverRow == nil && h.grid.hoverColumn == nil)
        moved(h, to: centre(h.grid.stripRect(.row)))
        #expect(h.grid.hoverRow == nil && h.grid.hoverColumn == nil)
    }

    @Test func theStripsTooltipsNameWhatTheyAdd() {
        let grid = GridHarness(Self.source).grid
        func tip(_ strip: TableStrip) -> String {
            grid.view(grid, stringForToolTip: 0, point: centre(grid.stripRect(strip)), userData: nil)
        }
        #expect(tip(.column) == "Add column")
        #expect(tip(.row) == "Add row")
    }

    @Test func undoingAStripClickThroughTheWindowPutsTheCaretBackInTheCellBeingEdited() {
        let h = GridHarness(Self.source)
        h.window.makeKeyAndOrderFront(nil)
        h.type("x", row: 1, column: 1)
        // The typing's undo group closes before the click, as between two events.
        RunLoop.current.run(until: Date())
        let caret = h.cell(1, 1).selectedRange()
        let point = h.grid.convert(centre(h.grid.stripRect(.column)), to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            h.window.sendEvent(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0,
                                                  windowNumber: h.window.windowNumber, context: nil, eventNumber: 0,
                                                  clickCount: 1, pressure: 1)!)
        }
        #expect(h.grid.table.columnCount == 3)
        #expect(focused(h)! == (0, 2))
        h.host.undoManager?.undo()
        #expect(h.grid.table.columnCount == 2)
        #expect(focused(h)! == (1, 1))
        #expect(h.cell(1, 1).selectedRange() == caret)
    }

    @Test func undoingAnAddWithNoCellToGoBackToGivesTheTextTheKeyboard() {
        let h = GridHarness(Self.source)
        h.grid.addRow()
        #expect(focused(h)! == (2, 0))
        h.host.undoManager?.undo()
        #expect(h.window.firstResponder === h.host)
    }

    @Test func typingInACellHidesTheStripsUntilThePointerMoves() {
        let h = GridHarness(Self.source)
        let inside = CGPoint(x: TableGridView.gutter + 10, y: TableGridView.topMargin + 10)
        moved(h, to: inside)
        #expect(h.grid.stripsShown)
        h.type("x", row: 1, column: 0)
        #expect(h.grid.stripsShown == false)
        moved(h, to: CGPoint(x: inside.x + 1, y: inside.y))
        #expect(h.grid.stripsShown)
    }

    @Test func aWideTablesScrollReachesTheRightStrip() throws {
        let wide = (0..<12).map { "column number \($0)" }
        let source = "| " + wide.joined(separator: " | ") + " |\n|" + String(repeating: "---|", count: 12) + "\n"
        let h = GridHarness(source)
        let overlay = try #require(h.grid.enclosingScrollView)
        let grid = h.grid
        #expect(grid.frame.width > overlay.contentView.bounds.width, "the table scrolls sideways")
        #expect(grid.frame.width >= grid.stripRect(.column).maxX)
    }
}
#endif
