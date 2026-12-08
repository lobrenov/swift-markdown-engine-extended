//
//  IOSTableStripTests.swift
//  MarkdownEngineTests
//
//  Fork: a live table's add strips on iOS: shown while a cell of the table has the keyboard, 32pt touch targets
//  that take taps only while shown, and an add with the caret in its first cell as one undo step.
//

#if os(iOS)
import Testing
import UIKit
@testable import MarkdownEngine
@testable import MarkdownEngineSyntax

@MainActor
@Suite("Fork — Live table add strips on iOS", .serialized)
struct IOSTableStripTests {
    static let source = "Before\n\n| h1 | h2 |\n|---|---:|\n| r1 | a |\n\nAfter\n"

    private func editor() throws -> IOSEditorHarness {
        try IOSEditorHarness(Self.source) { $0.liveTables = true }
    }

    private func grid(_ editor: IOSEditorHarness) throws -> TableGridView {
        try #require(editor.textView.tableGrid(ordinal: 0))
    }

    @Test func theStripsShowWhileACellHasTheKeyboard() async throws {
        let editor = try editor()
        let grid = try grid(editor)
        #expect(!grid.stripsShown)
        grid.focus(row: 1, column: 0)
        await editor.settle()
        #expect(grid.stripsShown)
        grid.focus(row: 1, column: 1)
        await editor.settle()
        #expect(grid.stripsShown, "moving between cells keeps them")
        editor.textView.becomeFirstResponder()
        await editor.settle()
        #expect(!grid.stripsShown)
    }

    @Test func typingKeepsTheStripsShown() async throws {
        let editor = try editor()
        let grid = try grid(editor)
        grid.focus(row: 1, column: 0)
        let cell = try #require(grid.editor(row: 1, column: 0)?.textView)
        if cell.delegate?.textView?(cell, shouldChangeTextIn: cell.selectedRange, replacementText: "x") ?? true { cell.insertText("x") }
        await editor.settle()
        #expect(grid.stripsShown)
    }

    @Test func eachStripHasA32ptTouchTargetThatTakesTapsOnlyWhileShown() async throws {
        let editor = try editor()
        let grid = try grid(editor)
        #expect(grid.stripTarget(.column).width == 32)
        #expect(grid.stripTarget(.row).height == 32)
        let beyond = CGPoint(x: grid.stripRect(.column).maxX + 10, y: grid.stripRect(.column).midY)
        #expect(grid.bounds.contains(beyond))
        #expect(grid.strip(at: beyond) == .column)
        #expect(!grid.claims(beyond))
        grid.focus(row: 1, column: 0)
        await editor.settle()
        #expect(grid.claims(beyond))
    }

    @Test func addingAColumnPutsTheCaretInItsHeaderCellAsOneUndoStep() async throws {
        let editor = try editor()
        let grid = try grid(editor)
        grid.focus(row: 1, column: 0)
        await editor.settle()
        grid.addColumn()
        await editor.settle()
        #expect(editor.textView.string == "Before\n\n| h1 | h2 |  |\n|---|---:|----|\n| r1 | a |  |\n\nAfter\n")
        #expect(grid.focusedCell?.row == 0 && grid.focusedCell?.column == 2)
        #expect(grid.stripsShown)
        editor.textView.undoManager?.undo()
        await editor.settle()
        #expect(editor.textView.string == Self.source)
    }

    @Test func addingARowPutsTheCaretInItsFirstCellAsOneUndoStep() async throws {
        let editor = try editor()
        let grid = try grid(editor)
        grid.focus(row: 1, column: 1)
        await editor.settle()
        grid.addRow()
        await editor.settle()
        #expect(grid.table.rows == [["r1", "a"], ["", ""]])
        #expect(grid.focusedCell?.row == 2 && grid.focusedCell?.column == 0)
        editor.textView.undoManager?.undo()
        await editor.settle()
        #expect(editor.textView.string == Self.source)
    }
}
#endif
