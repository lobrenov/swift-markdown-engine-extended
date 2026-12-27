//
//  NativeTextView+ListGutter.swift
//  MarkdownEngine
//
//  Fork: clicks and taps on a gutter item's label (`ListStyle.gutterPrefix`). With `onGutterClick` set they go to
//  it; otherwise the caret goes inside the item's collapsed prefix, where the embedder asked for it. Hit-tested
//  against the line, not the collapsed run, whose own text-segment rects are unreliable. The click is handled
//  here; the tap is in `iOS/NativeTextViewIOS.swift`.
//

#if canImport(AppKit)
import AppKit
#else
import UIKit
#endif

/// A gutter item under a point. Rects are in text-container coordinates.
struct ListGutterHit {
    /// The UTF-16 offset of the item's line.
    let location: Int
    /// Where the caret goes without `onGutterClick`.
    let caret: Int
    let label: String?
    let labelRect: CGRect
    /// Whether the point is on the label, give or take half the gap to the text.
    let isOnLabel: Bool
}

extension NativeTextView {
    /// The gutter item whose label, or gutter beside its first line, is at `point` in text-container coordinates.
    func listGutterHit(at point: CGPoint) -> ListGutterHit? {
        let lists = configuration.lists
        guard lists.gutterPrefix != nil,
              let tlm = textLayoutManager, let tcs = tlm.textContentManager,
              let storage = optionalTextStorage, storage.length > 0 else { return nil }
        // The margin is left of the container (x < 0); fragments span the container width. A label above the
        // first line is over the container's top.
        guard let fragment = tlm.textLayoutFragment(for: CGPoint(x: max(point.x, 0), y: max(point.y, 0))) else { return nil }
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

        let contentLocal = NSMaxRange(run) - fragStart
        guard NSLocationInRange(contentLocal, firstLine.characterRange)
                || contentLocal == NSMaxRange(firstLine.characterRange) else { return nil }
        let contentX = frame.minX + firstLine.typographicBounds.minX
            + firstLine.locationForCharacter(at: contentLocal).x
        let lineTop = frame.minY + firstLine.typographicBounds.minY
        let label = storage.attribute(.listGutterLabel, at: run.location, effectiveRange: nil) as? String
        let font = lists.gutterLabelFont(base: baseFont)
        let size = (label ?? "" as String).size(withAttributes: [.font: font])
        let labelRect: CGRect
        var isOnLabel = true
        if lists.gutterLayout == .above, label != nil {
            let reserve = lists.gutterLabelReserve(base: baseFont)
            labelRect = CGRect(x: contentX, y: lineTop - reserve + 2, width: size.width, height: size.height)
            guard point.y < lineTop, point.y >= lineTop - reserve - 4,
                  point.x < contentX + max(size.width, 44) else { return nil }
        } else {
            let gap = lists.gutterLabelGap ?? font.pointSize * 0.75
            labelRect = CGRect(x: contentX - gap - size.width, y: lineTop, width: size.width,
                               height: firstLine.typographicBounds.height)
            guard point.x < contentX else { return nil }
            isOnLabel = point.x >= labelRect.minX - gap / 2 && point.x <= labelRect.maxX + gap / 2
        }
        // Where clicks go to the embedder, one beside the label puts the caret at the start of the text.
        let caret = onGutterClick != nil && !isOnLabel ? NSMaxRange(run) : run.location + caretOffset
        return ListGutterHit(location: run.location, caret: min(caret, storage.length),
                             label: label, labelRect: labelRect, isOnLabel: isOnLabel)
    }

    /// The caret location for a point in the gutter beside a gutter item; nil anywhere else.
    func listGutterCaretLocation(at point: CGPoint) -> Int? {
        listGutterHit(at: point)?.caret
    }

    /// Sends `hit` to `onGutterClick`; false without one or without a label.
    func sendGutterClick(_ hit: ListGutterHit) -> Bool {
        guard let onGutterClick, isEditable, hit.isOnLabel, let label = hit.label else { return false }
        let rect = hit.labelRect.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
        onGutterClick(ListGutterClick(location: hit.location, label: label, rect: rect,
                                      anchorRect: menuAnchorRect(forViewRect: rect)))
        return true
    }

    #if os(macOS)
    func placeCaretInListGutterIfHit(event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard event.clickCount == 1, mods.isEmpty else { return false }
        let viewPoint = convert(event.locationInWindow, from: nil)
        let click = CGPoint(x: viewPoint.x - textContainerOrigin.x,
                            y: viewPoint.y - textContainerOrigin.y)
        guard let hit = listGutterHit(at: click) else { return false }
        if sendGutterClick(hit) { return true }
        window?.makeFirstResponder(self)
        setSelectedRange(NSRange(location: hit.caret, length: 0))
        return true
    }
    #endif
}
