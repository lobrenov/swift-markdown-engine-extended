//
//  NativeTextViewWrapperIOS.swift
//  MarkdownEngine
//
//  The SwiftUI entry point on iOS, with the macOS wrapper's API where iOS
//  has an equivalent. The text view scrolls itself; the header scrolls with it.
//

#if os(iOS)
import SwiftUI
import UIKit

public struct NativeTextViewWrapper: UIViewRepresentable {
    public typealias Coordinator = NativeTextViewCoordinator
    public typealias UIViewType = UITextView

    @Binding public var text: String
    @Binding public var isWikiLinkActive: Bool
    public var configuration: MarkdownEditorConfiguration
    public var fontName: String
    public var fontSize: CGFloat
    public var documentId: String
    public var isEditable: Bool
    /// Fork: two-way keyboard focus, as on macOS. Set, it follows the editor gaining and losing the keyboard, and
    /// setting it gives or drops the keyboard. Without a binding, focus is UIKit's alone.
    public var isFocused: Binding<Bool>?
    public var onLinkClick: ((String) -> Void)?
    /// A view above the text that scrolls with it (a title and properties, say).
    public var header: AnyView?
    public var onSlashCommandChange: ((SlashCommandState?) -> Void)?
    /// ↑/↓/↵/esc from a hardware keyboard while a slash, link, embed or tag query is open (on iOS only a query takes
    /// them). Return `true` to consume the key; esc closes the query in the engine.
    public var onInlinePreviewKey: ((InlinePreviewKey) -> Bool)?
    /// Fork: the 0-based first and last lines (of the editor's text) at least partly visible, reported as they change while
    /// scrolling and after a document switch.
    public var onVisibleLines: ((ClosedRange<Int>) -> Void)?
    public var slashCommandProxy: SlashCommandProxy?
    /// A press and hold on a task box: the embedder shows the marker menu.
    public var onTaskMarkerMenu: ((TaskMarkerMenuRequest) -> Void)?
    /// A press and hold on a callout's title line: the embedder shows the callout menu.
    public var onCalloutMenu: ((CalloutMenuRequest) -> Void)?
    /// A tap toggled a task box from this marker, for the embedder's haptics.
    public var onTaskCheckboxToggle: ((Character) -> Void)?
    /// A tap on a drawn `#tag` (with `configuration.tags` set), with the tag as written, without `#`.
    public var onTagClick: ((String) -> Void)?
    /// Fork: a tap on a span `configuration.textMarks` marked, with its id. The tap also places the caret.
    public var onTextMarkClick: ((String) -> Void)?
    /// Fork: asked before each edit the user makes (Return, Backspace, typing, pasting), except while composing
    /// marked text. Return an edit to make in its place, as one undo step, or nil to carry on.
    public var onTextInput: ((EditorTextInput) -> EditorTextEdit?)?
    /// Fork: a tap on a gutter item's label (`ListStyle.gutterPrefix`), in place of putting the caret there.
    public var onGutterClick: ((ListGutterClick) -> Void)?
    /// Fork: the caret or selection changed.
    public var onCaretChange: (() -> Void)?
    /// A tap on a drawn task attribute (a due-date or parent pill, with `configuration.taskAttributes` set).
    public var onTaskAttributeClick: ((TaskAttributeClick) -> Void)?
    /// A bar above the keyboard while the editor has it (the embedder's formatting bar). It's hosted outside the
    /// SwiftUI hierarchy, so it gets no environment from here.
    public var keyboardBar: AnyView?
    /// Fork: a paste while the pasteboard has an image. Return the embed to insert on its own line (e.g.
    /// `![[Pasted image.png]]`), or nil to paste as usual.
    public var onPasteImage: ((UIPasteboard) -> String?)?
    /// Fork: a press and hold on a drawn image shows this menu there; nil shows none.
    public var imageEmbedMenu: ((ImageEmbedRequest) -> UIMenu?)?

    public init(
        text: Binding<String>,
        isWikiLinkActive: Binding<Bool> = .constant(false),
        configuration: MarkdownEditorConfiguration = .default,
        fontName: String,
        fontSize: CGFloat,
        documentId: String,
        isEditable: Bool = true,
        isFocused: Binding<Bool>? = nil,
        onLinkClick: ((String) -> Void)? = nil,
        header: AnyView? = nil,
        onSlashCommandChange: ((SlashCommandState?) -> Void)? = nil,
        onInlinePreviewKey: ((InlinePreviewKey) -> Bool)? = nil,
        slashCommandProxy: SlashCommandProxy? = nil,
        onTaskMarkerMenu: ((TaskMarkerMenuRequest) -> Void)? = nil,
        onCalloutMenu: ((CalloutMenuRequest) -> Void)? = nil,
        onTaskCheckboxToggle: ((Character) -> Void)? = nil,
        keyboardBar: AnyView? = nil,
        onPasteImage: ((UIPasteboard) -> String?)? = nil,
        imageEmbedMenu: ((ImageEmbedRequest) -> UIMenu?)? = nil,
        onTagClick: ((String) -> Void)? = nil,
        onTaskAttributeClick: ((TaskAttributeClick) -> Void)? = nil,
        onVisibleLines: ((ClosedRange<Int>) -> Void)? = nil,
        onTextMarkClick: ((String) -> Void)? = nil,
        onTextInput: ((EditorTextInput) -> EditorTextEdit?)? = nil,
        onGutterClick: ((ListGutterClick) -> Void)? = nil,
        onCaretChange: (() -> Void)? = nil
    ) {
        self.onCaretChange = onCaretChange
        self.onTextInput = onTextInput
        self.onGutterClick = onGutterClick
        self._text = text
        self._isWikiLinkActive = isWikiLinkActive
        self.configuration = configuration
        self.fontName = fontName
        self.fontSize = fontSize
        self.documentId = documentId
        self.isEditable = isEditable
        self.isFocused = isFocused
        self.onLinkClick = onLinkClick
        self.header = header
        self.onSlashCommandChange = onSlashCommandChange
        self.onInlinePreviewKey = onInlinePreviewKey
        self.slashCommandProxy = slashCommandProxy
        self.onTaskMarkerMenu = onTaskMarkerMenu
        self.onCalloutMenu = onCalloutMenu
        self.onTaskCheckboxToggle = onTaskCheckboxToggle
        self.keyboardBar = keyboardBar
        self.onPasteImage = onPasteImage
        self.imageEmbedMenu = imageEmbedMenu
        self.onTagClick = onTagClick
        self.onTaskAttributeClick = onTaskAttributeClick
        self.onVisibleLines = onVisibleLines
        self.onTextMarkClick = onTextMarkClick
    }

    public func makeCoordinator() -> Coordinator {
        let coordinator = NativeTextViewCoordinator(
            text: $text,
            fontName: fontName,
            fontSize: fontSize,
            isWikiLinkActive: $isWikiLinkActive,
            onLinkClick: onLinkClick,
            onInlineSelectionChange: nil
        )
        coordinator.documentId = documentId
        coordinator.configuration = configuration
        coordinator.lastImageFingerprint = configuration.services.images.fingerprint()
        coordinator.lastWikiFingerprint = configuration.linkStyleFingerprint
        return coordinator
    }

    public func makeUIView(context: Context) -> UITextView {
        let textView = NativeTextView()
        let coordinator = context.coordinator
        guard let textLayoutManager = textView.textLayoutManager else {
            fatalError("UITextView did not create a TextKit 2 stack")
        }
        textView.textContainer.lineFragmentPadding = 0
        textView.textContainer.widthTracksTextView = true
        textView.bodyInsets = insets
        textView.backgroundColor = .clear
        textView.isScrollEnabled = configuration.heightBehavior == .scrolls
        textView.alwaysBounceVertical = configuration.heightBehavior == .scrolls
        textView.keyboardDismissMode = .interactive
        textView.smartDashesType = .no
        textView.smartQuotesType = configuration.spellChecking.automaticQuoteSubstitution ? .yes : .no

        let layoutDelegate = MarkdownLayoutManagerDelegate()
        coordinator.layoutDelegate = layoutDelegate
        textLayoutManager.delegate = layoutDelegate
        let bridge = LayoutBridge(textLayoutManager)
        coordinator.layoutBridge = bridge
        textView.layoutBridge = bridge

        textView.configuration = configuration
        configuration.theme.apply(to: textView)
        textView.insertionPointColor = configuration.theme.bodyText
        textView.isEditable = isEditable
        let font = UIFont.named(fontName, size: fontSize) ?? .systemFont(ofSize: fontSize)
        textView.font = font
        textView.baseFont = font
        textView.baseTypingAttributes = baseTypingAttributes()

        let initialState = WikiLinkService.makeDisplayState(from: text) { configuration.services.wikiLinks.name(forID: $0) }
        textView.string = initialState.display
        textView.delegate = coordinator
        coordinator.textView = textView
        coordinator.wikiLinkMetadata = initialState.metadata
        coordinator.onSlashCommandChange = onSlashCommandChange
        coordinator.onVisibleLines = onVisibleLines
        coordinator.observeTopLineScroller()
        coordinator.onInlinePreviewKey = onInlinePreviewKey
        slashCommandProxy?.coordinator = coordinator
        textView.onTaskMarkerMenu = onTaskMarkerMenu
        textView.onCalloutMenu = onCalloutMenu
        textView.onTaskCheckboxToggle = onTaskCheckboxToggle
        textView.onTagClick = onTagClick
        textView.onTextMarkClick = onTextMarkClick   // Fork
        textView.onGutterClick = onGutterClick
        coordinator.onTextInput = onTextInput
        coordinator.onCaretChange = onCaretChange
        textView.onTaskAttributeClick = onTaskAttributeClick
        textView.onPasteImage = onPasteImage
        textView.imageEmbedMenu = imageEmbedMenu
        textView.setHeader(header)
        textView.setKeyboardBar(keyboardBar)
        coordinator.isFocused = isFocused
        textView.onFocusChange = { [weak coordinator] focused in coordinator?.reportFocusChange(focused) }
        textView.requestedFocus = isFocused?.wrappedValue
        return textView
    }

    /// In `.fitsContent`, the height of all the text at the proposed width.
    public func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        guard configuration.heightBehavior == .fitsContent, let width = proposal.width, width > 0 else { return nil }
        (uiView as? NativeTextView)?.ensureFullLayout()
        let height = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
        return CGSize(width: width, height: ceil(height))
    }

    public func updateUIView(_ uiView: UITextView, context: Context) {
        guard let textView = uiView as? NativeTextView else { return }
        let coordinator = context.coordinator
        coordinator.refresh(text: $text, isWikiLinkActive: $isWikiLinkActive, onLinkClick: onLinkClick)
        coordinator.onSlashCommandChange = onSlashCommandChange
        coordinator.onVisibleLines = onVisibleLines
        coordinator.observeTopLineScroller()
        coordinator.onInlinePreviewKey = onInlinePreviewKey
        slashCommandProxy?.coordinator = coordinator
        textView.onTaskMarkerMenu = onTaskMarkerMenu
        textView.onCalloutMenu = onCalloutMenu
        textView.onTaskCheckboxToggle = onTaskCheckboxToggle
        textView.onTagClick = onTagClick
        textView.onTextMarkClick = onTextMarkClick   // Fork
        textView.onGutterClick = onGutterClick
        coordinator.onTextInput = onTextInput
        coordinator.onCaretChange = onCaretChange
        textView.onTaskAttributeClick = onTaskAttributeClick
        textView.onPasteImage = onPasteImage
        textView.imageEmbedMenu = imageEmbedMenu
        textView.setHeader(header)
        textView.setKeyboardBar(keyboardBar)
        textView.bodyInsets = insets
        coordinator.isFocused = isFocused
        textView.requestedFocus = isFocused?.wrappedValue
        textView.reconcileRequestedFocus()

        let isNodeSwitch = coordinator.documentId != documentId
        if isNodeSwitch { coordinator.configuration.calloutFoldOverrides = [:] }

        // Input behaviour, extensions, services and theme, as the macOS wrapper syncs them.
        // Fork: a changed list or heading style restyles in place.
        coordinator.restyleForListStyle(configuration, in: textView)
        if configuration.extensionRegistry.fingerprint != coordinator.configuration.extensionRegistry.fingerprint {
            coordinator.configuration.extensions = configuration.extensions
            textView.configuration.extensions = configuration.extensions
            coordinator.configuration.directives = configuration.directives
            textView.configuration.directives = configuration.directives
            coordinator.configuration.directiveSettings = configuration.directiveSettings
            textView.configuration.directiveSettings = configuration.directiveSettings
            coordinator.cachedParsedDocument = nil
            restyleAll(textView, coordinator)
        }
        let newImageFingerprint = configuration.services.images.fingerprint()
        let newWikiFingerprint = configuration.linkStyleFingerprint
        if newImageFingerprint != coordinator.lastImageFingerprint || newWikiFingerprint != coordinator.lastWikiFingerprint {
            let imageChanged = newImageFingerprint != coordinator.lastImageFingerprint
            coordinator.lastImageFingerprint = newImageFingerprint
            coordinator.lastWikiFingerprint = newWikiFingerprint
            coordinator.configuration.services = configuration.services
            textView.configuration.services = configuration.services
            // Fork: the task-attribute pills follow the embedder's closures (a new project, a new day).
            coordinator.configuration.taskAttributes = configuration.taskAttributes
            textView.configuration.taskAttributes = configuration.taskAttributes
            coordinator.cachedParsedDocument = nil
            if imageChanged, let layoutManager = textView.textLayoutManager {
                layoutManager.invalidateLayout(for: layoutManager.documentRange)
            }
            restyleAll(textView, coordinator)
        }
        if configuration.theme != coordinator.configuration.theme {
            coordinator.configuration.theme = configuration.theme
            textView.configuration.theme = configuration.theme
            coordinator.configuration.taskCheckbox = configuration.taskCheckbox
            textView.configuration.taskCheckbox = configuration.taskCheckbox
            coordinator.configuration.inlineCode = configuration.inlineCode
            textView.configuration.inlineCode = configuration.inlineCode
            coordinator.configuration.extensions = configuration.extensions
            textView.configuration.extensions = configuration.extensions
            coordinator.configuration.callouts = configuration.callouts
            textView.configuration.callouts = configuration.callouts
            coordinator.configuration.tags = configuration.tags
            textView.configuration.tags = configuration.tags
            coordinator.configuration.taskAttributes = configuration.taskAttributes
            textView.configuration.taskAttributes = configuration.taskAttributes
            coordinator.configuration.services = configuration.services
            textView.configuration.services = configuration.services
            coordinator.cachedParsedDocument = nil
            configuration.theme.apply(to: textView)
            restyleAll(textView, coordinator)
            if let layoutManager = textView.textLayoutManager {
                layoutManager.invalidateLayout(for: layoutManager.documentRange)
            }
            textView.setNeedsDisplay()
        }
        textView.isEditable = isEditable
        textView.insertionPointColor = coordinator.resolvedCaretColor ?? coordinator.configuration.theme.bodyText

        let fontChanged = coordinator.fontName != fontName || coordinator.fontSize != fontSize
        if coordinator.didInitialFormatting, coordinator.lastSyncedText == text, !fontChanged, !isNodeSwitch {
            return
        }
        if fontChanged { coordinator.didInitialFormatting = false }
        if isNodeSwitch {
            if let outgoingId = coordinator.documentId {
                coordinator.scrollOffsets[outgoingId] = textView.contentOffset.y
                // Fork: each document keeps its tables' sideways offsets; the incoming one's grids start afresh.
                textView.tableScrollOffsetsByDocument[outgoingId] = textView.tableHorizontalScrollOffsets
            }
            textView.removeAllWideTableOverlays()
            textView.tableHorizontalScrollOffsets = textView.tableScrollOffsetsByDocument[documentId] ?? [:]
            coordinator.noteSelection(for: coordinator.documentId, in: textView)
            coordinator.documentId = documentId
            // Fork: typing undoes through UIKit's own manager, one for the view, so a switch starts it afresh.
            textView.undoManager?.removeAllActions()
            coordinator.didInitialFormatting = false
            coordinator.didEnsureLayoutForCurrentDocument = false
            coordinator.resetImageEmbedState()
            coordinator.dismissSlashCommand()
        }
        let font = UIFont.named(fontName, size: fontSize) ?? .systemFont(ofSize: fontSize)
        textView.font = font
        textView.baseFont = font
        coordinator.fontName = fontName
        coordinator.fontSize = fontSize
        textView.baseTypingAttributes = baseTypingAttributes(layoutBridge: coordinator.layoutBridge)
        if !isNodeSwitch {
            coordinator.noteUndoBaseline(for: documentId, text: textView.string)
        }
        coordinator.rebuildTextStorageAndStyle(textView, from: text, invalidateLayout: isNodeSwitch,
                                               restoring: coordinator.selectionToRestore(for: documentId, text: text))
        if isNodeSwitch {
            let saved = coordinator.scrollOffsets[documentId] ?? -textView.adjustedContentInset.top
            textView.setContentOffset(CGPoint(x: 0, y: saved), animated: false)
            coordinator.reportedLines = nil
            coordinator.reportVisibleLines()
        }
        coordinator.didInitialFormatting = true
        // Fork: the grids were just laid out at this width.
        textView.tableGridWidth = textView.textContainer.size.width
    }

    private var insets: UIEdgeInsets {
        UIEdgeInsets(
            top: configuration.textInsets.vertical,
            left: configuration.textInsets.leading,
            bottom: configuration.textInsets.vertical,
            right: configuration.textInsets.trailing
        )
    }

    private func baseTypingAttributes(layoutBridge: LayoutBridge? = nil) -> [NSAttributedString.Key: Any] {
        let (font, paragraphStyle) = TextStylingService.makeBaseFontAndStyle(
            fontName: fontName,
            fontSize: fontSize,
            layoutBridge: layoutBridge,
            configuration: configuration
        )
        return [.font: font, .paragraphStyle: paragraphStyle, .foregroundColor: configuration.theme.bodyText]
    }

    private func restyleAll(_ textView: NativeTextView, _ coordinator: Coordinator) {
        let fullRange = NSRange(location: 0, length: (textView.string as NSString).length)
        if fullRange.length > 0 { coordinator.restyleParagraphs([fullRange], in: textView) }
    }
}
#endif
