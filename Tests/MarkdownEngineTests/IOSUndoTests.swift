//
//  IOSUndoTests.swift
//  MarkdownEngineTests
//
//  Fork: undo on iOS walks back through the states typing went through.
//

#if os(iOS)
import SwiftUI
import Testing
import UIKit
@testable import MarkdownEngine

@MainActor
@Suite("Fork — iOS undo")
struct IOSUndoTests {
    /// Types each piece, recording the text after it, then undoes until nothing is left to undo:
    /// every state undo reaches is one typing went through, and the last is the start.
    private func typeThenUndo(_ start: String, _ pieces: [String]) async throws -> (states: [String], undone: [String]) {
        let editor = try IOSEditorHarness(start)
        editor.textView.selectedRange = NSRange(location: (start as NSString).length, length: 0)
        var states = [editor.textView.string]
        for piece in pieces {
            for character in piece {
                await editor.type(String(character))
                states.append(editor.textView.string)
            }
        }
        var undone: [String] = []
        let undoManager = try #require(editor.textView.undoManager)
        #expect(undoManager.canUndo, "typing left something to undo")
        while undoManager.canUndo, undone.count < 100 {
            undoManager.undo()
            await editor.settle()
            undone.append(editor.textView.string)
        }
        return (states, undone)
    }

    @Test func undoingALineBreakRestoresTheTextBeforeIt() async throws {
        let (states, undone) = try await typeThenUndo("", ["Hello", "\n", "World"])
        #expect(undone.allSatisfy(states.contains), "undo reached \(undone.filter { !states.contains($0) })")
        #expect(undone.last == "")
    }

    @Test func undoingAListContinuationRestoresTheTextBeforeIt() async throws {
        let (states, undone) = try await typeThenUndo("", ["- a", "\n", "b"])
        #expect(undone.allSatisfy(states.contains), "undo reached \(undone.filter { !states.contains($0) })")
        #expect(undone.last == "")
    }

    @Test func undoingADividerAndALineBreakRestoresTheTextBeforeThem() async throws {
        let (states, undone) = try await typeThenUndo("Para\n\n", ["---", "\n", "x"])
        #expect(undone.allSatisfy(states.contains), "undo reached \(undone.filter { !states.contains($0) })")
        #expect(undone.last == "Para\n\n")
    }

    @Observable final class Document {
        var id = "a"
        var text = ""
    }

    struct Host: View {
        @Bindable var document: Document
        var body: some View {
            NativeTextViewWrapper(text: $document.text, fontName: UIFont.systemFont(ofSize: 17).fontName, fontSize: 17,
                                  documentId: document.id)
        }
    }

    @Test func switchingDocumentsLeavesNothingToUndo() async throws {
        let document = Document()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = UIHostingController(rootView: Host(document: document))
        window.makeKeyAndVisible()
        IOSEditorHarness.settle(window)
        func find(_ view: UIView) -> NativeTextView? {
            if let textView = view as? NativeTextView { return textView }
            for subview in view.subviews { if let textView = find(subview) { return textView } }
            return nil
        }
        let textView = try #require(find(window))
        _ = textView.becomeFirstResponder()
        textView.insertText("abc")
        IOSEditorHarness.settle(window)
        #expect(textView.undoManager?.canUndo == true)

        document.id = "b"
        document.text = "Other"
        IOSEditorHarness.settle(window)
        #expect(textView.string == "Other" && textView.undoManager?.canUndo == false)
    }

    @Test func undoingAfterAParagraphRestoresTheTextBeforeIt() async throws {
        let (states, undone) = try await typeThenUndo("First line.\n", ["Some words, then more.", "\n", "Next"])
        #expect(undone.allSatisfy(states.contains), "undo reached \(undone.filter { !states.contains($0) })")
        #expect(undone.last == "First line.\n")
    }

    // MARK: The caret after the engine's own edits are undone

    private static let lines = "Boil water.\n- one\n" + String(repeating: "\nStir the pot.", count: 20)

    private func undo(_ editor: IOSEditorHarness) async throws {
        try #require(editor.textView.undoManager).undo()
        await editor.settle()
    }

    @Test func undoingAReplacementSelectsWhatItPutBack() async throws {
        let editor = try IOSEditorHarness(Self.lines)
        let range = (Self.lines as NSString).range(of: "water")
        editor.textView.selectedRange = range
        editor.proxy.type("milk")
        await editor.settle()
        try await undo(editor)
        #expect(editor.textView.string == Self.lines)
        #expect(editor.textView.selectedRange == range)
        try #require(editor.textView.undoManager).redo()
        await editor.settle()
        #expect(editor.textView.selectedRange == NSRange(location: range.location + 4, length: 0))
    }

    @Test func undoingAListContinuationPutsTheCaretBack() async throws {
        let editor = try IOSEditorHarness(Self.lines)
        let end = NSMaxRange((Self.lines as NSString).range(of: "- one"))
        editor.textView.selectedRange = NSRange(location: end, length: 0)
        await editor.type("\n")
        #expect(editor.textView.selectedRange == NSRange(location: end + 3, length: 0))
        try await undo(editor)
        #expect(editor.textView.string == Self.lines)
        #expect(editor.textView.selectedRange == NSRange(location: end, length: 0))
    }
}
#endif
