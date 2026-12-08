//
//  IOSTableMenuTests.swift
//  MarkdownEngineTests
//
//  Fork: press and hold on a live table's cell on iOS: the request's items, each action as one undo step, the row
//  and column rings and the lifted table until `close`.
//

#if os(iOS)
import Testing
import UIKit
@testable import MarkdownEngine
@testable import MarkdownEngineSyntax

@MainActor
@Suite("Fork — Live table menu on iOS", .serialized)
struct IOSTableMenuTests {
    static let source = "Before\n\n| a | b |\n|---|:-:|\n| 1 | 2 |\n\nAfter\n"

    private func editor() throws -> IOSEditorHarness {
        try IOSEditorHarness(Self.source) { $0.liveTables = true }
    }

    private func grid(_ editor: IOSEditorHarness) throws -> TableGridView {
        try #require(editor.textView.tableGrid(ordinal: 0))
    }

    /// Presses and holds the cell; returns the request.
    private func press(_ editor: IOSEditorHarness, _ row: Int, _ column: Int) throws -> RightClickMenuRequest {
        let cell = try #require(try grid(editor).editor(row: row, column: column)?.textView)
        let point = CGPoint(x: cell.bounds.midX, y: cell.bounds.midY)
        #expect(cell.takesPress(at: point))
        cell.handlePress(at: point)
        return try #require(editor.menus.last)
    }

    private func item(_ request: RightClickMenuRequest, _ title: String) throws -> RightClickMenuItem {
        try #require(request.sections.joined().first { $0.title == title })
    }

    @Test func aPressSendsTheRowsTheColumnsAndTheTablesItems() throws {
        let editor = try editor()
        let request = try press(editor, 1, 1)
        #expect(request.sections.map { $0.map(\.title) } == [
            ["Insert above", "Insert below", "Delete row"],
            ["Insert left", "Insert right", "Delete column"],
            ["Align left", "Align centre", "Align right"],
            ["Delete table"],
        ])
        #expect(request.sections[2].map(\.isChecked) == [false, true, false])
        #expect(request.sections.joined().filter(\.isDestructive).map(\.title) == ["Delete row", "Delete column", "Delete table"])
        #expect(request.anchorRect.width > 0)
    }

    @Test func eachActionIsOneUndoStep() async throws {
        for (title, check) in [
            ("Insert below", { (t: MarkdownTable) in t.rowCount == 3 }),
            ("Insert left", { (t: MarkdownTable) in t.columnCount == 3 }),
            ("Delete row", { (t: MarkdownTable) in t.rowCount == 1 }),
            ("Delete column", { (t: MarkdownTable) in t.columnCount == 1 }),
            ("Align right", { (t: MarkdownTable) in t.alignments[1] == .right }),
        ] {
            let editor = try editor()
            let request = try press(editor, 1, 1)
            try item(request, title).action()
            request.close()
            await editor.settle()
            #expect(check(try grid(editor).table), "\(title)")
            editor.textView.undoManager?.undo()
            await editor.settle()
            #expect(editor.textView.string == Self.source, "\(title)")
        }
    }

    @Test func deleteTableRemovesItAsOneUndoStep() async throws {
        let editor = try editor()
        let request = try press(editor, 0, 0)
        try item(request, "Delete table").action()
        request.close()
        await editor.settle()
        #expect(editor.textView.string == "Before\n\n\nAfter\n")
        #expect(editor.textView.liftedTableBlur == nil)
        editor.textView.undoManager?.undo()
        await editor.settle()
        #expect(editor.textView.string == Self.source)
    }

    @Test func theRowAndColumnAreRingedAndTheTableLiftedUntilClose() throws {
        let editor = try editor()
        let grid = try grid(editor)
        let request = try press(editor, 1, 0)
        #expect(grid.menuCell?.row == 1 && grid.menuCell?.column == 0)
        #expect(editor.textView.liftedTableBlur?.superview === editor.textView)
        #expect(grid.backgroundColor != .clear)
        request.close()
        #expect(grid.menuCell == nil)
        #expect(editor.textView.liftedTableBlur == nil)
        #expect(grid.backgroundColor == .clear)
    }

    @Test func anActionAfterTheTableChangedDoesNothing() async throws {
        let editor = try editor()
        let request = try press(editor, 1, 1)
        try grid(editor).insertRow(at: 1)
        await editor.settle()
        let changed = editor.textView.string
        try item(request, "Delete row").action()
        await editor.settle()
        #expect(editor.textView.string == changed)
    }

    @Test func anOldMenusCloseLeavesANewerMenuAlone() throws {
        let editor = try editor()
        let first = try press(editor, 1, 0)
        _ = try press(editor, 1, 1)
        let blur = editor.textView.liftedTableBlur
        first.close()
        #expect(editor.textView.liftedTableBlur === blur && blur != nil)
        #expect(try grid(editor).menuCell?.column == 1)
    }

    @Test func anActionDropsTheRingsAndLiftAtOnce() throws {
        let editor = try editor()
        let request = try press(editor, 1, 1)
        try item(request, "Insert below").action()
        #expect(try grid(editor).menuCell == nil)
        #expect(editor.textView.liftedTableBlur == nil)
    }

    @Test func droppingTheGridsDropsTheLift() throws {
        let editor = try editor()
        _ = try press(editor, 1, 1)
        editor.textView.removeAllWideTableOverlays()
        #expect(editor.textView.liftedTableBlur == nil)
    }

    @Test func inTheCellWithTheKeyboardPressAndHoldIsTheTexts() async throws {
        let editor = try editor()
        try grid(editor).focus(row: 1, column: 1)
        await editor.settle()
        let cell = try #require(try grid(editor).editor(row: 1, column: 1)?.textView)
        #expect(!cell.takesPress(at: CGPoint(x: cell.bounds.midX, y: cell.bounds.midY)))
    }

    @Test func deleteTableFromACellWithoutTheKeyboardLeavesItDown() async throws {
        let editor = try editor()
        editor.textView.resignFirstResponder()
        await editor.settle()
        let request = try press(editor, 1, 1)
        try item(request, "Delete table").action()
        await editor.settle()
        #expect(!editor.textView.isFirstResponder)
        #expect(editor.textView.string == "Before\n\n\nAfter\n")
    }
}
#endif
