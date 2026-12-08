//
//  IOSTableScrollTests.swift
//  MarkdownEngineTests
//
//  Fork: a wide live table on iOS scrolls sideways in its own scroll view: by the least that shows a cell's caret,
//  never from a relayout, with its offset kept through edits and file switches; the page keeps its offset.
//

#if os(iOS)
import SwiftUI
import Testing
import UIKit
@testable import MarkdownEngine
@testable import MarkdownEngineSyntax

@MainActor
@Suite("Fork — Live table sideways scroll on iOS", .serialized)
struct IOSTableScrollTests {
    static let wide: String = {
        let columns = (0..<8).map { "column \($0) heading" }
        let cells = (0..<8).map { "cell \($0) words here" }
        return "Before\n\n| " + columns.joined(separator: " | ") + " |\n|" + String(repeating: "---|", count: 8)
            + "\n| " + cells.joined(separator: " | ") + " |\n\nAfter\n"
    }()

    private func editor(_ text: String = Self.wide) throws -> IOSEditorHarness {
        try IOSEditorHarness(text) { $0.liveTables = true }
    }

    private func overlay(_ editor: IOSEditorHarness) throws -> WideTableOverlay {
        try #require(editor.textView.wideTableOverlays[0])
    }

    private func grid(_ editor: IOSEditorHarness) throws -> TableGridView {
        try #require(editor.textView.tableGrid(ordinal: 0))
    }

    private func type(_ text: String, row: Int, column: Int, _ editor: IOSEditorHarness) async throws {
        let cell = try #require(try grid(editor).editor(row: row, column: column)?.textView)
        for character in text {
            if cell.delegate?.textView?(cell, shouldChangeTextIn: cell.selectedRange, replacementText: String(character)) ?? true {
                cell.insertText(String(character))
            }
        }
        await editor.settle()
    }

    /// The focused cell's caret in the overlay's visible frame: whether it shows.
    private func caretShows(_ editor: IOSEditorHarness) throws -> Bool {
        let overlay = try overlay(editor)
        let cell = try #require(editor.textView.focusedTableCell?.textView)
        let caret = try #require(cell.selectedTextRange?.end)
        let rect = cell.convert(cell.caretRect(for: caret), to: overlay)
        let visible = CGRect(x: overlay.contentOffset.x, y: 0, width: overlay.bounds.width, height: overlay.bounds.height)
        return visible.insetBy(dx: -1, dy: 0).contains(CGPoint(x: rect.midX, y: visible.midY))
    }

    @Test func aWideTableScrollsSidewaysInItsOwnScrollView() throws {
        let editor = try editor()
        let overlay = try overlay(editor)
        #expect(overlay.contentSize.width > overlay.bounds.width)
        #expect(overlay.horizontalOffset == 0)
    }

    @Test func focusingACellOffToTheRightScrollsByTheLeastThatShowsItsCaret() async throws {
        let editor = try editor()
        let overlay = try overlay(editor)
        let grid = try grid(editor)
        grid.focus(row: 1, column: 7)
        await editor.settle()
        #expect(overlay.horizontalOffset > 0)
        #expect(try caretShows(editor))
        // The least: the caret sits at the right edge, not scrolled past.
        let cell = try #require(editor.textView.focusedTableCell?.textView)
        let caret = cell.convert(cell.caretRect(for: try #require(cell.selectedTextRange?.end)), to: overlay)
        #expect(overlay.contentOffset.x + overlay.bounds.width - caret.maxX < 40)
    }

    @Test func typingInAVisibleCellKeepsTheTablesAndThePagesOffsets() async throws {
        let editor = try editor()
        let overlay = try overlay(editor)
        overlay.horizontalOffset = 120
        let grid = try grid(editor)
        // A cell whose caret shows at 120.
        let column = try #require((0..<8).first { column in
            let frame = grid.editor(row: 1, column: column)!.textView.convert(grid.editor(row: 1, column: column)!.textView.bounds, to: overlay)
            return frame.minX > overlay.contentOffset.x + 10 && frame.maxX < overlay.contentOffset.x + overlay.bounds.width - 10
        })
        grid.focus(row: 1, column: column)
        await editor.settle()
        let page = editor.textView.contentOffset
        let table = overlay.horizontalOffset
        try await type("abc", row: 1, column: column, editor)
        #expect(overlay.horizontalOffset == table)
        #expect(editor.textView.contentOffset == page)
    }

    @Test func aGrowingCellKeepsTheOffsets() async throws {
        let editor = try editor()
        let overlay = try overlay(editor)
        overlay.horizontalOffset = 80
        let grid = try grid(editor)
        let column = try #require((0..<8).first { column in
            let frame = grid.editor(row: 1, column: column)!.textView.convert(grid.editor(row: 1, column: column)!.textView.bounds, to: overlay)
            return frame.minX > overlay.contentOffset.x + 10 && frame.maxX < overlay.contentOffset.x + overlay.bounds.width - 10
        })
        grid.focus(row: 1, column: column, selection: NSRange(location: 0, length: 0))
        await editor.settle()
        let page = editor.textView.contentOffset
        let table = overlay.horizontalOffset
        let height = grid.layout.size.height
        try await type("\n\n\n", row: 1, column: column, editor)
        #expect(grid.layout.size.height > height)
        #expect(overlay.horizontalOffset == table)
        #expect(editor.textView.contentOffset == page)
        #expect(try overlay === self.overlay(editor), "the same scroll view")
    }
}

@MainActor
@Suite("Fork — Live table offsets across files on iOS", .serialized)
struct IOSTableScrollSwitchTests {
    @Observable final class Model {
        var documentId = "one"
        var text = IOSTableScrollTests.wide
    }

    struct Host: View {
        @Bindable var model: Model
        var body: some View {
            var configuration = MarkdownEditorConfiguration.default
            configuration.liveTables = true
            return NativeTextViewWrapper(
                text: $model.text, configuration: configuration, fontName: UIFont.systemFont(ofSize: 17).fontName,
                fontSize: 17, documentId: model.documentId
            )
        }
    }

    private func settle(_ window: UIWindow) async {
        for _ in 0..<5 { try? await Task.sleep(for: .milliseconds(30)); window.layoutIfNeeded() }
    }

    @Test func aTablesOffsetSurvivesAFileSwitchAndIsTheFilesOwn() async throws {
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
        try #require(host.wideTableOverlays[0]).horizontalOffset = 150
        model.documentId = "two"
        model.text = IOSTableScrollTests.wide.replacingOccurrences(of: "Before", with: "Other")
        await settle(window)
        #expect(try #require(host.wideTableOverlays[0]).horizontalOffset == 0, "another file's table starts at its left")
        model.documentId = "one"
        model.text = IOSTableScrollTests.wide
        await settle(window)
        #expect(abs(try #require(host.wideTableOverlays[0]).horizontalOffset - 150) < 1)
    }
}
#endif
