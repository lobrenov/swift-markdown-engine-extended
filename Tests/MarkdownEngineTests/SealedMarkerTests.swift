//
//  SealedMarkerTests.swift
//  MarkdownEngineTests
//
//  Fork: gutter layouts, sealed block markers, the text input hook, programmatic edits, gutter clicks and
//  restyling on a changed list style, through the hosted editor on both platforms. The render test writes each
//  layout as a PNG to MARKDOWN_ENGINE_RENDER_DIR (default: temp).
//

import Foundation
import SwiftUI
import Testing
@testable import MarkdownEngine

#if canImport(AppKit)
import AppKit
#else
import UIKit
#endif

/// Steps written `* N min: …` (label `N min`), untimed `*` steps (placeholder `– min`) and numbered steps.
private let steps: @Sendable (String, String) -> ListGutterPrefix? = { marker, content in
    if marker.first?.isNumber == true { return ListGutterPrefix(length: 0, label: marker) }
    guard marker == "*" else { return nil }
    let ns = content as NSString
    guard let match = try! NSRegularExpression(pattern: #"^(\d+) min: "#)
        .firstMatch(in: content, range: NSRange(location: 0, length: ns.length)) else {
        return ListGutterPrefix(length: 0, label: "– min", isPlaceholder: true)
    }
    return ListGutterPrefix(length: match.range.length, label: "\(ns.substring(with: match.range(at: 1))) min")
}

private func sealedConfiguration(_ layout: ListGutterLayout = .indent(64)) -> MarkdownEditorConfiguration {
    var configuration = MarkdownEditorConfiguration.default
    configuration.textInsets = TextInsets(leading: layout == .margin ? 90 : 16, trailing: 16, vertical: 12)
    configuration.lists.gutterPrefix = steps
    configuration.lists.gutterLayout = layout
    configuration.lists.gutterLabelFontScale = 12.0 / 17
    configuration.lists.gutterLabelFontWeight = .semibold
    configuration.lists.gutterLabelGap = 8
    configuration.lists.firstLevelIndent = 0
    configuration.lists.indentPerLevel = 20
    configuration.lists.bulletContentIndent = 20
    configuration.lists.sealsGutterPrefixes = true
    configuration.lists.sealsBulletMarkers = true
    configuration.headings.sealsMarkers = true
    configuration.headings.fontMultipliers = [19, 17, 15, 14, 13, 12].map { $0 / 17 }
    return configuration
}

@MainActor @Observable
private final class Model {
    var text: String
    var configuration: MarkdownEditorConfiguration
    @ObservationIgnored var input: ((EditorTextInput) -> EditorTextEdit?)?
    @ObservationIgnored var clicks: [ListGutterClick] = []
    @ObservationIgnored var takesClicks = false
    @ObservationIgnored var caretChanges = 0
    @ObservationIgnored let proxy = SlashCommandProxy()

    init(_ text: String, _ configuration: MarkdownEditorConfiguration) {
        self.text = text
        self.configuration = configuration
    }
}

private struct Host: View {
    @Bindable var model: Model

    var body: some View {
        NativeTextViewWrapper(
            text: $model.text,
            configuration: model.configuration,
            fontName: PlatformFont.systemFont(ofSize: 17).fontName,
            fontSize: 17,
            documentId: "doc",
            slashCommandProxy: model.proxy,
            onTextInput: { model.input?($0) },
            onGutterClick: model.takesClicks ? { model.clicks.append($0) } : nil,
            onCaretChange: { model.caretChanges += 1 }
        )
    }
}

@MainActor
private final class Editor {
    let model: Model
    let textView: NativeTextView
    #if canImport(AppKit)
    let window: NSWindow
    #else
    let window: UIWindow
    #endif

    init(_ text: String, _ configuration: MarkdownEditorConfiguration = sealedConfiguration(),
         width: CGFloat = 390, takesClicks: Bool = false) throws {
        let model = Model(text, configuration)
        model.takesClicks = takesClicks
        self.model = model
        #if canImport(AppKit)
        _ = NSApplication.shared
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 800),
                          styleMask: [.titled], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = NSHostingView(rootView: Host(model: model))
        #else
        window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: 844))
        window.overrideUserInterfaceStyle = .light
        window.rootViewController = UIHostingController(rootView: Host(model: model))
        window.makeKeyAndVisible()
        #endif
        func find(_ view: PlatformView) -> NativeTextView? {
            if let textView = view as? NativeTextView { return textView }
            return view.subviews.lazy.compactMap(find).first
        }
        Self.spin(window)
        #if canImport(AppKit)
        textView = try #require(find(window.contentView!))
        window.makeFirstResponder(textView)
        #else
        textView = try #require(find(window))
        textView.becomeFirstResponder()
        #endif
        settle()
    }

    private static func spin(_ window: AnyObject) {
        for _ in 0..<4 {
            #if canImport(AppKit)
            (window as? NSWindow)?.layoutIfNeeded()
            #else
            (window as? UIWindow)?.layoutIfNeeded()
            #endif
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
    }

    func settle() {
        Self.spin(window)
        textView.textLayoutManager.map { $0.ensureLayout(for: $0.documentRange) }
    }

    var text: String { textView.string }
    var selection: NSRange { textView.currentSelectedRange }

    func at(_ needle: String, after: Bool = false) -> Int {
        let range = (text as NSString).range(of: needle)
        return after ? NSMaxRange(range) : range.location
    }

    func select(_ location: Int, _ length: Int = 0) {
        textView.setSelectedRange(NSRange(location: location, length: length))
        settle()
    }

    func type(_ typed: String) {
        #if canImport(AppKit)
        textView.insertText(typed, replacementRange: textView.selectedRange())
        #else
        let range = textView.selectedRange
        if textView.delegate?.textView?(textView, shouldChangeTextIn: range, replacementText: typed) ?? true {
            textView.insertText(typed)
        }
        #endif
        settle()
    }

    func returnKey() {
        #if canImport(AppKit)
        textView.insertNewline(nil)
        settle()
        #else
        type("\n")
        #endif
    }

    func backspace() {
        #if canImport(AppKit)
        textView.deleteBackward(nil)
        #else
        var range = textView.selectedRange
        if range.length == 0 { range = NSRange(location: range.location - 1, length: 1) }
        if textView.delegate?.textView?(textView, shouldChangeTextIn: range, replacementText: "") ?? true {
            textView.deleteBackward()
        }
        #endif
        settle()
    }

    enum Arrow { case left, shiftLeft, shiftRight }

    /// The arrow key where the editor takes it; false where the text view would.
    @discardableResult
    func arrow(_ arrow: Arrow) -> Bool {
        defer { settle() }
        #if canImport(AppKit)
        let selector = switch arrow {
        case .left: #selector(NSResponder.moveLeft(_:))
        case .shiftLeft: #selector(NSResponder.moveLeftAndModifySelection(_:))
        case .shiftRight: #selector(NSResponder.moveRightAndModifySelection(_:))
        }
        textView.doCommand(by: selector)
        return true
        #else
        let input = arrow == .shiftRight ? UIKeyCommand.inputRightArrow : UIKeyCommand.inputLeftArrow
        let flags: UIKeyModifierFlags = arrow == .left ? [] : .shift
        guard let command = textView.keyCommands?.first(where: { $0.input == input && $0.modifierFlags == flags })
        else { return false }
        textView.sealedArrow(command)
        return true
        #endif
    }

    /// An ungrouped undo manager groups by run loop turn, which `settle` provides.
    func undo() {
        textView.undoManager?.undo()
        settle()
    }

    func redo() {
        textView.undoManager?.redo()
        settle()
    }

    /// A character's line: its x in the text container, and the line's baseline and height in the document.
    func position(_ location: Int) throws -> (x: CGFloat, baseline: CGFloat, height: CGFloat) {
        let manager = try #require(textView.textLayoutManager)
        manager.ensureLayout(for: manager.documentRange)
        var found: (CGFloat, CGFloat, CGFloat)?
        manager.enumerateTextLayoutFragments(from: manager.documentRange.location, options: [.ensuresLayout]) { fragment in
            let start = manager.offset(from: manager.documentRange.location, to: fragment.rangeInElement.location)
            for line in fragment.textLineFragments {
                let local = location - start
                let range = line.characterRange
                let isLast = line === fragment.textLineFragments.last
                    && local == NSMaxRange(range) && location == (self.text as NSString).length
                if NSLocationInRange(local, range) || isLast {
                    let origin = fragment.layoutFragmentFrame.origin
                    found = (origin.x + line.typographicBounds.minX + line.locationForCharacter(at: local).x,
                             origin.y + line.typographicBounds.minY + line.glyphOrigin.y,
                             line.typographicBounds.height)
                    return false
                }
            }
            return true
        }
        let result = try #require(found, "no line at \(location)")
        return result
    }

    /// The baselines of every line, in order.
    func baselines() -> [CGFloat] {
        guard let manager = textView.textLayoutManager else { return [] }
        manager.ensureLayout(for: manager.documentRange)
        var result: [CGFloat] = []
        manager.enumerateTextLayoutFragments(from: manager.documentRange.location, options: [.ensuresLayout]) { fragment in
            for line in fragment.textLineFragments where line.characterRange.length > 0 {
                result.append((fragment.layoutFragmentFrame.minY + line.typographicBounds.minY + line.glyphOrigin.y))
            }
            return true
        }
        return result
    }

    /// Each line's top and height.
    func lineFrames() -> [CGRect] {
        guard let manager = textView.textLayoutManager else { return [] }
        manager.ensureLayout(for: manager.documentRange)
        var result: [CGRect] = []
        manager.enumerateTextLayoutFragments(from: manager.documentRange.location, options: [.ensuresLayout]) { fragment in
            for line in fragment.textLineFragments where line.characterRange.length > 0 {
                result.append(CGRect(x: 0, y: fragment.layoutFragmentFrame.minY + line.typographicBounds.minY,
                                     width: 0, height: line.typographicBounds.height))
            }
            return true
        }
        return result
    }

    func lineIndex(_ location: Int) -> Int {
        (text as NSString).substring(to: location).components(separatedBy: "\n").count - 1
    }

    /// The pixel rows with ink where the label of the `line`th line draws.
    func gutterInk(above: Bool, line: Int) throws -> [Int] {
        let frames = lineFrames()
        let frame = frames[min(line, frames.count - 1)]
        let origin = textView.textContainerOrigin
        let rect = above ? CGRect(x: origin.x, y: origin.y + frame.minY - 18, width: 100, height: 16)
            : CGRect(x: max(0, origin.x - 80), y: origin.y + frame.minY, width: min(80, origin.x) + 40, height: frame.height)
        let image = try snapshot()
        let scale = CGFloat(image.width) / textView.bounds.width
        let data = try #require(image.dataProvider?.data) as Data
        let bytes = image.bitsPerPixel / 8
        var rows: [Int] = []
        for y in Int(rect.minY * scale)..<min(image.height, Int(rect.maxY * scale)) {
            let first = data[0..<bytes]
            // Left of where the text starts.
            let right = above ? rect.maxX : textView.textContainerOrigin.x + (textView.configuration.lists.gutterLayout == .margin ? -2 : 56)
            for x in Int(rect.minX * scale)..<min(image.width, Int(right * scale)) {
                let offset = y * image.bytesPerRow + x * bytes
                if data[offset..<offset + bytes] != first { rows.append(y); break }
            }
        }
        return rows
    }

    func snapshot() throws -> CGImage {
        #if canImport(AppKit)
        textView.drawsBackground = true
        textView.backgroundColor = .white
        textView.insertionPointColor = .clear
        let representation = try #require(textView.bitmapImageRepForCachingDisplay(in: textView.bounds))
        textView.cacheDisplay(in: textView.bounds, to: representation)
        return try #require(representation.cgImage)
        #else
        textView.backgroundColor = .white
        textView.tintColor = .clear
        let image = UIGraphicsImageRenderer(bounds: textView.bounds).image { context in
            UIColor.white.setFill()
            context.fill(textView.bounds)
            textView.layer.render(in: context.cgContext)
        }
        return try #require(image.cgImage)
        #endif
    }

    func label(_ needle: String) -> String? {
        textView.optionalTextStorage?.label(at: at(needle))
    }
}

private extension NSTextStorage {
    func label(at location: Int) -> String? { attribute(.listGutterLabel, at: location, effectiveRange: nil) as? String }
}

private extension NSTextLayoutManager {
    func offset(from: any NSTextLocation, to: any NSTextLocation) -> Int {
        textContentManager?.offset(from: from, to: to) ?? 0
    }
}

private let sample = """
Intro prose that is long enough to wrap onto a second line on a phone screen.

## Sauce
* 0 min: Put a large pot of salted water on to boil, then soften the onion.
  A continuation line.
  - a nested bullet that is also long enough to wrap onto another line
* 100 min: Serve.
* Untimed step.

- an ordinary bullet
"""

@MainActor
@Suite("Fork — sealed markers", .serialized)
struct SealedMarkerTests {

    // MARK: Layout

    @Test("indented steps share one column with their continuation and nested lines")
    func indentLayout() throws {
        let editor = try Editor(sample)
        for needle in ["Put a", "A continuation", "- a nested", "Serve.", "Untimed"] {
            #expect(abs(try editor.position(editor.at(needle)).x - 64) < 1, "\(needle)")
        }
        let nested = try editor.position(editor.at("a nested")).x
        #expect(abs(nested - 84) < 1, "\(nested)")
        for needle in ["Intro", "Sauce", "- an ordinary"] {
            #expect(abs(try editor.position(editor.at(needle)).x) < 1, "\(needle)")
        }
        let ordinary = try editor.position(editor.at("an ordinary")).x
        #expect(abs(ordinary - 20) < 1, "\(ordinary)")
        // The wrapped part of the first step.
        let wrapped = try editor.position(editor.at("onion"))
        #expect(wrapped.baseline > (try editor.position(editor.at("Put a"))).baseline)
        #expect(wrapped.x >= 63)
        #expect(editor.label("* 100") == "100 min")
        #expect(editor.textView.optionalTextStorage?.attribute(.listGutterPlaceholder, at: editor.at("* Untimed"),
                                                               effectiveRange: nil) != nil)
    }

    @Test("in the margin, the lines of a step align with its text")
    func marginLayout() throws {
        let editor = try Editor(sample, sealedConfiguration(.margin), width: 600)
        for needle in ["Put a", "A continuation", "- a nested", "Serve."] {
            #expect(abs(try editor.position(editor.at(needle)).x) < 1, "\(needle)")
        }
    }

    @Test("tabs indenting a step's lines take no width")
    func tabsCollapse() throws {
        let editor = try Editor("* 5 min: Boil.\n\tMore.\n\t- nested\n")
        #expect(abs(try editor.position(editor.at("More")).x - 64) < 1)
        #expect(abs(try editor.position(editor.at("- nested")).x - 64) < 1)
    }

    @Test("above, the label takes a line over the step, the document's first included")
    func aboveLayout() throws {
        let editor = try Editor("* 5 min: Boil.\n* 6 min: Stir.\n", sealedConfiguration(.above))
        let reserve = editor.textView.configuration.lists.gutterLabelReserve(base: editor.textView.baseFont)
        #expect(abs(try editor.position(editor.at("Boil")).x) < 1)
        let gap = try editor.position(editor.at("Stir")).baseline - editor.position(editor.at("Boil")).baseline
        #expect(gap > reserve + 17)
        #expect(editor.textView.leadingCalloutPadding == reserve)
    }

    @Test("typing the first letter of an empty item or heading moves no line", arguments: [
        ("Intro.\n\n* 5 min: ", ListGutterLayout.indent(64)), ("Intro.\n\n* 5 min: \nAfter.", .indent(64)),
        ("Intro.\n\n* ", .indent(64)), ("Intro.\n\n## ", .indent(64)), ("Intro.\n\n## \n\nAfter.", .indent(64)),
        ("Intro.\n\n- ", .indent(64)), ("Intro.\n\n1. ", .indent(64)), ("Intro.\n\n* 5 min: ", .margin),
        ("Intro.\n\n* 5 min: ", .above), ("* ", .above),
    ])
    func noJump(text: String, layout: ListGutterLayout) throws {
        let editor = try Editor(text, sealedConfiguration(layout))
        let marker = (text as NSString).range(of: #"(?m)^(\* (5 min: )?|## |- |1\. )"#, options: .regularExpression)
        editor.select(NSMaxRange(marker))
        #expect(editor.selection.location == NSMaxRange(marker))
        let line = editor.lineIndex(NSMaxRange(marker))
        let others = { (baselines: [CGFloat]) in baselines.enumerated().filter { $0.offset != line }.map(\.element) }
        let before = editor.baselines()
        let tops = editor.lineFrames()
        let labelled = text.contains("* ") || text.contains("1. ")
        let gutterBefore = try editor.gutterInk(above: layout == .above, line: line)
        let caretBefore = editor.caretRect
        let insetBefore = editor.textView.textContainerOrigin
        editor.type("H")
        #expect(editor.text.contains("H"))
        #expect(tops == editor.lineFrames())
        for (a, b) in zip(others(before), others(editor.baselines())) { #expect(abs(a - b) < 0.6) }
        let gutterAfter = try editor.gutterInk(above: layout == .above, line: line)
        if labelled {
            #expect(!gutterBefore.isEmpty)
            #expect(gutterAfter == gutterBefore, "\(gutterBefore) \(gutterAfter)")
        }
        #expect(editor.textView.textContainerOrigin == insetBefore)
        let typed = try editor.position(NSMaxRange(marker))
        #expect(abs(typed.x - caretBefore.midX) < 1.6, "\(typed.x) \(caretBefore)")
    }

    // MARK: Sealed caret

    private static let two = "Intro.\n* 5 min: Boil.\n* 10 min: Stir.\n## Sauce\n- salt"

    @Test("a caret in a sealed run goes to the text, and the run stays hidden")
    func snaps() throws {
        let editor = try Editor(Self.two)
        for (needle, content) in [("* 5", "Boil"), ("## ", "Sauce"), ("- salt", "salt")] {
            let start = editor.at(needle), end = editor.at(content)
            for location in [start, start + 1, end - 1, end] {
                editor.select(0)
                editor.select(location)
                #expect(editor.selection == NSRange(location: end, length: 0), "\(needle) \(location)")
            }
        }
        editor.select(editor.at("Boil"))
        #expect(editor.label("* 5") == "5 min")
    }

    @Test("a selection leaves sealed runs; whole lines stay selected as they are")
    func selections() throws {
        let editor = try Editor(Self.two)
        editor.select(editor.at("* 5") + 2, editor.at("oil") - editor.at("* 5") - 2)
        #expect(editor.selection == NSRange(location: editor.at("Boil"), length: 1))
        editor.select(0, (Self.two as NSString).length)
        #expect(editor.selection.length == (Self.two as NSString).length)
        #expect(editor.label("* 5") == "5 min")
        let line = NSRange(location: editor.at("* 5"), length: editor.at("* 10") - editor.at("* 5"))
        editor.select(line.location, line.length)
        #expect(editor.selection == line)
    }

    @Test("copying from an item's text over several lines takes its marker")
    func copies() throws {
        let editor = try Editor(Self.two)
        let coordinator = try #require(editor.textView.delegate as? NativeTextViewCoordinator)
        let start = editor.at("Boil"), end = editor.at("Stir", after: true)
        let range = coordinator.copyRange(for: NSRange(location: start, length: end - start), in: editor.textView)
        #expect((editor.text as NSString).substring(with: range) == "* 5 min: Boil.\n* 10 min: Stir")
        let one = NSRange(location: start, length: 4)
        #expect(coordinator.copyRange(for: one, in: editor.textView) == one)
    }

    @Test("← from an item's text goes to the line above; ⇧ arrows step over the marker")
    func arrows() throws {
        let editor = try Editor(Self.two)
        editor.select(editor.at("Stir"))
        #expect(editor.arrow(.left))
        #expect(editor.selection == NSRange(location: editor.at("Boil.", after: true), length: 0))
        editor.select(editor.at("Stir"))
        editor.arrow(.shiftLeft)
        #expect(editor.selection == NSRange(location: editor.at("Boil.", after: true), length: editor.at("Stir") - editor.at("Boil.", after: true)))
        editor.select(editor.at("Boil"), editor.at("* 10") - editor.at("Boil"))
        editor.arrow(.shiftRight)
        #expect(editor.selection == NSRange(location: editor.at("Boil"), length: editor.at("Stir") - editor.at("Boil")))
    }

    @Test("a caret left in a sealed run by loading is moved to the text")
    func snapsOnLoad() throws {
        let editor = try Editor("* 5 min: Boil.")
        editor.select(0)
        editor.type("A")
        #expect(editor.text == "* 5 min: ABoil.")
    }

    // MARK: Sealed edits

    @Test("Backspace at the start of an item's text removes its marker, as one undo step",
          arguments: [("* 5", "Boil"), ("## ", "Sauce"), ("- salt", "salt")])
    func backspaceAtStart(needle: String, content: String) throws {
        let editor = try Editor(Self.two)
        editor.select(editor.at(content))
        let start = editor.at(needle), end = editor.at(content)
        editor.backspace()
        #expect(editor.text == (Self.two as NSString).replacingCharacters(in: NSRange(location: start, length: end - start), with: ""))
        #expect(editor.selection == NSRange(location: start, length: 0))
        editor.undo()
        #expect(editor.text == Self.two)
    }

    @Test("Backspace at the start of a continuation line joins it to the line above")
    func backspaceJoins() throws {
        let editor = try Editor("* 5 min: Boil\n  then stir.")
        editor.select(editor.at("then"))
        editor.backspace()
        #expect(editor.text == "* 5 min: Boil then stir.")
    }

    @Test("deleting the line break before an item takes its marker")
    func joiningTakesMarker() throws {
        let editor = try Editor(Self.two)
        let breakAt = editor.at("* 10") - 1
        let coordinator = try #require(editor.textView.delegate as? NativeTextViewCoordinator)
        #expect(!coordinator.shouldChangeText(in: editor.textView, affectedCharRange: NSRange(location: breakAt, length: 1),
                                              replacementString: ""))
        editor.settle()
        #expect(editor.text.contains("Boil.Stir."))
    }

    @Test("a delete back past an item's start stops at its text")
    func deleteBackStops() throws {
        let editor = try Editor(Self.two)
        editor.select(editor.at("Boil.", after: true))
        let coordinator = try #require(editor.textView.delegate as? NativeTextViewCoordinator)
        let range = NSRange(location: editor.at("* 5"), length: editor.selection.location - editor.at("* 5"))
        #expect(!coordinator.shouldChangeText(in: editor.textView, affectedCharRange: range, replacementString: ""))
        editor.settle()
        #expect(editor.text == Self.two.replacingOccurrences(of: "Boil.", with: ""))
    }

    @Test("marked text composes at an item's start, past the hook and the snapping")
    func markedText() throws {
        let editor = try Editor("* 5 min: ")
        var inputs = 0
        editor.model.input = { _ in inputs += 1; return nil }
        editor.settle()
        editor.select((editor.text as NSString).length)
        #if canImport(AppKit)
        let none = NSRange(location: NSNotFound, length: 0)
        editor.textView.setMarkedText("に", selectedRange: NSRange(location: 1, length: 0), replacementRange: none)
        let first = inputs
        editor.textView.setMarkedText("にほ", selectedRange: NSRange(location: 2, length: 0), replacementRange: none)
        #expect(inputs == first)
        #else
        editor.textView.setMarkedText("に", selectedRange: NSRange(location: 1, length: 0))
        editor.textView.setMarkedText("にほ", selectedRange: NSRange(location: 2, length: 0))
        #endif
        editor.textView.unmarkText()
        editor.settle()
        #expect(editor.text == "* 5 min: にほ")
        #expect(editor.label("* 5") == "5 min")
    }

    @Test("a typed marker converts at its space and stays converted")
    func converts() throws {
        let editor = try Editor("Intro.\n\n")
        editor.select((editor.text as NSString).length)
        editor.type("*")
        editor.type(" ")
        #expect(editor.label("* ") == "– min")
        editor.type("a")
        #expect(editor.label("* ") == "– min")
    }

    // MARK: Hook and programmatic edits

    /// Lets the editor publish its text to the binding.
    private func publish(_ editor: Editor) async throws {
        try await Task.sleep(for: .milliseconds(100))
        editor.settle()
    }

    @Test("the input hook's edit replaces the keystroke, as one undo step, before list continuation")
    func hook() async throws {
        let editor = try Editor("* 5 min: Boil.")
        var kinds: [EditorTextInput.Kind] = []
        editor.model.input = { input in
            kinds.append(input.kind)
            guard input.kind == .newline else { return nil }
            let insert = "\n* 10 min: "
            return EditorTextEdit(range: input.range, replacement: insert,
                                  selection: NSRange(location: input.range.location + insert.utf16.count, length: 0),
                                  actionName: "New Step")
        }
        editor.settle()
        editor.select((editor.text as NSString).length)
        editor.returnKey()
        try await publish(editor)
        #expect(editor.text == "* 5 min: Boil.\n* 10 min: ")
        #expect(editor.model.text == editor.text)
        #expect(editor.selection.location == (editor.text as NSString).length)
        #expect(editor.textView.undoManager?.undoActionName == "New Step")
        editor.undo()
        #expect(editor.text == "* 5 min: Boil.")
        #expect(editor.selection == NSRange(location: (editor.text as NSString).length, length: 0))
        editor.redo()
        #expect(editor.text == "* 5 min: Boil.\n* 10 min: ")
        #expect(editor.selection == NSRange(location: (editor.text as NSString).length, length: 0))
        #expect(kinds == [.newline])
        editor.type("a")
        editor.backspace()
        #expect(kinds == [.newline, .insertion, .backspace])
    }

    @Test("a programmatic edit is one undo step and keeps a link's alias in the text it keeps")
    func programmaticEdit() async throws {
        let editor = try Editor("1. Add [[Stock|abc]].\n2. Stir.")
        #expect(editor.text == "1. Add [[Stock]].\n2. Stir.")
        let range = NSRange(location: 0, length: (editor.text as NSString).length)
        #expect(editor.model.proxy.apply(EditorTextEdit(range: range, replacement: "1. Boil.\n2. Add [[Stock]].\n3. Stir.",
                                                        actionName: "Add Step")))
        try await publish(editor)
        #expect(editor.text == "1. Boil.\n2. Add [[Stock]].\n3. Stir.")
        #expect(editor.model.text == "1. Boil.\n2. Add [[Stock|abc]].\n3. Stir.")
        #expect(editor.textView.undoManager?.undoActionName == "Add Step")
        editor.undo()
        try await publish(editor)
        #expect(editor.model.text == "1. Add [[Stock|abc]].\n2. Stir.")
    }

    @Test("the embedder's own change skips the input hook, and the caret callback follows the selection")
    func embedderEdit() async throws {
        let editor = try Editor("* 5 min: Boil.")
        var asked = 0
        editor.model.input = { _ in
            asked += 1
            return nil
        }
        editor.settle()
        editor.select((editor.text as NSString).length)
        let changes = editor.model.caretChanges
        editor.model.proxy.performEdit { editor.type("!") }
        #expect(asked == 0)
        #expect(editor.text == "* 5 min: Boil.!")
        editor.select(editor.at("Boil"))
        try await publish(editor)
        #expect(editor.model.caretChanges > changes)
    }

    #if os(macOS)
    @Test("undoing the embedder's own change puts the caret back where it was")
    func embedderEditUndo() async throws {
        let editor = try Editor("* 5 min: Boil.")
        editor.select(editor.at("Boil"))
        let before = editor.selection
        editor.model.proxy.performEdit {
            let range = NSRange(location: (editor.text as NSString).length, length: 0)
            guard editor.textView.shouldChangeText(in: range, replacementString: "\nStir") else { return }
            editor.textView.textStorage?.replaceCharacters(in: range, with: "\nStir")
            editor.textView.didChangeText()
            editor.textView.setSelectedRange(NSRange(location: (editor.text as NSString).length, length: 0))
        }
        try await publish(editor)
        let after = editor.selection
        editor.undo()
        try await publish(editor)
        #expect(editor.text == "* 5 min: Boil.")
        #expect(editor.selection == before)
        editor.redo()
        try await publish(editor)
        #expect(editor.selection == after)
    }
    #endif

    // MARK: Gutter clicks and restyling

    @Test("a click in the gutter beside a label puts the caret at the start of the text",
          arguments: [ListGutterLayout.margin, .indent(64)])
    func gutterBesideLabel(layout: ListGutterLayout) throws {
        let editor = try Editor("Intro.\n\n* 5 min: Boil.", sealedConfiguration(layout), takesClicks: true)
        let content = try editor.position(editor.at("Boil"))
        let hit = try #require(editor.textView.listGutterHit(at: CGPoint(x: content.x - 2, y: content.baseline - 5)))
        #expect(!editor.textView.sendGutterClick(hit))
        #expect(hit.caret == editor.at("Boil"))
    }

    @Test("a click on a label reports the item and where the label is", arguments: [
        ListGutterLayout.margin, .indent(64), .above,
    ])
    func gutterClick(layout: ListGutterLayout) throws {
        let editor = try Editor("Intro.\n\n* 5 min: Boil.", sealedConfiguration(layout), takesClicks: true)
        let content = try editor.position(editor.at("Boil"))
        let point = layout == .above ? CGPoint(x: 10, y: content.baseline - 24) : CGPoint(x: content.x - 20, y: content.baseline - 5)
        let hit = try #require(editor.textView.listGutterHit(at: point))
        #expect(editor.textView.sendGutterClick(hit))
        let click = try #require(editor.model.clicks.first)
        #expect(click.location == editor.at("* 5"))
        #expect(click.label == "5 min")
        #expect(click.rect.width > 10 && click.anchorRect.width > 10)
        let origin = editor.textView.textContainerOrigin
        if layout == .above {
            #expect(click.rect.maxY <= content.baseline - 10 + origin.y)
        } else {
            #expect(abs(click.rect.maxX - (content.x + origin.x - 8)) < 1)
        }
    }

    @Test("a changed list style restyles the same editor, keeping undo")
    func restyles() throws {
        let editor = try Editor("Intro.\n\n* 5 min: Boil.")
        editor.select((editor.text as NSString).length)
        editor.type("!")
        let view = editor.textView
        editor.model.configuration = sealedConfiguration(.above)
        editor.settle()
        #expect(view === editor.textView)
        #expect(abs(try editor.position(editor.at("Boil")).x) < 1)
        editor.undo()
        #expect(editor.text == "Intro.\n\n* 5 min: Boil.")
    }

    #if os(iOS)
    @Test("the keyboard capitalises words at an item's start, and sentences away from it")
    func capitals() throws {
        let editor = try Editor("Intro.\n\n* 5 min: ")
        editor.select((editor.text as NSString).length)
        #expect(editor.textView.autocapitalizationType == .words)
        editor.type("B")
        #expect(editor.textView.autocapitalizationType == .sentences)
    }
    #endif

    // MARK: Review findings

    /// Gives the editor a pasteboard of its own: the general one is the user's clipboard.
    private func privatePasteboard(_ editor: Editor) throws {
        #if canImport(AppKit)
        editor.textView.pasteboard = NSPasteboard(name: NSPasteboard.Name("sealed-\(UUID().uuidString)"))
        #else
        editor.textView.pasteboard = try #require(UIPasteboard.withUniqueName())
        #endif
    }

    /// Deletes back a word, or to the line's start, as ⌥⌫ and ⌘⌫ do.
    private func deleteBack(_ editor: Editor, toLineStart: Bool) {
        #if canImport(AppKit)
        if toLineStart { editor.textView.deleteToBeginningOfLine(nil) } else { editor.textView.deleteWordBackward(nil) }
        #else
        let caret = editor.selection.location
        let line = (editor.text as NSString).lineRange(for: NSRange(location: caret, length: 0)).location
        let start = toLineStart ? line : max(line, caret - 5)
        let range = NSRange(location: start, length: caret - start)
        if editor.textView.delegate?.textView?(editor.textView, shouldChangeTextIn: range, replacementText: "") ?? true {
            editor.textView.textStorage.replaceCharacters(in: range, with: "")
        }
        #endif
        editor.settle()
    }

    @Test("⌥⌫ and ⌘⌫ at an item's start remove the marker as Backspace does",
          arguments: [("* 5", "Boil", false), ("## ", "Sauce", false), ("- salt", "salt", false), ("* 5", "Boil", true)])
    func wordBackspace(needle: String, content: String, toLineStart: Bool) throws {
        let editor = try Editor(Self.two)
        editor.select(editor.at(content))
        let expected = (Self.two as NSString).replacingCharacters(
            in: NSRange(location: editor.at(needle), length: editor.at(content) - editor.at(needle)), with: "")
        deleteBack(editor, toLineStart: toLineStart)
        #expect(editor.text == expected)
    }

    @Test("⌥⌫ at an item's start goes to the input hook as a Backspace")
    func wordBackspaceHook() throws {
        let editor = try Editor(Self.two)
        var kinds: [EditorTextInput.Kind] = []
        editor.model.input = { input in
            kinds.append(input.kind)
            return EditorTextEdit(range: NSRange(location: 0, length: 0), replacement: "joined ")
        }
        editor.settle()
        editor.select(editor.at("Boil"))
        deleteBack(editor, toLineStart: false)
        #expect(kinds == [.backspace])
        #expect(editor.text == "joined " + Self.two)
    }

    private enum PasteHook: CaseIterable { case none, declines, takes }

    private func hook(_ editor: Editor, _ behaviour: PasteHook, calls: @escaping () -> Void) {
        if behaviour != .none {
            editor.model.input = { input in
                calls()
                return behaviour == .takes
                    ? EditorTextEdit(range: input.range, replacement: input.replacement,
                                     selection: NSRange(location: input.range.location + input.replacement.utf16.count, length: 0))
                    : nil
            }
        }
        editor.settle()
    }

    @Test("copying from an item's text and pasting over it leaves one marker", arguments: 0..<3)
    func copyPaste(behaviour: Int) throws {
        let editor = try Editor(Self.two)
        try privatePasteboard(editor)
        var calls = 0
        hook(editor, PasteHook.allCases[behaviour]) { calls += 1 }
        let start = editor.at("Boil"), end = editor.at("Stir.", after: true)
        editor.select(start, end - start)
        editor.textView.copy(nil)
        editor.textView.paste(nil)
        editor.settle()
        #expect(editor.text == Self.two)
        #expect(calls == (behaviour == 0 ? 0 : 1))
    }

    @Test("cutting from an item's text and pasting it back leaves one marker", arguments: 0..<3)
    func cutPaste(behaviour: Int) throws {
        let editor = try Editor(Self.two)
        try privatePasteboard(editor)
        var calls = 0
        hook(editor, PasteHook.allCases[behaviour]) { calls += 1 }
        let start = editor.at("Boil"), end = editor.at("Stir.", after: true)
        editor.select(start, end - start)
        editor.textView.cut(nil)
        editor.settle()
        calls = 0
        editor.textView.paste(nil)
        editor.settle()
        #expect(editor.text == Self.two)
        #expect(calls == (behaviour == 0 ? 0 : 1))
    }

    @Test("pasting copied text with a link goes past the hook and the guard, keeping its id", arguments: 0..<2)
    func linkPaste(behaviour: Int) async throws {
        let source = "* 5 min: Add [[Stock|abc]].\n* 10 min: Stir."
        let editor = try Editor(source)
        try privatePasteboard(editor)
        var calls = 0
        hook(editor, PasteHook.allCases[behaviour]) { calls += 1 }
        let start = editor.at("Add"), end = editor.at("Stir.", after: true)
        editor.select(start, end - start)
        editor.textView.copy(nil)
        editor.textView.paste(nil)
        try await publish(editor)
        #expect(editor.model.text == source)
        #expect(calls == behaviour)
    }

    @Test("typing over a selection through a line break keeps the break before an item",
          arguments: [("* 5", "X"), ("oil.", "* 5 min: BX")])
    func typesOverLineBreak(from: String, line: String) throws {
        let editor = try Editor(Self.two)
        editor.select(editor.at(from), editor.at("* 10") - editor.at(from))
        editor.type("X")
        #expect(editor.text == "Intro.\n\(line)\n* 10 min: Stir.\n## Sauce\n- salt")
    }

    @Test("composing over a selection through a line break keeps the break before an item", arguments: ["* 5", "oil."])
    func composesOverLineBreak(from: String) throws {
        let editor = try Editor(Self.two)
        var calls = 0
        editor.model.input = { _ in calls += 1; return nil }
        editor.settle()
        editor.select(editor.at(from), editor.at("* 10") - editor.at(from))
        #if canImport(AppKit)
        let none = NSRange(location: NSNotFound, length: 0)
        editor.textView.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0), replacementRange: none)
        #else
        editor.textView.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0))
        #endif
        #expect(calls == 0)
        editor.textView.unmarkText()
        editor.settle()
        #expect(editor.text.contains("か\n* 10 min: Stir."), "\(editor.text)")
    }

    @Test("⇧← after ⇧→ shrinks a selection from an item's start")
    func shrinksSelection() throws {
        let editor = try Editor(Self.two)
        let start = editor.at("Boil")
        editor.select(start)
        #if canImport(AppKit)
        editor.arrow(.shiftRight)
        editor.arrow(.shiftRight)
        #expect(editor.selection == NSRange(location: start, length: 2))
        editor.arrow(.shiftLeft)
        #expect(editor.selection == NSRange(location: start, length: 1))
        editor.arrow(.shiftLeft)
        editor.arrow(.shiftLeft)
        #expect(editor.selection == NSRange(location: editor.at("Intro.", after: true), length: start - 6))
        editor.arrow(.shiftRight)
        #expect(editor.selection == NSRange(location: start, length: 0), "\(editor.selection)")
        #else
        // The text view moves ⇧← itself, from the selection's moving end.
        editor.select(start, 2)
        #expect(!editor.arrow(.shiftLeft))
        #endif
    }

    @Test("⇧→ after ⇧← shrinks a selection that runs back over a marker")
    func shrinksBackwardSelection() throws {
        let editor = try Editor(Self.two)
        editor.select(editor.at("Stir"))
        #expect(editor.arrow(.shiftLeft))
        #expect(editor.arrow(.shiftRight))
        #expect(editor.selection == NSRange(location: editor.at("Stir"), length: 0), "\(editor.selection)")
    }

    @Test("a large programmatic edit is quick, and moved links keep their ids")
    func largeEdit() async throws {
        let editor = try Editor("Intro.")
        var a = "", b = ""
        for i in 0..<10_000 {
            a.append(Character(UnicodeScalar(97 + (i * 7919) % 26)!))
            b.append(Character(UnicodeScalar(97 + (i * i * 31 + i) % 26)!))
        }
        editor.model.proxy.apply(EditorTextEdit(range: NSRange(location: 0, length: 6), replacement: a))
        editor.settle()
        let started = Date()
        editor.model.proxy.apply(EditorTextEdit(range: NSRange(location: 0, length: 10_000), replacement: b))
        #expect(Date().timeIntervalSince(started) < 0.5)

        let links = try Editor("* 5 min: Add [[Stock|abc]].\n* 10 min: Add [[Salt|def]] and [[Stock|ghi]].")
        let length = (links.text as NSString).length
        links.model.proxy.apply(EditorTextEdit(range: NSRange(location: 0, length: length),
                                               replacement: "* 1 min: New.\n* 5 min: Add [[Salt]] and [[Stock]].\n* 9 min: [[Stock]]."))
        try await publish(links)
        #expect(links.model.text == "* 1 min: New.\n* 5 min: Add [[Salt|def]] and [[Stock|abc]].\n* 9 min: [[Stock|ghi]].")
    }

    @Test("a dynamic colour made anew on each update doesn't restyle")
    func dynamicColour() throws {
        func colour() -> PlatformColor {
            #if canImport(AppKit)
            NSColor(name: nil) { _ in .systemRed }
            #else
            UIColor { _ in .systemRed }
            #endif
        }
        var configuration = sealedConfiguration()
        configuration.lists.emphasizedPrefix = { _ in 1 }
        configuration.lists.emphasizedPrefixColor = colour()
        let editor = try Editor("* 5 min: Boil.", configuration)
        let kept = NSAttributedString.Key("test.kept")
        editor.textView.optionalTextStorage?.addAttribute(kept, value: true, range: NSRange(location: 10, length: 1))
        editor.model.configuration.lists.emphasizedPrefixColor = colour()
        editor.settle()
        #expect(editor.textView.optionalTextStorage?.attribute(kept, at: 10, effectiveRange: nil) != nil)
    }

    @Test("unsealed, in the margin, a gutter item's nested lines keep their own indentation")
    func unsealedMargin() throws {
        var configuration = sealedConfiguration(.margin)
        configuration.lists.sealsGutterPrefixes = false
        configuration.lists.sealsBulletMarkers = false
        let editor = try Editor("* 5 min: Boil.\n  - nested\n    more", configuration, width: 600)
        #expect(try editor.position(editor.at("- nested")).x > 1)
        #expect(try editor.position(editor.at("more")).x > 1)
    }

    // MARK: Renders

    @Test("renders each layout", arguments: [("indent", ListGutterLayout.indent(64)), ("margin", .margin), ("above", .above)])
    func renders(name: String, layout: ListGutterLayout) throws {
        let text = """
        Intro prose that is long enough to wrap onto a second line on a phone screen, like real notes.

        ## Sauce
        * 0 min: Put a large pot of salted water on to boil, then soften the onion in the oil.
          A continuation line under the first step.
          - a nested bullet that is also long enough to wrap onto another line of the screen
        * 10 min: Add the **tomatoes** and simmer.
        * 120 min: Serve.
        * Untimed step.
        *\u{20}

        ### Notes
        - an ordinary bullet that is long enough to wrap onto a second line here
        1. One.
        10. Ten.
        100. A hundred.
        ##\u{20}
        """
        var configuration = sealedConfiguration(layout)
        configuration.theme.mutedText = .darkGray
        configuration.theme.disabledText = .lightGray
        let editor = try Editor(text, configuration, width: layout == .margin ? 600 : 390)
        let platform = editor.textView
        editor.select(0)
        #if canImport(AppKit)
        platform.drawsBackground = true
        platform.backgroundColor = .white
        let representation = try #require(platform.bitmapImageRepForCachingDisplay(in: platform.bounds))
        platform.cacheDisplay(in: platform.bounds, to: representation)
        let png = try #require(representation.representation(using: .png, properties: [:]))
        let prefix = "mac"
        #else
        platform.backgroundColor = .white
        let image = UIGraphicsImageRenderer(bounds: editor.window.bounds).image { context in
            UIColor.white.setFill()
            context.fill(editor.window.bounds)
            editor.window.layer.render(in: context.cgContext)
        }
        let png = try #require(image.pngData())
        let prefix = "ios"
        #endif
        let folder = ProcessInfo.processInfo.environment["MARKDOWN_ENGINE_RENDER_DIR"].map(URL.init(fileURLWithPath:))
            ?? FileManager.default.temporaryDirectory
        let url = folder.appendingPathComponent("\(prefix)-gutter-\(name).png")
        try png.write(to: url)
        print("RENDER=\(url.path)")
    }
}

private extension Editor {
    /// The caret's rect in text-container coordinates.
    var caretRect: CGRect {
        #if canImport(AppKit)
        let screen = textView.firstRect(forCharacterRange: textView.selectedRange(), actualRange: nil)
        let local = textView.convert(window.convertPoint(fromScreen: screen.origin), from: nil)
        return CGRect(x: local.x - textView.textContainerOrigin.x, y: local.y, width: 1, height: screen.height)
        #else
        let rect = textView.selectedTextRange.map { textView.caretRect(for: $0.end) } ?? .zero
        return rect.offsetBy(dx: -textView.textContainerOrigin.x, dy: -textView.textContainerOrigin.y)
        #endif
    }
}
