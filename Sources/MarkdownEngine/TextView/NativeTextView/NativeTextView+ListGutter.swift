//
//  NativeTextView+ListGutter.swift
//  MarkdownEngine
//
//  Fork: a click or tap in the left margin beside a gutter item (`ListStyle.gutterPrefix`) puts the caret inside
//  its collapsed prefix, where the embedder asked for it. Without this, the text view puts it at the line's start,
//  which is after the zero-width run: the start of the item's content. Hit-tested against the line, not the
//  collapsed run, whose own text-segment rects are unreliable. The click is handled here; the tap is in
//  `iOS/NativeTextViewIOS.swift`.
//

#if canImport(AppKit)
import AppKit
#else
import UIKit
#endif

extension NativeTextView {
    /// The caret location for a point, in text-container coordinates, in the margin beside a gutter item's first
    /// line; nil anywhere else.
    func listGutterCaretLocation(at point: CGPoint) -> Int? {
        guard configuration.lists.gutterPrefix != nil,
              let tlm = textLayoutManager, let tcs = tlm.textContentManager,
              let storage = optionalTextStorage, storage.length > 0 else { return nil }
        // The margin is left of the container (x < 0); fragments span the container width.
        guard let fragment = tlm.textLayoutFragment(for: CGPoint(x: max(point.x, 0), y: point.y)) else { return nil }
        let fragStart = tcs.offset(from: tcs.documentRange.location, to: fragment.rangeInElement.location)
        let fragEnd = tcs.offset(from: tcs.documentRange.location, to: fragment.rangeInElement.endLocation)
        guard fragStart != NSNotFound, fragEnd != NSNotFound, fragEnd > fragStart else { return nil }

        // The gutter belongs to the item's first line; a point anywhere above that line's bottom (including the
        // paragraph spacing above it) counts.
        let frame = fragment.layoutFragmentFrame
        guard let firstLine = fragment.textLineFragments.first,
              point.y <= frame.minY + firstLine.typographicBounds.maxY else { return nil }

        var run: NSRange?
        var caretOffset = 0
        storage.enumerateAttribute(.listGutterCaret, in: NSRange(location: fragStart, length: fragEnd - fragStart),
                                   options: []) { value, range, stop in
            guard let offset = value as? Int else { return }
            run = range
            caretOffset = offset
            stop.pointee = true
        }
        guard let run else { return nil }

        // Left of where the item's content starts is the margin.
        let contentLocal = NSMaxRange(run) - fragStart
        guard NSLocationInRange(contentLocal, firstLine.characterRange)
                || contentLocal == NSMaxRange(firstLine.characterRange) else { return nil }
        let contentX = frame.minX + firstLine.typographicBounds.minX
            + firstLine.locationForCharacter(at: contentLocal).x
        guard point.x < contentX else { return nil }
        return min(run.location + caretOffset, storage.length)
    }

    #if os(macOS)
    func placeCaretInListGutterIfHit(event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard event.clickCount == 1, mods.isEmpty else { return false }
        let viewPoint = convert(event.locationInWindow, from: nil)
        let click = CGPoint(x: viewPoint.x - textContainerOrigin.x,
                            y: viewPoint.y - textContainerOrigin.y)
        guard let location = listGutterCaretLocation(at: click) else { return false }
        window?.makeFirstResponder(self)
        setSelectedRange(NSRange(location: location, length: 0))
        return true
    }
    #endif
}
