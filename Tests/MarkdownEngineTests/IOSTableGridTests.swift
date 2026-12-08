//
//  IOSTableGridTests.swift
//  MarkdownEngineTests
//
//  Fork: the live table grid on iOS: cells over the hidden source, taps, writes, undo through the host's undo
//  manager, the caret kept out of the source, the focus binding and the keyboard bar's proxy.
//

#if os(iOS)
import SwiftUI
import Testing
import UIKit
@testable import MarkdownEngine
@testable import MarkdownEngineSyntax

@MainActor
@Suite("Fork — Live table grid on iOS", .serialized)
struct IOSTableGridTests {
    static let source = "Before\n\n| a | b |\n|---|---|\n| 1 | 2 |\n\nAfter\n"

    private func editor(_ text: String = Self.source) throws -> IOSEditorHarness {
        try IOSEditorHarness(text) { $0.liveTables = true }
    }

    private func grid(_ editor: IOSEditorHarness) throws -> TableGridView {
        try #require(editor.textView.tableGrid(ordinal: 0))
    }

    private func cell(_ editor: IOSEditorHarness, _ row: Int, _ column: Int) throws -> NativeTextView {
        try #require(try grid(editor).editor(row: row, column: column)?.textView)
    }

    /// Types into a focused cell as the keyboard does.
    private func type(_ text: String, into cell: NativeTextView, _ editor: IOSEditorHarness) async {
        for character in text {
            let range = cell.selectedRange
            if cell.delegate?.textView?(cell, shouldChangeTextIn: range, replacementText: String(character)) ?? true {
                cell.insertText(String(character))
            }
        }
        await editor.settle()
    }

    @Test func aTableBecomesAGridOverItsHiddenSource() throws {
        let editor = try editor()
        let grid = try grid(editor)
        #expect(grid.editors.count == 2)
        #expect(try cell(editor, 1, 1).string == "2")
        #expect(grid.frame.height > 0)
        #expect(grid.window != nil)
    }

    @Test func aPointInACellHitsTheCellAndNotTheText() throws {
        let editor = try editor()
        let cell = try cell(editor, 1, 0)
        let point = cell.convert(CGPoint(x: cell.bounds.midX, y: cell.bounds.midY), to: editor.window)
        let hit = editor.window.hitTest(point, with: nil)
        #expect(hit === cell || hit?.isDescendant(of: cell) == true)
    }

    @Test func aTapFocusesTheCell() async throws {
        let editor = try editor()
        let grid = try grid(editor)
        let cell = try cell(editor, 1, 1)
        cell.becomeFirstResponder()
        await editor.settle()
        #expect(grid.focusedCell?.row == 1 && grid.focusedCell?.column == 1)
        #expect(editor.textView.focusedTableCell?.textView === cell)
    }

    @Test func markdownTypedInACellWritesPaddedLines() async throws {
        let editor = try editor()
        try grid(editor).focus(row: 1, column: 1)
        await type("**b**", into: try cell(editor, 1, 1), editor)
        #expect(editor.text.contains("| 2**b** |"))
        try grid(editor).focus(row: 1, column: 0)
        await type("[[Note]]", into: try cell(editor, 1, 0), editor)
        #expect(editor.text.contains("| 1[[Note]] |"))
    }

    @Test func aChecklistTypesIntoACell() async throws {
        let editor = try editor("| a |\n|---|\n|  |\n")
        try grid(editor).focus(row: 1, column: 0)
        await type("- [ ] x", into: try cell(editor, 1, 0), editor)
        #expect(editor.text.contains("- [ ] x"))
    }

    @Test func returnInACellMakesABr() async throws {
        let editor = try editor()
        try grid(editor).focus(row: 1, column: 0)
        await type("\nz", into: try cell(editor, 1, 0), editor)
        #expect(editor.text.contains("| 1<br>z |"))
        #expect(try cell(editor, 1, 0).string == "1\nz")
    }

    @Test func undoAndRedoThroughTheHostsUndoManagerRestoreTheTableAndCaret() async throws {
        let editor = try editor()
        try grid(editor).focus(row: 1, column: 0)
        let cell = try cell(editor, 1, 0)
        await type("xyz", into: cell, editor)
        let edited = editor.textView.string
        #expect(cell.undoManager === editor.textView.undoManager)
        cell.undoManager?.undo()
        await editor.settle()
        #expect(editor.textView.string == Self.source)
        #expect(try self.cell(editor, 1, 0).string == "1")
        #expect(try self.cell(editor, 1, 0).hasEditingFocus)
        editor.textView.undoManager?.redo()
        await editor.settle()
        #expect(editor.textView.string == edited)
        #expect(try self.cell(editor, 1, 0).string == "1xyz")
    }

    @Test func aRunOfTypingIsOneUndoStepAndTheCellKeepsNoUndoOfItsOwn() async throws {
        let editor = try editor()
        editor.textView.undoManager?.removeAllActions()
        let grid = try grid(editor)
        grid.focus(row: 1, column: 0)
        let cell = try cell(editor, 1, 0)
        await type("xyz", into: cell, editor)
        #expect(cell.textUndoManager?.canUndo != true)
        editor.textView.undoManager?.undo()
        await editor.settle()
        #expect(editor.textView.string == Self.source)
        #expect(editor.textView.undoManager?.canUndo == false)
        editor.textView.undoManager?.redo()
        await editor.settle()
        #expect(try self.cell(editor, 1, 0).textUndoManager?.canUndo != true)
    }

    @Test func theTextsOwnGesturesLeaveTheGridAlone() throws {
        let editor = try editor()
        let cell = try cell(editor, 1, 0)
        let point = cell.convert(CGPoint(x: cell.bounds.midX, y: cell.bounds.midY), to: editor.textView)
        let overlay = try #require(editor.textView.wideTableOverlays[0])
        #expect(overlay.point(inside: overlay.convert(point, from: editor.textView), with: nil))
        let outside = CGPoint(x: point.x, y: overlay.frame.minY - 20)
        #expect(!overlay.point(inside: overlay.convert(outside, from: editor.textView), with: nil))
    }

    @Test func hardwareTabAndArrowsMoveBetweenCells() async throws {
        let editor = try editor()
        let grid = try grid(editor)
        grid.focus(row: 0, column: 0)
        #expect(grid.handleKey(.tab, from: try #require(grid.editor(row: 0, column: 0))))
        #expect(grid.focusedCell?.row == 0 && grid.focusedCell?.column == 1)
        #expect(grid.handleKey(.down, from: try #require(grid.editor(row: 0, column: 1))))
        #expect(grid.focusedCell?.row == 1 && grid.focusedCell?.column == 1)
        #expect(grid.handleKey(.backtab, from: try #require(grid.editor(row: 1, column: 1))))
        #expect(grid.focusedCell?.row == 1 && grid.focusedCell?.column == 0)
    }

    @Test func theCaretNeverLandsInTheSource() async throws {
        let editor = try editor()
        let ns = Self.source as NSString
        editor.textView.selectedRange = NSRange(location: ns.range(of: "| 1 | 2 |").location + 6, length: 0)
        await editor.settle()
        let caret = editor.textView.selectedRange.location
        let table = NSRange(location: ns.range(of: "| a").location, length: ns.range(of: "| 1 | 2 |").upperBound - ns.range(of: "| a").location)
        #expect(caret < table.location || caret > NSMaxRange(table))
        #expect(try grid(editor).focusedCell != nil)
    }

    @Test func aCaretAtATablesStartGoesToTheLineAbove() async throws {
        let editor = try editor()
        editor.textView.becomeFirstResponder()
        let start = (Self.source as NSString).range(of: "| a").location
        editor.textView.selectedRange = NSRange(location: start, length: 0)
        await editor.settle()
        #expect(editor.textView.selectedRange == NSRange(location: start - 1, length: 0))
        #expect(try grid(editor).focusedCell == nil)
    }

    @Test func aCaretAtTheStartOfATableThatStartsTheDocumentGoesToItsFirstCell() async throws {
        let editor = try editor("| a | b |\n|---|---|\n| 1 | 2 |\n")
        editor.textView.becomeFirstResponder()
        editor.textView.selectedRange = NSRange(location: 0, length: 0)
        await editor.settle()
        #expect(try grid(editor).focusedCell == CellFocus(row: 0, column: 0, selection: NSRange(location: 0, length: 0)))
    }

    @Test func theProxyReachesTheFocusedCell() async throws {
        let editor = try editor()
        editor.proxy.coordinator = editor.textView.delegate as? NativeTextViewCoordinator
        #expect(editor.proxy.textView === editor.textView)
        try grid(editor).focus(row: 1, column: 0)
        await editor.settle()
        #expect(editor.proxy.textView === (try cell(editor, 1, 0)))
    }

    @Test func theCellTakesTheHostsKeyboardBar() throws {
        let editor = try editor()
        let bar = UIView(frame: CGRect(x: 0, y: 0, width: 390, height: 44))
        editor.textView.inputAccessoryView = bar
        try grid(editor).focus(row: 1, column: 0)
        #expect(try cell(editor, 1, 0).inputAccessoryView === bar)
    }
}

@MainActor
@Suite("Fork — Live table grid focus on iOS", .serialized)
struct IOSTableGridFocusTests {
    @Observable final class Model {
        var text = "Before\n\n| a | b |\n|---|---|\n| 1 | 2 |\n"
        var focused = false
    }

    struct Host: View {
        @Bindable var model: Model
        var body: some View {
            var configuration = MarkdownEditorConfiguration.default
            configuration.liveTables = true
            return NativeTextViewWrapper(
                text: $model.text, configuration: configuration, fontName: UIFont.systemFont(ofSize: 17).fontName,
                fontSize: 17, documentId: "doc", isFocused: $model.focused
            )
        }
    }

    @Test func theFocusBindingStaysTrueWhileACellHasTheKeyboard() async throws {
        let model = Model()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = UIHostingController(rootView: Host(model: model))
        window.makeKeyAndVisible()
        IOSEditorHarness.settle(window)
        func find(_ view: UIView) -> NativeTextView? {
            if let textView = view as? NativeTextView, textView.tableCell == nil { return textView }
            for subview in view.subviews { if let textView = find(subview) { return textView } }
            return nil
        }
        let host = try #require(find(window))
        let grid = try #require(host.tableGrid(ordinal: 0))
        grid.focus(row: 1, column: 0)
        for _ in 0..<5 { try? await Task.sleep(for: .milliseconds(30)); window.layoutIfNeeded() }
        #expect(model.focused)
        #expect(host.focusedTableCell != nil)
        grid.focus(row: 1, column: 1)
        for _ in 0..<5 { try? await Task.sleep(for: .milliseconds(30)); window.layoutIfNeeded() }
        #expect(model.focused, "moving between cells keeps the binding")
        model.focused = false
        for _ in 0..<5 { try? await Task.sleep(for: .milliseconds(30)); window.layoutIfNeeded() }
        #expect(host.focusedTableCell == nil)
        #expect(!(try #require(grid.editor(row: 1, column: 1)).textView.isFirstResponder))
    }
}
#endif
