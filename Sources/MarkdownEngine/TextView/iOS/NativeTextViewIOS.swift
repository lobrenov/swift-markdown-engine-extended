//
//  NativeTextViewIOS.swift
//  MarkdownEngine
//
//  The iOS editor: a TextKit 2 `UITextView` with the state the shared
//  styling, input and layout code reads from the macOS `NativeTextView`.
//

#if os(iOS)
import SwiftUI
import UIKit

final class NativeTextView: UITextView {
    var configuration: MarkdownEditorConfiguration = .default

    /// The pairs whose closers typing steps over (`MarkdownAutoPairs`). Every applied edit
    /// moves them; undo and redo forget them.
    var autoPairs: [AutoPair] = []

    weak var layoutBridge: LayoutBridge?
    var baseFont: UIFont = .systemFont(ofSize: UIFont.systemFontSize)

    /// See ``NativeTextViewWrapper/onTaskMarkerMenu``.
    var onTaskMarkerMenu: ((TaskMarkerMenuRequest) -> Void)?
    /// See ``NativeTextViewWrapper/onCalloutMenu``.
    var onCalloutMenu: ((CalloutMenuRequest) -> Void)?
    /// See ``NativeTextViewWrapper/onTaskCheckboxToggle``.
    var onTaskCheckboxToggle: ((Character) -> Void)?
    /// See ``NativeTextViewWrapper/onTagClick``.
    var onTagClick: ((String) -> Void)?
    /// Fork: see ``NativeTextViewWrapper/onTextMarkClick``.
    var onTextMarkClick: ((String) -> Void)?
    /// Fork: see ``NativeTextViewWrapper/onGutterClick``.
    var onGutterClick: ((ListGutterClick) -> Void)?
    /// See ``NativeTextViewWrapper/onTaskAttributeClick``.
    var onTaskAttributeClick: ((TaskAttributeClick) -> Void)?
    /// See ``NativeTextViewWrapper/onPasteImage``.
    var onPasteImage: ((UIPasteboard) -> String?)?
    /// What a paste reads.
    var pasteboard: UIPasteboard = .general
    /// The title line location of the callout whose menu is open.
    var calloutMenuTarget: Int?
    /// See ``NativeTextViewWrapper/imageEmbedMenu``.
    var imageEmbedMenu: ((ImageEmbedRequest) -> UIMenu?)?
    /// The `![[ ]]` of the selected image, and of the image whose menu is open (`ImageEmbedHits.swift`).
    var selectedImageEmbed: NSRange?
    var imageEmbedMenuTarget: NSRange?
    /// Skips the next scroll-to-caret, after an edit that places the caret itself.
    var suppressAutoRevealOnce = false
    /// What the selection and text delegates are reacting to: typing or a tap.
    var inputKind: EditorInputKind = .other

    /// Fork: the live table grids, each in its scroll view, by table ordinal (`+TableGrid`).
    var wideTableOverlays: [Int: WideTableOverlay] = [:]
    /// Fork: each table's sideways scroll offset.
    var tableHorizontalScrollOffsets: [Int: CGFloat] = [:]
    /// Fork: each document's `tableHorizontalScrollOffsets`, kept while another is shown.
    var tableScrollOffsetsByDocument: [String: [Int: CGFloat]] = [:]
    /// Fork: each live grid's measured height by table ordinal, which the styler reserves.
    var tableGridHeights: [Int: CGFloat] = [:]
    var isUpdatingTableGrids = false
    var pendingWideTableOverlayUpdate = false
    /// Fork: the text container width the grids were last laid out for.
    var tableGridWidth: CGFloat = 0
    /// Fork: a table edit is in progress (`+TableGrid`).
    var isEditingTableText = false
    /// Fork: a table cell's editor hides syntax like a read-only view until it has the keyboard.
    var hidesSyntaxUnlessFocused = false
    /// Fork: a table cell's editor has the keyboard.
    var hasEditingFocus = false
    /// Fork: the table cell editor that has the keyboard (`+TableGrid`). The editor reports focus while one does.
    weak var focusedTableCell: TableCellEditor? {
        didSet {
            guard focusedTableCell !== oldValue else { return }
            onFocusChange?(focusedTableCell != nil || isFirstResponder)
        }
    }
    /// Fork: for a table cell's editor, the cell it is.
    weak var tableCell: TableCellEditor?
    /// Fork: the input view every table cell takes while it has the keyboard (``SlashCommandProxy/tableInputView``).
    var tableInputView: UIView? {
        didSet { if tableInputView !== oldValue { focusedTableCell?.textView.reloadInputViews() } }
    }

    /// Fork: a table cell's is its host's `tableInputView` while there is one.
    override var inputView: UIView? {
        get { tableCell?.grid?.host?.tableInputView ?? super.inputView }
        set { super.inputView = newValue }
    }
    /// Fork: the table edit whose typing the next typed edit in the same cell continues (`+TableGrid`).
    var coalescingTableEdit: TableEdit?

    /// Fork: reports gaining and losing the keyboard (see ``NativeTextViewWrapper/isFocused``).
    var onFocusChange: ((Bool) -> Void)?
    /// Fork: `nil` leaves focus to UIKit. A value is the latest request from the embedder,
    /// pending until the view has a window.
    var requestedFocus: Bool? {
        didSet {
            guard requestedFocus != oldValue else { return }
            hasPendingFocusRequest = requestedFocus != nil
        }
    }
    private var hasPendingFocusRequest = false

    /// The attributes typed text starts with: the body font and paragraph style,
    /// so a heading's style never carries into the next line.
    var baseTypingAttributes: [NSAttributedString.Key: Any]?

    /// The embedder's header, above the text; it scrolls with it.
    private var headerHost: UIHostingController<AnyView>?
    private var headerHeight: CGFloat = 0
    /// The vertical text inset before the header's height is added.
    var bodyInsets = UIEdgeInsets.zero {
        didSet { applyInsets() }
    }

    init() {
        let layoutManager = NSTextLayoutManager()
        let container = NSTextContainer(size: CGSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        layoutManager.textContainer = container
        let contentStorage = NSTextContentStorage()
        contentStorage.addTextLayoutManager(layoutManager)
        super.init(frame: .zero, textContainer: container)
        container.textView = self
        gestures.textView = self
        for recognizer in [gestures.tap, gestures.press] {
            recognizer.delegate = gestures
            addGestureRecognizer(recognizer)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardDidShow),
                                               name: UIResponder.keyboardDidShowNotification, object: nil)
    }

    private let gestures = EditorGestures()
    /// Fork: shows the image menu (`ImageEmbedMenuButton.swift`).
    var imageMenuButton: UIButton?

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private var coordinator: NativeTextViewCoordinator? { delegate as? NativeTextViewCoordinator }

    /// The caret's syntax shows only while the keyboard is up (`revealsSyntax`).
    /// Fork: a table cell's editor reports its focus through its grid (`tableGridDidBecomeFirstResponder`).
    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        // Fork: a table cell's typing undoes through the host's `TableEdit`s, never its own text undo manager.
        if tableCell != nil, let manager = textUndoManager, manager.isUndoRegistrationEnabled { manager.disableUndoRegistration() }
        if became, !hidesSyntaxUnlessFocused {
            coordinator?.editingFocusDidChange(in: self)
            onFocusChange?(true)
        }
        return tableGridDidBecomeFirstResponder(became)
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned, !hidesSyntaxUnlessFocused {
            coordinator?.editingFocusDidChange(in: self)
            onFocusChange?(false)
        }
        return tableGridDidResignFirstResponder(resigned)
    }

    /// Fork: a table cell's undo is the document's, where its table edits are; its own text undo records nothing.
    override var undoManager: UndoManager? {
        tableCell?.grid?.host?.undoManager ?? super.undoManager
    }

    /// Fork: the text view's own undo manager, which `shouldChangeText` registers edits with.
    var textUndoManager: UndoManager? { super.undoManager }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        (delegate as? NativeTextViewCoordinator)?.observeTopLineScroller()
        reconcileRequestedFocus()
    }

    /// Fork: gives or drops the keyboard for a pending ``requestedFocus``.
    func reconcileRequestedFocus() {
        guard hasPendingFocusRequest, let requestedFocus, window != nil else { return }
        // Consumed first: the responder calls report back to the embedder.
        hasPendingFocusRequest = false
        // Fork: a table cell with the keyboard is the editor's focus.
        if requestedFocus, !isFirstResponder, focusedTableCell == nil {
            becomeFirstResponder()
        } else if !requestedFocus, let cell = focusedTableCell {
            cell.textView.resignFirstResponder()
        } else if !requestedFocus, isFirstResponder {
            resignFirstResponder()
        }
    }

    override var typingAttributes: [NSAttributedString.Key: Any] {
        // Fork: in the font of the text at the caret, so an inline prediction matches what it completes.
        get {
            guard var attributes = baseTypingAttributes else { return super.typingAttributes }
            if let base = attributes[.font] as? PlatformFont {
                attributes[.font] = TextStylingService.typingFont(at: selectedRange.location, in: textStorage, base: base)
            }
            return attributes
        }
        set { super.typingAttributes = baseTypingAttributes ?? newValue }
    }

    // MARK: Input kind

    override func insertText(_ text: String) {
        inputKind = .key
        defer { inputKind = .other }
        super.insertText(text)
    }

    override func deleteBackward() {
        inputKind = .key
        defer { inputKind = .other }
        super.deleteBackward()
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        inputKind = .click
        super.touchesEnded(touches, with: event)
        DispatchQueue.main.async { [weak self] in self?.inputKind = .other }
    }

    // MARK: Hardware keyboard

    override var keyCommands: [UIKeyCommand]? {
        var commands = [UIKeyCommand(input: "\t", modifierFlags: .shift, action: #selector(outdent))]
        // Fork: ← and ⇧→ step over a sealed marker.
        for (input, flags, move) in [
            (UIKeyCommand.inputLeftArrow, UIKeyModifierFlags(), NativeTextViewCoordinator.SealedMove.left),
            (UIKeyCommand.inputLeftArrow, .alternate, .left),
            (UIKeyCommand.inputLeftArrow, .shift, .extendLeft),
            (UIKeyCommand.inputRightArrow, .shift, .extendRight),
        ] where coordinator?.selectionAcrossSealedRun(move, in: self) != nil {
            let command = UIKeyCommand(input: input, modifierFlags: flags, action: #selector(sealedArrow(_:)))
            command.wantsPriorityOverSystemBehavior = true
            commands.append(command)
        }
        // Only a query: the inline preview's state stays set while the caret is in a link or image's source, and
        // iOS has no fallback for ↑/↓ that nothing consumes.
        if coordinator?.completionOwner == .query {
            for input in [UIKeyCommand.inputUpArrow, UIKeyCommand.inputDownArrow, UIKeyCommand.inputEscape, "\r"] {
                let command = UIKeyCommand(input: input, modifierFlags: [], action: #selector(completionKey(_:)))
                command.wantsPriorityOverSystemBehavior = true
                commands.append(command)
            }
        }
        return commands
    }

    /// Fork: see `keyCommands`.
    @objc func sealedArrow(_ command: UIKeyCommand) {
        let move: NativeTextViewCoordinator.SealedMove = command.input == UIKeyCommand.inputRightArrow ? .extendRight
            : command.modifierFlags.contains(.shift) ? .extendLeft : .left
        _ = coordinator?.moveAcrossSealedRun(move, byCharacter: command.modifierFlags != .alternate, in: self)
    }

    // MARK: Fork: capitals at an item's start

    /// The capitalisation to go back to once the caret leaves an item's start.
    private var capitalizationAwayFromItems: UITextAutocapitalizationType?

    /// The keyboard reads the hidden marker and prefix as text before the caret (`5 min: `), so it wouldn't
    /// capitalise an item's first letter: at its start the keyboard capitalises words.
    func fitAutocapitalization(atItemStart: Bool) {
        guard markedTextRange == nil else { return }
        if atItemStart, autocapitalizationType == .sentences {
            capitalizationAwayFromItems = autocapitalizationType
            autocapitalizationType = .words
        } else if !atItemStart, let original = capitalizationAwayFromItems {
            capitalizationAwayFromItems = nil
            autocapitalizationType = original
        } else {
            return
        }
        if isFirstResponder { reloadInputViews() }
    }

    // MARK: Fork: copying sealed markers

    private func extendedCopyText() -> String? {
        guard let coordinator else { return nil }
        let range = coordinator.copyRange(for: selectedRange, in: self)
        return range == selectedRange ? nil : (text as NSString).substring(with: range)
    }

    override func setMarkedText(_ markedText: String?, selectedRange: NSRange) {
        composing { super.setMarkedText(markedText, selectedRange: selectedRange) }
    }

    override func setAttributedMarkedText(_ markedText: NSAttributedString?, selectedRange: NSRange) {
        composing { super.setAttributedMarkedText(markedText, selectedRange: selectedRange) }
    }

    /// Fork: composing keeps a line break before a sealed item, and passes the input hook by.
    private func composing(_ set: () -> Void) {
        if let coordinator, markedTextRange == nil {
            let kept = coordinator.rangeKeepingLineBreak(self.selectedRange, in: self)
            if kept != self.selectedRange { self.selectedRange = kept }
        }
        coordinator?.isComposing = true
        defer { coordinator?.isComposing = false }
        set()
    }

    override func copy(_ sender: Any?) {
        guard let extended = extendedCopyText() else { return super.copy(sender) }
        pasteboard.string = extended
    }

    override func cut(_ sender: Any?) {
        guard isEditable, let extended = extendedCopyText() else { return super.cut(sender) }
        pasteboard.string = extended
        replaceCharacters(in: selectedRange, with: "")
    }

    @objc func outdent() {
        // Fork: in a table cell, Shift-Tab goes to the previous cell (off a list line).
        if let cell = tableCell, let grid = cell.grid, grid.handleKey(.backtab, from: cell) { return }
        _ = coordinator?.handleBacktab(self)
    }

    /// Fork: presses a table key took; their changes and ends are swallowed too.
    private var tablePresses: Set<UIPress> = []

    /// Fork: a hardware keyboard's Tab and arrows in a table cell move as on the Mac (`TableGridView.handleKey`);
    /// ↓ or ↑ beside a table enters it.
    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if presses.count == 1, let press = presses.first, let key = press.key, handlesTableKey(key) {
            tablePresses.insert(press)
            return
        }
        super.pressesBegan(presses, with: event)
    }

    override func pressesChanged(_ presses: Set<UIPress>, with event: UIPressesEvent?) {   // Fork
        let rest = presses.subtracting(tablePresses)
        if !rest.isEmpty { super.pressesChanged(rest, with: event) }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {   // Fork
        let rest = presses.subtracting(tablePresses)
        tablePresses.subtract(presses)
        if !rest.isEmpty { super.pressesEnded(rest, with: event) }
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {   // Fork
        let rest = presses.subtracting(tablePresses)
        tablePresses.subtract(presses)
        if !rest.isEmpty { super.pressesCancelled(rest, with: event) }
    }

    private func handlesTableKey(_ key: UIKey) -> Bool {
        guard key.modifierFlags.intersection([.shift, .control, .alternate, .command]).isEmpty else { return false }
        let tableKey: TableGridView.Key? = switch key.keyCode {
        case .keyboardTab: .tab
        case .keyboardUpArrow: .up
        case .keyboardDownArrow: .down
        case .keyboardLeftArrow: .left
        case .keyboardRightArrow: .right
        default: nil
        }
        guard let tableKey, coordinator?.completionOwner != .query else { return false }
        if let cell = tableCell, let grid = cell.grid { return grid.handleKey(tableKey, from: cell) }
        guard configuration.liveTables, focusedTableCell == nil, tableKey == .up || tableKey == .down else { return false }
        return enterTable(down: tableKey == .down)
    }

    /// ↑/↓ move through an open query's menu, ↵ confirms, esc closes, as on macOS (`+Completion`).
    @objc private func completionKey(_ command: UIKeyCommand) {
        guard let coordinator else { return }
        let key: InlinePreviewKey = switch command.input {
        case UIKeyCommand.inputUpArrow: .moveUp
        case UIKeyCommand.inputDownArrow: .moveDown
        case UIKeyCommand.inputEscape: .cancel
        default: .confirm
        }
        if !coordinator.routeCompletionKey(key), key == .confirm {
            insertText("\n")
        }
    }

    // MARK: Taps and presses

    /// A tap on a task box toggles it; on a drawn tag, goes to `onTagClick`; on a `[[ ]]` link, to `onLinkClick`; on a foldable callout's title row
    /// (outside its text), folds it. Fork: in the margin beside a gutter item, puts the caret in its prefix. Anywhere else it puts the caret there, as the tap that brings up the keyboard
    /// must: UIKit's finds the caret's place after the focus restyles the text, which puts it at the end.
    func handleTap(at point: CGPoint) {
        if let hit = taskCheckboxHit(atViewPoint: point) {
            toggleTaskCheckbox(hit)
            onTaskCheckboxToggle?(hit.marker)
        } else if let onTagClick, let tag = tagHit(atViewPoint: point) {
            onTagClick(tag)
        } else if let onTaskAttributeClick, let hit = taskAttributeHit(atViewPoint: point) {
            onTaskAttributeClick(taskAttributeClick(for: hit))
        } else if let target = wikiLinkHit(atViewPoint: point) {
            coordinator?.onLinkClick?(target)
        } else if let hit = calloutTitleHit(atViewPoint: point), toggleCalloutFold(hit) {
            return
        } else {
            let gutter = listGutterTapHit(at: point)   // Fork
            if let gutter, sendGutterClick(gutter) { return }
            let location = gutter?.caret ?? characterIndex(atViewPoint: point)
            let mark = onTextMarkClick == nil ? nil : textMarkHit(atViewPoint: point)   // Fork
            if !isFirstResponder { becomeFirstResponder() }
            setSelectedRange(NSRange(location: location, length: 0))
            if let mark { onTextMarkClick?(mark) }
        }
    }

    /// Press and hold on a task box, a callout title line or a drawn image opens its menu.
    func handlePress(at point: CGPoint) {
        if let onTaskMarkerMenu, let hit = taskCheckboxHit(atViewPoint: point) {
            onTaskMarkerMenu(taskMarkerMenuRequest(for: hit))
        } else if let onCalloutMenu, let hit = calloutTitleHit(atViewPoint: point) {
            showCalloutMenu(for: hit, onCalloutMenu)
        } else if let hit = imageEmbedHit(atViewPoint: point), let menu = imageEmbedMenu(for: hit.range) {
            showImageEmbedMenu(menu, at: point)
        }
    }

    func takesTap(at point: CGPoint) -> Bool {
        if taskCheckboxHit(atViewPoint: point) != nil { return true }
        if onTagClick != nil, tagHit(atViewPoint: point) != nil { return true }
        if onTextMarkClick != nil, textMarkHit(atViewPoint: point) != nil { return true }   // Fork
        if onTaskAttributeClick != nil, taskAttributeHit(atViewPoint: point) != nil { return true }
        if coordinator?.onLinkClick != nil, wikiLinkHit(atViewPoint: point) != nil { return true }
        if let hit = calloutTitleHit(atViewPoint: point), hit.header.fold.length == 1 { return true }
        if listGutterTapHit(at: point) != nil { return true }   // Fork
        return isEditable && !isFirstResponder
    }

    /// Fork: the gutter item a tap is beside (`+ListGutter`). Above the text is the header's, not the first item's,
    /// apart from the room a label above the first line takes.
    private func listGutterTapHit(at point: CGPoint) -> ListGutterHit? {
        guard isEditable, point.y >= textContainerOrigin.y - leadingCalloutPadding else { return nil }
        return listGutterHit(at: CGPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y))
    }

    /// Fork: the target of the `[[ ]]` link whose text is under a point. While the caret touches the link (with
    /// the keyboard up), a tap there places the caret instead.
    func wikiLinkHit(atViewPoint point: CGPoint) -> String? {
        guard let storage = optionalTextStorage, storage.length > 0 else { return nil }
        let index = characterIndex(atViewPoint: point)
        for location in [index, index - 1] where location >= 0 && location < storage.length {
            var range = NSRange()
            guard let target = storage.attribute(.link, at: location, effectiveRange: &range) as? String,
                  !isFirstResponder || selectedRange.location < range.location - 2
                    || selectedRange.location > NSMaxRange(range) + 2,
                  let start = position(from: beginningOfDocument, offset: range.location),
                  let end = position(from: start, offset: range.length),
                  let textRange = textRange(from: start, to: end) else { continue }
            if selectionRects(for: textRange).contains(where: { $0.rect.insetBy(dx: 0, dy: -4).contains(point) }) {
                return target
            }
        }
        return nil
    }

    func takesPress(at point: CGPoint) -> Bool {
        (onTaskMarkerMenu != nil && taskCheckboxHit(atViewPoint: point) != nil)
            || (onCalloutMenu != nil && calloutTitleHit(atViewPoint: point) != nil)
            || (imageEmbedMenu != nil && imageEmbedHit(atViewPoint: point) != nil)
    }

    /// Fork: a touch on a live table's grid is the grid's: the text's own taps, presses and loupe leave it alone
    /// (its scrolling doesn't).
    override func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        if recognizer.view === self, recognizer !== panGestureRecognizer, !wideTableOverlays.isEmpty {
            let point = recognizer.location(in: self)
            if wideTableOverlays.values.contains(where: { $0.point(inside: $0.convert(point, from: self), with: nil) }) {
                return false
            }
        }
        return super.gestureRecognizerShouldBegin(recognizer)
    }

    // MARK: Layout

    /// Lays out the whole document, so `sizeThatFits` measures all of it.
    func ensureFullLayout() {
        guard let layoutManager = textLayoutManager else { return }
        layoutManager.ensureLayout(for: layoutManager.documentRange)
    }

    /// Lays out the visible part of the document, as AppKit's `ensureLayout` would.
    func ensureVisibleLayout() {
        guard let layoutManager = textLayoutManager,
              let viewport = layoutManager.textViewportLayoutController.viewportRange else { return }
        layoutManager.ensureLayout(for: viewport)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // Fork: UIKit cuts a non-scrolling text view's text at its height on each resize; uncut, a line that wraps
        // past it has a caret rect before the view grows.
        if !isScrollEnabled, textContainer.size.height != .greatestFiniteMagnitude {
            textContainer.size.height = .greatestFiniteMagnitude
        }
        layoutHeader()
        // Fork: the live grids follow a width change (rotation, the first layout).
        // (Once the text can lay out: a width taken before then would leave the grids unbuilt.)
        let width = textContainer.size.width
        if configuration.liveTables, !hidesSyntaxUnlessFocused, layoutBridge != nil, coordinator?.didInitialFormatting == true,
           width > 0, width < 1e6, abs(width - tableGridWidth) > 0.5 {
            tableGridWidth = width
            _ = coordinator?.restyleTablesForWidthChange(in: self)
            updateWideTableOverlays(immediately: true)
        }
        // Fork: images fit the width once it's known.
        RunLoop.main.perform { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.coordinator?.restyleImageEmbedsIfWidthChanged(in: self)
            }
        }
    }

    // MARK: Fork: image paste

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if action == #selector(paste(_:)), onPasteImage != nil, isEditable, pasteboard.hasImages || pasteboard.hasURLs { return true }
        return super.canPerformAction(action, withSender: sender)
    }

    /// An image or a file URL on the pasteboard goes to `onPasteImage`, and its embed goes on its own line. A URL pasted over
    /// selected text makes a Markdown link.
    override func paste(_ sender: Any?) {
        if isEditable, selectedRange.length > 0, let pasted = pasteboard.string,
           let link = LinkPaste.link(pasting: pasted, over: (text as NSString).substring(with: selectedRange)) {
            return replaceCharacters(in: selectedRange, with: link)
        }
        if let onPasteImage, pasteboard.hasImages || pasteboard.urls?.contains(where: \.isFileURL) == true,
           let embed = onPasteImage(pasteboard), !embed.isEmpty {
            let selection = selectedRange
            let text = self.text as NSString
            let before = selection.location > 0 && text.character(at: selection.location - 1) != 0x0A ? "\n" : ""
            let after = NSMaxRange(selection) < text.length && text.character(at: NSMaxRange(selection)) != 0x0A ? "\n" : ""
            return replaceCharacters(in: selection, with: before + embed + after)
        }
        // Fork: the input hook and the sealed marker guard take a paste here, as UIKit keeps an undo for one the
        // delegate refuses. The pasteboard is read only for them.
        guard isEditable, let coordinator, coordinator.guardsPaste, !pasteboard.hasImages,
              let pasted = pasteboard.string else { return super.paste(sender) }
        let selection = selectedRange
        coordinator.paste(pasted, in: self) { range in
            // UIKit's own paste would take the selection, and ask the hook again.
            guard coordinator.onTextInput != nil || range != selection else { return super.paste(sender) }
            replaceCharacters(in: range, with: pasted)
            undoManager?.setActionName("Paste")
        }
    }

    // MARK: Keyboard bar

    private var keyboardBarHost: UIHostingController<AnyView>?

    func setKeyboardBar(_ bar: AnyView?) {
        guard let bar else {
            guard keyboardBarHost != nil else { return }
            keyboardBarHost = nil
            inputAccessoryView = nil
            if isFirstResponder { reloadInputViews() }
            return
        }
        if let keyboardBarHost {
            keyboardBarHost.rootView = bar
            fitKeyboardBar()
            return
        }
        let host = UIHostingController(rootView: bar)
        host.view.backgroundColor = .clear
        host.safeAreaRegions = []
        let container = KeyboardBarContainer(frame: CGRect(x: 0, y: 0, width: 0, height: 52))
        container.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.view.frame = container.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.addSubview(host.view)
        keyboardBarHost = host
        inputAccessoryView = container
        fitKeyboardBar()
        if isFirstResponder { reloadInputViews() }
    }

    /// Fork: makes the bar's container as tall as its content, which can grow above the bar (a list of
    /// choices), and keeps the caret above it.
    private func fitKeyboardBar() {
        guard let host = keyboardBarHost, let container = inputAccessoryView as? KeyboardBarContainer else { return }
        let width = container.bounds.width > 0 ? container.bounds.width : window?.bounds.width ?? 390
        let height = host.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude)).height.rounded(.up)
        guard height != container.height else { return }
        container.height = height
        revealCaretAboveKeyboardBarSoon()
    }

    /// How far the caret stays above the keyboard bar.
    private static let keyboardBarMargin: CGFloat = 12

    @objc private func keyboardDidShow() {
        revealCaretAboveKeyboardBar()
    }

    private var isRevealPending = false

    /// After the caret moves or the text changes, once UIKit has scrolled the caret into view. Requests made
    /// before it runs share it.
    func revealCaretAboveKeyboardBarSoon() {
        // Fork: a table cell's caret is revealed by its host, which has the bar and scrolls.
        if let host = tableCell?.grid?.host { return host.revealCaretAboveKeyboardBarSoon() }
        guard !isRevealPending else { return }
        isRevealPending = true
        DispatchQueue.main.async { [weak self] in
            self?.isRevealPending = false
            self?.revealCaretAboveKeyboardBar()
        }
    }

    /// Scrolls the text, or the scroll view it sits in, so the caret clears the keyboard bar, which floats over
    /// the text above the keyboard.
    func revealCaretAboveKeyboardBar() {
        if let host = tableCell?.grid?.host { return host.revealCaretAboveKeyboardBar() }
        // Fork: the caret is the focused table cell's while one has the keyboard.
        let target = focusedTableCell?.textView ?? self
        guard target.isFirstResponder, let bar = keyboardBarHost?.view, let barScreen = bar.window?.screen,
              let screen = window?.screen, let caret = target.selectedTextRange?.end else { return }
        var view: UIView? = isScrollEnabled ? self : superview
        while let candidate = view, !(candidate is UIScrollView) { view = candidate.superview }
        guard let scrollView = view as? UIScrollView else { return }
        let caretRect = target.convert(target.caretRect(for: caret), to: screen.coordinateSpace)
        let barTop = bar.convert(bar.bounds, to: barScreen.coordinateSpace).minY
        let overlap = caretRect.maxY + Self.keyboardBarMargin - barTop
        guard overlap > 0 else { return }
        let maxOffset = scrollView.contentSize.height + scrollView.adjustedContentInset.bottom - scrollView.bounds.height
        let y = min(scrollView.contentOffset.y + overlap, max(maxOffset, scrollView.contentOffset.y))
        scrollView.setContentOffset(CGPoint(x: scrollView.contentOffset.x, y: y), animated: false)
    }

    // MARK: Header

    func setHeader(_ header: AnyView?) {
        guard let header else {
            headerHost?.view.removeFromSuperview()
            headerHost = nil
            headerHeight = 0
            applyInsets()
            return
        }
        if let headerHost {
            headerHost.rootView = header
        } else {
            let host = UIHostingController(rootView: header)
            host.view.backgroundColor = .clear
            host.sizingOptions = .intrinsicContentSize
            addSubview(host.view)
            headerHost = host
        }
        setNeedsLayout()
    }

    private func layoutHeader() {
        guard let view = headerHost?.view else { return }
        let width = bounds.width
        guard width > 0 else { return }
        let height = ceil(view.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height)
        view.frame = CGRect(x: 0, y: 0, width: width, height: height)
        if abs(height - headerHeight) > 0.5 {
            headerHeight = height
            applyInsets()
        }
    }

    func applyInsets() {
        var insets = bodyInsets
        insets.top += headerHeight + leadingCalloutPadding
        if textContainerInset != insets { textContainerInset = insets }
    }
}
/// The editor's own tap and press, which the text view's gestures wait for. The tap begins over a task box, a link,
/// a callout title line or a gutter item's margin (Fork), and anywhere while the editor doesn't have the keyboard;
/// the press begins over a task box, a callout title line or an image. Everywhere else the text view behaves as usual.
private final class EditorGestures: NSObject, UIGestureRecognizerDelegate {
    weak var textView: NativeTextView?
    lazy var tap = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
    lazy var press: UILongPressGestureRecognizer = {
        let press = UILongPressGestureRecognizer(target: self, action: #selector(pressed(_:)))
        press.minimumPressDuration = 0.4
        return press
    }()

    @objc private func tapped(_ recognizer: UITapGestureRecognizer) {
        textView?.handleTap(at: recognizer.location(in: textView))
    }

    @objc private func pressed(_ recognizer: UILongPressGestureRecognizer) {
        guard recognizer.state == .began else { return }
        textView?.handlePress(at: recognizer.location(in: textView))
    }

    /// Fork: a touch in a live table's grid is the grid's: its cells are editors with their own taps.
    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        var view = touch.view
        while let current = view, current !== textView {
            if current is WideTableOverlay { return false }
            view = current.superview
        }
        return true
    }

    func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        guard let textView else { return false }
        let point = recognizer.location(in: textView)
        return recognizer === tap ? textView.takesTap(at: point) : textView.takesPress(at: point)
    }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer,
                           shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        other.view === textView && other !== tap && other !== press
    }
}

/// Fork: the keyboard bar's container. The keyboard sizes it by its intrinsic height.
private final class KeyboardBarContainer: UIView {
    var height: CGFloat = 52 {
        didSet { if height != oldValue { invalidateIntrinsicContentSize() } }
    }

    override var intrinsicContentSize: CGSize { CGSize(width: UIView.noIntrinsicMetric, height: height) }
}
#endif
