//
//  NativeTextView.swift
//  MarkdownEngine
//
//  Created by Luca Chen on 18.02.26.
//
//  AppKit `NSTextView` subclass used by the markdown editor. Stored state
//  lives here; behavior is split across `NativeTextView+<Feature>.swift`
//  files in this folder (frame & overscroll, caret workarounds, click remap,
//  paste handling, drag-select boost, task checkbox, spelling policy, Writing
//  Tools).
//
//  Bottom-overscroll math lives in `BottomOverscrollPolicy.swift`.
//  Pasteboard image inspection lives in `PasteboardImageReader.swift`.
//

#if os(macOS)
import AppKit
import UniformTypeIdentifiers

final class NativeTextView: NSTextView {
    // MARK: Frame & overscroll state
    var baseContentHeight: CGFloat = 0
    var activeBottomOverscroll: CGFloat = 0
    var isApplyingManagedFrameSize = false
    /// Set on switch/resize to force full-layout height measurement until the cascade settles.
    var pendingFullLayoutMeasure = false
    /// Coalesces wide-table overlay updates to once per runloop (resize fires many per frame).
    var pendingWideTableOverlayUpdate = false
    /// Coalesces table restyles to the latest width once per run-loop turn.
    var pendingTableWidthChangeUpdate = false
    var suppressAutoRevealOnce: Bool = false
    // Set by clickedOnLink during a mouseDown: did the delegate fire (so
    // mouseDown can re-dispatch a click AppKit dropped), and did it navigate
    // (so the pre-click caret is restored — a link click isn't caret placement).
    var linkClickDidFire = false
    var linkClickDidNavigate = false

    // MARK: Configuration
    var configuration: MarkdownEditorConfiguration = .default {
        didSet {
            overscrollPercent = configuration.overscroll.percent
            maxOverscrollPoints = configuration.overscroll.maxPoints
            minOverscrollPoints = configuration.overscroll.minPoints
        }
    }
    var overscrollPercent: CGFloat = MarkdownEditorConfiguration.default.overscroll.percent
    var maxOverscrollPoints: CGFloat = MarkdownEditorConfiguration.default.overscroll.maxPoints
    var minOverscrollPoints: CGFloat = MarkdownEditorConfiguration.default.overscroll.minPoints

    // MARK: Auto-closed pairs
    /// Fork: the pairs whose closers typing steps over (`MarkdownAutoPairs`). Every applied edit
    /// moves them; undo and redo forget them.
    var autoPairs: [AutoPair] = []

    /// Fork: the inset is the mean of the leading and trailing margins; the text starts at the leading one.
    override var textContainerOrigin: NSPoint {
        let origin = super.textContainerOrigin
        let insets = configuration.textInsets
        return NSPoint(x: origin.x + (insets.leading - insets.trailing) / 2, y: origin.y)
    }

    override func shouldChangeText(inRanges affectedRanges: [NSValue], replacementStrings: [String]?) -> Bool {
        // Fork: a live table's hidden source is edited through its cells (`+TableGrid`).
        if affectedRanges.count == 1, let replacementStrings, replacementStrings.count == 1,
           !allowsEdit(of: affectedRanges[0].rangeValue, replacement: replacementStrings[0]) { return false }
        let allowed = super.shouldChangeText(inRanges: affectedRanges, replacementStrings: replacementStrings)
        guard allowed, !autoPairs.isEmpty, let replacementStrings else { return allowed }
        if undoManager?.isUndoing == true || undoManager?.isRedoing == true {
            autoPairs = []
        } else {
            for (range, string) in zip(affectedRanges.map(\.rangeValue), replacementStrings).reversed() {
                autoPairs = MarkdownAutoPairs.map(autoPairs, replacing: range, with: string.utf16.count)
            }
        }
        return allowed
    }

    // MARK: Editor wiring
    var onPasteImage: ((NSPasteboard) -> String?)?
    /// Fork: the hovered image's `</>` button (`+ImageSourceButton`).
    var imageSourceButton: ImageSourceButton?
    /// Files dropped onto the text (`NativeTextView+FileDrop`). Only whether one is
    /// set changes the registered drag types.
    var fileDrop: EditorFileDrop? {
        didSet {
            guard (oldValue == nil) != (fileDrop == nil) else { return }
            updateDragTypeRegistration()
            (superview as? NativeTextViewContainer)?.updateFileDropRegistration()
        }
    }
    /// The files of the drag in progress, read once per drag (`draggedFiles(for:)`).
    var draggedFilesCache: (key: String, files: DraggedFiles?)?
    var onFocusChange: ((Bool) -> Void)?
    private var reportedFocus = false
    /// `nil` preserves AppKit-owned focus. A value represents the latest
    /// explicit host request and stays pending until the view has a window.
    var requestedFocus: Bool? {
        didSet {
            guard requestedFocus != oldValue else { return }
            hasPendingFocusRequest = requestedFocus != nil
        }
    }
    private var hasPendingFocusRequest = false
    weak var layoutBridge: LayoutBridge?
    var baseFont: NSFont = NSFont.systemFont(ofSize: NSFont.systemFontSize)

    // MARK: Caret-workaround state
    var caretIndicatorObservation: NSKeyValueObservation?
    weak var observedCaretIndicator: NSView?
    var isApplyingCaretShift: Bool = false
    /// From a drag entering the text until it leaves, drops or ends. AppKit shows the
    /// drop point with the caret's own indicator, so the caret workarounds, which place
    /// it by the SELECTION, stay out: they pinned the drop point to the selection's line.
    var isTrackingDrag = false

    // MARK: Drag-select state
    var dragStartMouseScreenLoc: NSPoint?

    // MARK: Placeholder state
    /// Click-through ghost-text label shown while the document is empty;
    /// managed by `NativeTextView+Placeholder.swift`.
    weak var placeholderView: PlaceholderLabelView?

    // MARK: Cursor exclusion
    /// Embedder-supplied predicate that suppresses the I-beam cursor in edit mode.
    /// Called on every mouse-move with the event location in window coordinates.
    /// Return `true` to show the arrow cursor instead of the edit-mode I-beam.
    var isCursorExcluded: ((CGPoint) -> Bool)?
    /// Fork: see ``NativeTextViewWrapper/onTaskMarkerMenu``.
    var onTaskMarkerMenu: ((TaskMarkerMenuRequest) -> Void)?
    /// Fork: see ``NativeTextViewWrapper/onCalloutMenu``.
    var onCalloutMenu: ((CalloutMenuRequest) -> Void)?
    /// Fork: the title line location of the callout whose menu is open.
    var calloutMenuTarget: Int?
    /// Fork: see ``NativeTextViewWrapper/onRightClickMenu``.
    var onRightClickMenu: ((RightClickMenuRequest) -> Void)?
    /// Fork: see ``NativeTextViewWrapper/onTextMenu``.
    var onTextMenu: ((TextMenuRequest) -> Void)?
    /// Fork: see ``NativeTextViewWrapper/onImageEmbed``.
    var onImageEmbed: ((ImageEmbedRequest) -> Void)?
    /// Fork: see ``NativeTextViewWrapper/onTagClick``.
    var onTagClick: ((String) -> Void)?
    /// Fork: see ``NativeTextViewWrapper/onTextMarkClick``.
    var onTextMarkClick: ((String) -> Void)?
    /// Fork: see ``NativeTextViewWrapper/onGutterClick``.
    var onGutterClick: ((ListGutterClick) -> Void)?
    /// Fork: what a copy writes and a paste reads.
    var pasteboard: NSPasteboard = .general
    /// Fork: see ``NativeTextViewWrapper/onTaskAttributeClick``.
    var onTaskAttributeClick: ((TaskAttributeClick) -> Void)?
    /// Fork: the `![[ ]]` of the selected image, and of the image whose menu is open (`ImageEmbedHits.swift`).
    var selectedImageEmbed: NSRange?
    var imageEmbedMenuTarget: NSRange?

    // MARK: Wide-table overlay state
    /// Live NSScrollView per wide table; keyed by source-ID hash.
    var wideTableOverlays: [Int: WideTableOverlay] = [:]
    /// Persisted horizontal scroll offset per wide table; survives restyles.
    var tableHorizontalScrollOffsets: [Int: CGFloat] = [:]
    /// Fork: each live grid's measured height by table ordinal, which the styler reserves (`+TableGrid`).
    var tableGridHeights: [Int: CGFloat] = [:]
    var isUpdatingTableGrids = false
    /// Fork: a table edit is in progress, so its grid updates at once instead of on the next run-loop turn.
    var isEditingTableText = false
    /// Fork: a table cell's editor hides syntax like a read-only view until it has the keyboard.
    var hidesSyntaxUnlessFocused = false
    var hasEditingFocus = false
    /// Fork: the table cell editor that has the keyboard (`+TableGrid`).
    weak var focusedTableCell: TableCellEditor?
    /// Fork: for a table cell's editor, the cell it is.
    weak var tableCell: TableCellEditor?
    /// Fork: the table edit whose typing the next typed edit in the same cell continues (`+TableGrid`).
    var coalescingTableEdit: TableEdit?

    /// Fork: a right-click on a task box offers its markers; on a drawn image, goes to `onImageEmbed`. Checked before super,
    /// which moves the caret to the click — onto the box's line, revealing the raw `[ ]`.
    override func menu(for event: NSEvent) -> NSMenu? {
        if let hit = taskCheckboxHit(for: event) { return taskMarkerMenu(for: hit) }
        if showImageEmbedMenuIfHit(event: event) { return nil }
        if let onCalloutMenu, let hit = calloutTitleHit(for: event) {
            showCalloutMenu(for: hit, onCalloutMenu)
            return nil
        }
        if let onTextMenu, isEditable, let request = textMenuRequest(for: event) {
            onTextMenu(request)
            return nil
        }
        return super.menu(for: event)
    }

    /// While Writing Tools slide the text below an edit into place: the rest of the
    /// edited paragraph; fragments from its end on are not drawn (`NativeTextView+WritingTools`).
    var writingToolsHiddenRemainder: NSTextRange?
    /// Where each Writing Tools context starts in the document: its ranges are
    /// relative to it (a proofread's context is one paragraph, a rewrite's the document).
    var writingToolsContextStarts: [UUID: Int] = [:]

    /// Set by a layout fragment while it draws selected text that sits on an
    /// opaque fill: the fill hides the selection highlight, so the glyphs keep
    /// their own colour instead of `selectedTextColor` (#215). TextKit reads the
    /// getter below while it draws.
    var drawsSelectedTextInOwnColors = false

    override var selectedTextAttributes: [NSAttributedString.Key: Any] {
        get {
            var attributes = super.selectedTextAttributes
            if drawsSelectedTextInOwnColors { attributes[.foregroundColor] = nil }
            return attributes
        }
        set { super.selectedTextAttributes = newValue }
    }

    /// Whether the view held the keyboard when it last left a window.
    private var heldFocusOnRemoval = false
    /// Set when a parked editor is handed out again (`parkingKey`): the view
    /// takes the keyboard back if it had it, or ⌘Z after the way back goes to
    /// the window and does nothing.
    var returnsFocusAfterParking = false

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if let window, window !== newWindow {
            heldFocusOnRemoval = window.firstResponder === self
            NotificationCenter.default.removeObserver(self, name: NSWindow.willCloseNotification, object: window)
            reportFocusLossOnRemoval()
        }
        super.viewWillMove(toWindow: newWindow)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        (delegate as? NativeTextViewCoordinator)?.observeTopLineScroller()
        if let window {
            NotificationCenter.default.addObserver(
                self, selector: #selector(focusWindowWillClose(_:)),
                name: NSWindow.willCloseNotification, object: window
            )
        }
        reconcileRequestedFocus()
        if window != nil, returnsFocusAfterParking {
            returnsFocusAfterParking = false
            guard heldFocusOnRemoval else { return }
            // One turn later, and only if nothing else is being typed into (a new
            // note's title field). Not "the window holds it": a SwiftUI screen that
            // took focus leaves it on the hosting view when it goes.
            DispatchQueue.main.async { [weak self] in
                guard let self, let window = self.window, !(window.firstResponder is NSText) else { return }
                window.makeFirstResponder(self)
            }
        }
    }

    @objc private func focusWindowWillClose(_ notification: Notification) {
        reportFocusLossOnRemoval()
    }

    private func reportFocusLossOnRemoval() {
        hasPendingFocusRequest = false
        guard reportedFocus else { return }
        reportedFocus = false
        onFocusChange?(false)
    }

    override func becomeFirstResponder() -> Bool {
        let didBecome = super.becomeFirstResponder()
        if didBecome && !reportedFocus {
            reportedFocus = true
            onFocusChange?(true)
        }
        return tableGridDidBecomeFirstResponder(didBecome)
    }

    override func resignFirstResponder() -> Bool {
        let didResign = super.resignFirstResponder()
        if didResign && reportedFocus {
            reportedFocus = false
            onFocusChange?(false)
        }
        return tableGridDidResignFirstResponder(didResign)
    }

    func reconcileRequestedFocus() {
        guard hasPendingFocusRequest, let requestedFocus, let window else { return }
        // Consume before calling AppKit: responder callbacks can update the host.
        hasPendingFocusRequest = false
        if requestedFocus {
            if window.firstResponder !== self {
                window.makeFirstResponder(self)
            }
        } else if window.firstResponder === self {
            window.makeFirstResponder(nil)
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        // Forward appearance changes to the embedder's highlighter via its registered notification.
        if let name = configuration.services.syntaxHighlighter.appearanceDidChangeNotification {
            NotificationCenter.default.post(name: name, object: self)
        }
    }

    // setMarkedText skips textDidChange, so restyle the marked paragraph to apply markdown attrs.
    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        // Fork: composing keeps a line break before a sealed item, and passes the input hook by.
        var replacementRange = replacementRange
        let composer = delegate as? NativeTextViewCoordinator
        if let composer, !hasMarkedText() {
            if replacementRange.location == NSNotFound {
                let kept = composer.rangeKeepingLineBreak(self.selectedRange(), in: self)
                if kept != self.selectedRange() { replacementRange = kept }
            } else {
                replacementRange = composer.rangeKeepingLineBreak(replacementRange, in: self)
            }
        }
        composer?.isComposing = true
        defer { composer?.isComposing = false }
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        guard hasMarkedText(),
              let coord = delegate as? NativeTextViewCoordinator else { return }
        let marked = markedRange()
        guard marked.location != NSNotFound, marked.length > 0 else { return }
        // The composition mutated the storage without textDidChange, and
        // shouldChangeTextIn's own parse re-cached the PRE-edit string at the
        // current generation — bump so the restyle below reparses instead of
        // serving that stale document (same-length composition updates).
        coord.parseGeneration &+= 1
        // Census bookkeeping never saw this mutation → next census full-scans.
        coord.backtickCensusNeedsRescan = true
        let nsText = self.string as NSString
        let paragraph = nsText.paragraphRange(for: marked)
        coord.restyleParagraphs([paragraph], in: self)
    }

    deinit { caretIndicatorObservation?.invalidate() }
}
#endif
