//
//  IOSTableOptionsTests.swift
//  MarkdownEngineTests
//
//  Fork: the options for the table cell with the keyboard on iOS (`SlashCommandProxy.tableOptions`): they follow the
//  caret, each action is one undo step that keeps the cell's keyboard, and press and hold on a cell opens no menu.
//

#if os(iOS)
import Testing
import UIKit
@testable import MarkdownEngine
@testable import MarkdownEngineSyntax

@MainActor
@Suite("Fork — Live table options on iOS", .serialized)
struct IOSTableOptionsTests {
    static let source = "Before\n\n| a | b |\n|---|:-:|\n| 1 | 2 |\n\nAfter\n"

    private func editor() throws -> IOSEditorHarness {
        let editor = try IOSEditorHarness(Self.source) { $0.liveTables = true }
        editor.proxy.coordinator = editor.textView.delegate as? NativeTextViewCoordinator
        return editor
    }

    private func grid(_ editor: IOSEditorHarness) throws -> TableGridView {
        try #require(editor.textView.tableGrid(ordinal: 0))
    }

    private func options(_ editor: IOSEditorHarness, _ row: Int, _ column: Int) async throws -> TableOptions {
        try grid(editor).focus(row: row, column: column)
        await editor.settle()
        return try #require(editor.proxy.tableOptions)
    }

    private func item(_ options: TableOptions, _ title: String) throws -> RightClickMenuItem {
        try #require((options.rowItems + options.columnItems + options.alignmentItems + [options.deleteTable]).first { $0.title == title })
    }

    @Test func noCellHasTheKeyboardNoOptions() throws {
        #expect(try editor().proxy.tableOptions == nil)
    }

    @Test func theOptionsFollowTheCaret() async throws {
        let editor = try editor()
        var options = try await self.options(editor, 1, 1)
        #expect(options.row == 1 && options.columnTitle == "b")
        #expect(options.rowItems.map(\.title) == ["Insert above", "Insert below", "Delete row"])
        #expect(options.columnItems.map(\.title) == ["Insert left", "Insert right", "Delete column"])
        #expect(options.alignmentItems.map(\.title) == ["Align left", "Align centre", "Align right"])
        #expect(options.alignmentItems.map(\.isChecked) == [false, true, false])
        #expect(options.deleteTable.title == "Delete table" && options.deleteTable.isDestructive)
        options = try await self.options(editor, 0, 0)
        #expect(options.row == 0 && options.columnTitle == "a")
        #expect(options.alignmentItems.map(\.isChecked) == [false, false, false])
    }

    @Test func eachActionIsOneUndoStepAndKeepsTheCellsKeyboard() async throws {
        // The cell with the keyboard after each, from row 1, column 1.
        for (title, check, cell) in [
            ("Insert above", { (t: MarkdownTable) in t.rowCount == 3 }, (2, 1)),
            ("Insert below", { (t: MarkdownTable) in t.rowCount == 3 }, (1, 1)),
            ("Insert left", { (t: MarkdownTable) in t.columnCount == 3 }, (1, 2)),
            ("Delete row", { (t: MarkdownTable) in t.rowCount == 1 }, (0, 1)),
            ("Delete column", { (t: MarkdownTable) in t.columnCount == 1 }, (1, 0)),
            ("Align right", { (t: MarkdownTable) in t.alignments[1] == .right }, (1, 1)),
        ] {
            let editor = try editor()
            try item(try await options(editor, 1, 1), title).action()
            await editor.settle()
            #expect(check(try grid(editor).table), "\(title)")
            let options = editor.proxy.tableOptions
            let header = try grid(editor).table.cell(row: 0, column: cell.1)
            #expect(options?.row == cell.0 && options?.columnTitle == header, "\(title)")
            #expect(try grid(editor).focusedCell?.column == cell.1, "\(title)")
            editor.textView.undoManager?.undo()
            await editor.settle()
            #expect(editor.textView.string == Self.source, "\(title)")
        }
    }

    @Test func deleteTableGivesTheTextTheKeyboardAsOneUndoStep() async throws {
        let editor = try editor()
        try item(try await options(editor, 0, 0), "Delete table").action()
        await editor.settle()
        #expect(editor.textView.string == "Before\n\n\nAfter\n")
        #expect(editor.textView.isFirstResponder)
        #expect(editor.proxy.tableOptions == nil)
        editor.textView.undoManager?.undo()
        await editor.settle()
        #expect(editor.textView.string == Self.source)
    }

    @Test func anActionAfterTheTableChangedDoesNothing() async throws {
        let editor = try editor()
        let options = try await self.options(editor, 1, 1)
        try grid(editor).insertRow(at: 1)
        await editor.settle()
        let changed = editor.textView.string
        try item(options, "Delete row").action()
        await editor.settle()
        #expect(editor.textView.string == changed)
    }

    @Test func pressAndHoldOnACellIsTheTexts() throws {
        let editor = try editor()
        let cell = try #require(try grid(editor).editor(row: 1, column: 1)?.textView)
        #expect(!cell.takesPress(at: CGPoint(x: cell.bounds.midX, y: cell.bounds.midY)))
    }
}
#endif
