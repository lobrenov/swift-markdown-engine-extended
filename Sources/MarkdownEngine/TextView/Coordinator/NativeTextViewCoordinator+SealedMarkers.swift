//
//  NativeTextViewCoordinator+SealedMarkers.swift
//  MarkdownEngine
//
//  Fork: keeping the caret and edits clear of sealed block markers, the embedder's text input hook, and applying
//  its edits.
//

#if canImport(AppKit)
import AppKit
#else
import UIKit
#endif
import MarkdownEngineSyntax

extension NativeTextViewCoordinator {
    private var sealsMarkers: Bool {
        let lists = configuration.lists
        return lists.sealsGutterPrefixes || lists.sealsBulletMarkers || configuration.headings.sealsMarkers
    }

    func sealedRun(at location: Int, in text: NSString, blocks: [Block]? = nil) -> SealedRun? {
        guard sealsMarkers, !configuration.rawSourceMode else { return nil }
        return ListGutterLines.sealedRun(at: location, in: text,
                                         blocks: blocks ?? parsedDocument(for: text as String).blocks,
                                         configuration: configuration)
    }

    /// Moves the selection out of sealed runs; true when it did (the selection change then runs again).
    func snapSelectionOutOfSealedRuns(in textView: PlatformTextView, text: NSString, blocks: [Block]) -> Bool {
        guard sealsMarkers, textView.isEditable, !textView.hasMarkedText(),
              // A drag's selection is corrected when it ends: moving it mid-drag fights the tracking.
              currentInputKind(of: textView) != .drag else { return false }
        let selection = textView.currentSelectedRange
        let snapped: NSRange
        if let start = voiceOverStepBack(selection, in: text, blocks: blocks) {
            snapped = start
        } else {
            snapped = ListGutterLines.snapped(selection, in: text) { sealedRun(at: $0, in: text, blocks: blocks) }
        }
        guard snapped != selection else { return false }
        textView.setSelectedRange(snapped)
        return true
    }

    /// For a caret that was placed without a selection change to react to: a rebuilt document, or the keyboard
    /// arriving.
    func settleSealedCaret(in textView: PlatformTextView) {
        guard sealsMarkers, !configuration.rawSourceMode else { return }
        let text = textView.string as NSString
        let blocks = parsedDocument(for: text as String).blocks
        let selection = textView.currentSelectedRange
        if textView.isEditable {
            let snapped = ListGutterLines.snapped(selection, in: text) { sealedRun(at: $0, in: text, blocks: blocks) }
            if snapped != selection { textView.setSelectedRange(snapped) }
        }
        #if os(iOS)
        fitAutocapitalization(in: textView, text: text, blocks: blocks)
        #endif
    }

    #if os(iOS)
    func fitAutocapitalization(in textView: UITextView, text: NSString, blocks: [Block]) {
        let selection = textView.selectedRange
        var atStart = false
        if selection.length == 0, textView.isEditable,
           let run = sealedRun(at: selection.location, in: text, blocks: blocks) {
            atStart = !run.isIndentation && run.end == selection.location
        }
        (textView as? NativeTextView)?.fitAutocapitalization(atItemStart: atStart)
    }
    #endif

    /// VoiceOver moves the caret by character with no key to intercept: one step back from the start of an item's
    /// text goes to the end of the line above.
    private func voiceOverStepBack(_ selection: NSRange, in text: NSString, blocks: [Block]) -> NSRange? {
        #if os(iOS)
        guard UIAccessibility.isVoiceOverRunning, selection.length == 0, let previous = previousCaretLocation,
              selection.location == previous - 1,
              let run = sealedRun(at: selection.location, in: text, blocks: blocks),
              run.end == previous, run.range.location > 0 else { return nil }
        return NSRange(location: run.range.location - 1, length: 0)
        #else
        return nil
        #endif
    }

    /// Where a move left (or, extending, right) from a sealed run's edge goes; nil leaves it to the text view.
    enum SealedMove {
        case left, extendLeft, extendRight
    }

    /// `byCharacter`: the key moves by character, not by word.
    func selectionAcrossSealedRun(_ move: SealedMove, byCharacter: Bool = true,
                                  in textView: PlatformTextView) -> NSRange? {
        guard sealsMarkers else { return nil }
        let selection = textView.currentSelectedRange
        let text = textView.string as NSString
        // An extension moves one end, away from the anchor the selection grew from.
        let anchor = selection.length > 0 && selectionAnchor == NSMaxRange(selection) ? NSMaxRange(selection) : selection.location
        let moving = anchor == selection.location ? NSMaxRange(selection) : selection.location
        func extended(to end: Int) -> NSRange {
            NSRange(location: min(anchor, end), length: abs(anchor - end))
        }
        // The text view doesn't know which end of a selection set here is moving, so this moves it.
        let movesItself = byCharacter && selection.length > 0 && extendedSelection == selection
        switch move {
        case .left, .extendLeft:
            let from = move == .left ? selection.location : moving
            if move == .extendLeft || selection.length == 0,
               let run = sealedRun(at: from, in: text), run.end == from, run.range.location > 0 {
                let target = run.range.location - 1
                return move == .left ? NSRange(location: target, length: 0) : extended(to: target)
            }
            guard move == .extendLeft, movesItself, moving > 0 else { return nil }
            return extended(to: text.rangeOfComposedCharacterSequence(at: moving - 1).location)
        case .extendRight:
            guard moving < text.length else { return nil }
            if let run = sealedRun(at: moving, in: text), run.range.location == moving { return extended(to: run.end) }
            guard movesItself else { return nil }
            let next = NSMaxRange(text.rangeOfComposedCharacterSequence(at: moving))
            // Onto a marker's line is on to its text.
            if let run = sealedRun(at: next, in: text), run.range.location == next { return extended(to: run.end) }
            return extended(to: next)
        }
    }

    /// Makes the move `selectionAcrossSealedRun` answers; false when it leaves it to the text view.
    func moveAcrossSealedRun(_ move: SealedMove, byCharacter: Bool = true, in textView: PlatformTextView) -> Bool {
        guard let selection = selectionAcrossSealedRun(move, byCharacter: byCharacter, in: textView) else { return false }
        if move != .left { extendedSelection = selection }
        textView.setSelectedRange(selection)
        return true
    }

    /// Follows the end a selection grows from: the caret it started at, or the end that stays as the other moves.
    func noteSelectionAnchor(_ selection: NSRange) {
        defer { anchoredSelection = selection }
        if selection.length == 0 {
            selectionAnchor = selection.location
        } else if selectionAnchor != selection.location, selectionAnchor != NSMaxRange(selection) {
            selectionAnchor = selection.location == anchoredSelection.location ? selection.location
                : NSMaxRange(selection) == NSMaxRange(anchoredSelection) ? NSMaxRange(selection) : selection.location
        }
    }

    /// What a copy of `selection` takes: from the start of its first line when it starts at that line's text and
    /// runs past the line, so the Markdown comes whole.
    func copyRange(for selection: NSRange, in textView: PlatformTextView) -> NSRange {
        let text = textView.string as NSString
        guard selection.length > 0, sealsMarkers,
              text.substring(with: selection).contains("\n"),
              let run = sealedRun(at: selection.location, in: text), run.end == selection.location else { return selection }
        return NSRange(location: run.range.location, length: NSMaxRange(selection) - run.range.location)
    }

    // MARK: Input

    /// Gives the embedder's `onTextInput` the edit first, then keeps a deletion or replacement from exposing a
    /// sealed run. True when it made another edit in this one's place.
    func takesInput(in textView: PlatformTextView, range: NSRange, replacement: String, blocks: [Block]) -> Bool {
        // A paste already offered, or a composition.
        guard !hasOfferedPaste, !isComposing, !textView.hasMarkedText() else { return false }
        let selection = textView.currentSelectedRange
        var range = range
        // A delete back from an item's start (by word or line) is a Backspace there.
        if replacement.isEmpty, selection.length == 0, range.length > 1, NSMaxRange(range) == selection.location,
           let run = sealedRun(at: selection.location, in: textView.string as NSString, blocks: blocks),
           run.end == selection.location {
            range = NSRange(location: run.end - 1, length: 1)
        }
        if offersInput(in: textView, range: range, replacement: replacement) { return true }
        guard sealsMarkers,
              let edit = sealedEdit(range: range, replacement: replacement, selection: selection,
                                    in: textView.string as NSString, blocks: blocks) else { return false }
        return apply(edit, to: textView)
    }

    /// True when `onTextInput` made an edit of its own.
    private func offersInput(in textView: PlatformTextView, range: NSRange, replacement: String) -> Bool {
        guard let onTextInput else { return false }
        let selection = textView.currentSelectedRange
        let kind: EditorTextInput.Kind = if replacement == "\n" {
            .newline
        } else if !replacement.isEmpty {
            .insertion
        } else if range == selection || NSMaxRange(range) == selection.location {
            .backspace
        } else {
            .delete
        }
        guard let edit = onTextInput(EditorTextInput(kind: kind, text: textView.string, selection: selection,
                                                     range: range, replacement: replacement)) else { return false }
        return apply(edit, to: textView)
    }

    // MARK: Paste

    /// Whether a paste has a hook or a guard to go through.
    var guardsPaste: Bool { onTextInput != nil || sealsMarkers }

    private static let blockMarkerStart = try! NSRegularExpression(pattern: #"^(?:[ \t]*(?:[-*+]|\d{1,9}[.)])[ \t]|#{1,6} )"#)

    /// Offers a paste of `pasted` over the selection to the input hook and the sealed marker guard, then runs
    /// `insert` with the range it replaces, unless one of them made an edit instead. A paste at an item's start
    /// that brings its own marker replaces the item's. `insert` isn't offered to them again.
    func paste(_ pasted: String, in textView: PlatformTextView, insert: (NSRange) -> Void) {
        let selection = textView.currentSelectedRange
        /// `insert` comes back here through `insertPasted`, so it's marked as offered however it got here.
        func offered(_ range: NSRange) {
            let was = hasOfferedPaste
            hasOfferedPaste = true
            defer { hasOfferedPaste = was }
            insert(range)
        }
        guard !hasOfferedPaste, !isProgrammaticEdit, !configuration.rawSourceMode,
              guardsPaste else { return offered(selection) }
        let text = textView.string as NSString
        let blocks = parsedDocument(for: text as String).blocks
        var range = selection
        if Self.blockMarkerStart.firstMatch(in: pasted, range: NSRange(location: 0, length: pasted.utf16.count)) != nil,
           let run = sealedRun(at: range.location, in: text, blocks: blocks), run.end == range.location,
           !run.isIndentation {
            range = NSRange(location: run.range.location, length: NSMaxRange(range) - run.range.location)
        }
        if offersInput(in: textView, range: range, replacement: pasted) { return }
        if sealsMarkers, let edit = sealedEdit(range: range, replacement: pasted, selection: selection,
                                               in: text, blocks: blocks) {
            range = edit.range
        }
        offered(range)
    }

    // MARK: Composition

    /// Before marked text starts over a selection that runs through the line break before an item: the break is
    /// left out, so composing doesn't join the item to the line above.
    func rangeKeepingLineBreak(_ range: NSRange, in textView: PlatformTextView) -> NSRange {
        let text = textView.string as NSString
        guard sealsMarkers, range.length > 0, NSMaxRange(range) < text.length,
              let run = sealedRun(at: NSMaxRange(range), in: text), run.range.location == NSMaxRange(range),
              text.character(at: NSMaxRange(range) - 1) == 0x0A else { return range }
        return NSRange(location: range.location, length: range.length - 1)
    }

    /// The edit to make in place of the proposed one, so no sealed run is left mid-line or half deleted.
    private func sealedEdit(range: NSRange, replacement: String, selection: NSRange,
                            in text: NSString, blocks: [Block]) -> EditorTextEdit? {
        var range = range
        var replacement = replacement
        let original = range
        func edit() -> EditorTextEdit {
            EditorTextEdit(range: range, replacement: replacement,
                           selection: NSRange(location: range.location + replacement.utf16.count, length: 0))
        }
        if replacement.isEmpty, selection.length == 0, range.length > 0,
           let run = sealedRun(at: range.location, in: text, blocks: blocks), range.location < run.end {
            // Backspace at the start of the text: the whole run goes.
            if NSMaxRange(range) == run.end, range.length == 1, selection.location == run.end {
                guard run.isIndentation, run.range.location > 0 else {
                    range = run.range
                    return edit()
                }
                // A continuation line joins the one above.
                let above = run.range.location - 1
                range = NSRange(location: above, length: run.end - above)
                if above > 0, let scalar = Unicode.Scalar(text.character(at: above - 1)),
                   !CharacterSet.whitespacesAndNewlines.contains(scalar) {
                    replacement = " "
                }
                return edit()
            }
            // A delete back over a word or line stops at the start of the text.
            if NSMaxRange(range) > run.end, NSMaxRange(range) == selection.location {
                range = NSRange(location: run.end, length: NSMaxRange(range) - run.end)
                return edit()
            }
        }
        let end = NSMaxRange(range)
        if end > 0, end < text.length, text.character(at: end - 1) == 0x0A,
           let run = sealedRun(at: end, in: text, blocks: blocks), run.range.location == end {
            if !replacement.isEmpty, !replacement.hasSuffix("\n") {
                // Text typed over a selection through the line break keeps the break.
                range.length -= 1
            } else if replacement.isEmpty, range.location > 0, text.character(at: range.location - 1) != 0x0A {
                // Joining onto a line with text takes the next line's run with it.
                range.length = run.end - range.location
            }
        }
        return range == original ? nil : edit()
    }

    // MARK: Edits

    /// Makes `edit` as one undo step. Text it keeps keeps its attributes, and a link it keeps or moves keeps its id.
    @discardableResult
    func apply(_ edit: EditorTextEdit, to textView: PlatformTextView) -> Bool {
        guard textView.isEditable, let storage = textView.optionalTextStorage, edit.range.location >= 0,
              NSMaxRange(edit.range) <= storage.length else { return false }
        let selection = textView.currentSelectedRange
        let old = (storage.string as NSString).substring(with: edit.range) as NSString
        let new = edit.replacement as NSString

        // Only what differs is replaced, never splitting a surrogate pair.
        var prefix = 0
        while prefix < min(old.length, new.length), old.character(at: prefix) == new.character(at: prefix) { prefix += 1 }
        if prefix > 0, UTF16.isLeadSurrogate(old.character(at: prefix - 1)) { prefix -= 1 }
        var suffix = 0
        while suffix < min(old.length, new.length) - prefix,
              old.character(at: old.length - 1 - suffix) == new.character(at: new.length - 1 - suffix) { suffix += 1 }
        if suffix > 0, UTF16.isTrailSurrogate(old.character(at: old.length - suffix)) { suffix -= 1 }

        let change = new.length - old.length
        func moved(_ location: Int) -> Int {
            if location >= NSMaxRange(edit.range) { return location + change }
            return location > edit.range.location ? min(location, edit.range.location + new.length) : location
        }
        let start = moved(selection.location)
        let target = edit.selection ?? NSRange(location: start, length: moved(NSMaxRange(selection)) - start)

        let range = NSRange(location: edit.range.location + prefix, length: old.length - prefix - suffix)
        let middle = new.substring(with: NSRange(location: prefix, length: new.length - prefix - suffix)) as NSString
        if range.length > 0 || middle.length > 0 {
            let inserted = NSMutableAttributedString(string: middle as String, attributes: textView.typingAttributes)
            inserted.removeAttribute(.wikiLinkID, range: NSRange(location: 0, length: inserted.length))
            for (id, found) in linkIDs(in: edit.range, of: storage, movedTo: new) {
                let kept = NSIntersectionRange(found, NSRange(location: prefix, length: middle.length))
                if kept.length > 0 {
                    inserted.addAttribute(.wikiLinkID, value: id,
                                          range: NSRange(location: kept.location - prefix, length: kept.length))
                }
            }

            let wasProgrammatic = isProgrammaticEdit
            isProgrammaticEdit = true
            // This edit replaces a keystroke that never applied, if one was proposed.
            pendingEditCount = 0
            defer { isProgrammaticEdit = wasProgrammatic }
            textView.breakUndoCoalescing()
            // Undo puts the selection back where it was, and redo where the edit left it. Registered around the
            // text's own undo, so each runs after the text has changed.
            keepSelection(selection, whenRedoing: false, in: textView)
            guard textView.shouldChangeText(in: range, replacementString: middle as String) else { return false }
            storage.replaceCharacters(in: range, with: inserted)
            textView.didChangeText()
            keepSelection(target, whenRedoing: true, in: textView)
            textView.breakUndoCoalescing()
        }
        if let name = edit.actionName { textView.undoManager?.setActionName(name) }

        if NSMaxRange(target) <= storage.length { textView.setSelectedRange(target) }
        return true
    }

    /// Where the ids of the links in `range` go in `replacement`: each link's `[[ ]]` is looked for in turn among
    /// those written the same, so links that move keep their own.
    private func linkIDs(in range: NSRange, of storage: NSTextStorage, movedTo replacement: NSString) -> [(Any, NSRange)] {
        let text = storage.string as NSString
        var searchFrom: [String: Int] = [:]
        var found: [(Any, NSRange)] = []
        storage.enumerateAttribute(.wikiLinkID, in: range) { id, run, _ in
            guard let id else { return }
            // The link around the run, or the run alone.
            let line = text.lineRange(for: run)
            let open = text.range(of: "[[", options: .backwards,
                                  range: NSRange(location: line.location, length: run.location - line.location))
            let close = text.range(of: "]]", range: NSRange(location: NSMaxRange(run), length: NSMaxRange(line) - NSMaxRange(run)))
            let link = open.location != NSNotFound && close.location != NSNotFound && open.location >= range.location
                ? NSRange(location: open.location, length: NSMaxRange(close) - open.location) : run
            let written = text.substring(with: link)
            let from = searchFrom[written] ?? 0
            let match = replacement.range(of: written, options: .literal,
                                          range: NSRange(location: from, length: replacement.length - from))
            guard match.location != NSNotFound else { return }
            searchFrom[written] = NSMaxRange(match)
            found.append((id, NSRange(location: match.location + run.location - link.location, length: run.length)))
        }
        return found
    }

    /// An entry in the undo step that, when it runs while redoing (or undoing) as asked, sets `selection`, and
    /// registers itself for the way back.
    func keepSelection(_ selection: NSRange, whenRedoing: Bool, in textView: PlatformTextView) {
        textView.undoManager?.registerUndo(withTarget: textView) { [weak self] textView in
            MainActor.assumeIsolated {
                if textView.undoManager?.isRedoing == whenRedoing,
                   NSMaxRange(selection) <= (textView.string as NSString).length {
                    textView.setSelectedRange(selection)
                }
                self?.keepSelection(selection, whenRedoing: whenRedoing, in: textView)
            }
        }
    }

    // MARK: Restyling

    /// Takes a changed list or heading style, restyling the whole document when it's drawn differently, keeping
    /// the editor and its undo.
    func restyleForListStyle(_ configuration: MarkdownEditorConfiguration, in textView: NativeTextView) {
        let appearance = currentAppearance(of: textView)
        let old = ListStyleKey(self.configuration, under: appearance), new = ListStyleKey(configuration, under: appearance)
        guard old != new else { return }
        var mine = self.configuration
        mine.lists = configuration.lists
        mine.headings = configuration.headings
        self.configuration = mine
        var theirs = textView.configuration
        theirs.lists = configuration.lists
        theirs.headings = configuration.headings
        textView.configuration = theirs
        guard old.drawing != new.drawing, didInitialFormatting else { return }
        cachedParsedDocument = nil
        let length = (textView.string as NSString).length
        if length > 0 { restyleParagraphs([NSRange(location: 0, length: length)], in: textView) }
        if let layoutManager = textView.textLayoutManager {
            layoutManager.invalidateLayout(for: layoutManager.documentRange)
        }
        textView.fitLeadingCalloutPadding()
        textView.needsDisplay = true
        textView.invalidateIntrinsicContentSize()
    }
}

/// The parts of the list and heading styles the editor acts on.
private struct ListStyleKey: Equatable {
    /// What changes how text is drawn.
    struct Drawing: Equatable {
        let numbers: [CGFloat?]
        let flags: [Bool]
        let bulletSymbolNames: [String]
        /// Resolved: a dynamic colour made anew never equals the one before.
        let emphasisColor: [CGFloat]
        let layout: ListGutterLayout
    }

    let drawing: Drawing
    /// What only changes typing.
    let typing: [Int]

    init(_ configuration: MarkdownEditorConfiguration, under appearance: PlatformAppearance) {
        let lists = configuration.lists, headings = configuration.headings
        let color = lists.emphasizedPrefixColor?.resolved(under: appearance).rgbaComponents
        drawing = Drawing(
            numbers: [CGFloat(lists.revision), lists.indentPerLevel, lists.firstLevelIndent, lists.extraLineHeight,
                      lists.bulletSymbolScale, lists.bulletContentIndent, lists.gutterLabelFontScale,
                      lists.gutterLabelFontWeight.rawValue, lists.gutterLabelGap]
                + headings.fontMultipliers + headings.topSpacingEm + [headings.bottomSpacing],
            flags: [lists.helpersEnabled, lists.gutterPrefix != nil, lists.emphasizedPrefix != nil,
                    lists.sealsGutterPrefixes, lists.sealsBulletMarkers, headings.sealsMarkers],
            bulletSymbolNames: lists.bulletSymbolNames,
            emphasisColor: color.map { [$0.0, $0.1, $0.2, $0.3] } ?? [],
            layout: lists.gutterLayout)
        typing = [lists.autoClosePairsEnabled ? 1 : 0, lists.autoCloseFormattingEnabled ? 1 : 0,
                  lists.autoCloseWikiLinksEnabled ? 1 : 0, lists.maximumNestingLevel]
    }
}
