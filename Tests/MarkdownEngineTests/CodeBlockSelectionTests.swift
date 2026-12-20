//
//  CodeBlockSelectionTests.swift
//  MarkdownEngineTests
//
//  A code block's full-width fill is cut out where text is selected, so the
//  selection highlight shows through. The cut-outs are filled even-odd, so
//  they must not overlap: an overlap fills back in.
//

// Fork: macOS only.
#if os(macOS)
import AppKit
import Testing
@testable import MarkdownEngine

@MainActor
@Suite("Fork — Code block selection")
struct CodeBlockSelectionTests {

    private struct Highlighter: SyntaxHighlighter {
        func codeFont(size: CGFloat) -> PlatformFont { .monospacedSystemFont(ofSize: size, weight: .regular) }
        func backgroundColor() -> PlatformColor { CodeBlockSelectionTests.code }
        func highlight(code: String, language: String?) -> NSAttributedString? { nil }
        var appearanceDidChangeNotification: Notification.Name? { nil }
    }

    nonisolated(unsafe) static let code = NSColor(srgbRed: 0.9, green: 0.9, blue: 0.9, alpha: 1)
    /// One code line that wraps to several lines at the view's width.
    static let text = String(repeating: "word ", count: 60)

    private let textView: NativeTextView
    private let delegate = MarkdownLayoutManagerDelegate()

    init() {
        _ = NSApplication.shared
        textView = NativeTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
        var configuration = MarkdownEditorConfiguration.default
        configuration.services.syntaxHighlighter = Highlighter()
        textView.configuration = configuration
        textView.textStorage?.setAttributedString(NSAttributedString(string: Self.text, attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 14, weight: .regular),
            .backgroundColor: Self.code,
        ]))
        if let tlm = textView.textLayoutManager {
            tlm.delegate = delegate
            tlm.invalidateLayout(for: tlm.documentRange)
            tlm.ensureLayout(for: tlm.documentRange)
        }
    }

    private var fragment: MarkdownTextLayoutFragment? {
        guard let tlm = textView.textLayoutManager else { return nil }
        var found: MarkdownTextLayoutFragment?
        tlm.enumerateTextLayoutFragments(from: tlm.documentRange.location, options: [.ensuresLayout]) {
            found = $0 as? MarkdownTextLayoutFragment
            return false
        }
        return found
    }

    /// The fragment's cut-outs for `range`, drawn at its own origin.
    private func cutOuts(selecting range: NSRange) throws -> (rects: [CGRect], fill: CGRect, lines: Int) {
        textView.setSelectedRange(range)
        let fragment = try #require(fragment)
        let frame = fragment.layoutFragmentFrame
        let rects = fragment.selectionRectsInDrawCoordinates(drawPoint: frame.origin, snappedY: frame.minY,
                                                             snappedMaxY: frame.maxY, scale: 2)
        return (rects, CGRect(x: 0, y: frame.minY, width: frame.width, height: frame.height),
                fragment.textLineFragments.filter { $0.characterRange.length > 0 }.count)
    }

    @Test("a selected wrapped line cuts out each line once, with no overlaps")
    func wrappedLineCutOutsAreDisjoint() throws {
        let (rects, fill, lines) = try cutOuts(selecting: NSRange(location: 0, length: (Self.text as NSString).length))
        #expect(lines >= 3, "the sample must wrap")
        #expect(rects.count == lines)
        for (i, a) in rects.enumerated() {
            for b in rects[(i + 1)...] {
                let overlap = a.intersection(b)
                #expect(overlap.isNull || overlap.width * overlap.height == 0, "\(a) overlaps \(b)")
            }
        }
        #expect(rects.map(\.minY).min() == fill.minY)
        #expect(rects.map(\.maxY).max() == fill.maxY)
    }

    @Test("a selection on the first line cuts out only that line")
    func firstLineOnly() throws {
        let (rects, fill, _) = try cutOuts(selecting: NSRange(location: 0, length: 10))
        let rect = try #require(rects.first)
        #expect(rects.count == 1)
        #expect(rect.minY == fill.minY)
        #expect(rect.maxY < fill.maxY / 2, "the cut-out runs past its line")
    }
}
#endif
