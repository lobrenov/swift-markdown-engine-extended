//
//  MarkdownEditorConfiguration.swift
//  MarkdownEngine
//
//  Created by Luca Chen on 16.03.26.
//
//  Centralized configuration for the Markdown editor engine.
//
//  This struct exposes every spacing, sizing, and behavior knob that is
//  shared across the engine. The defaults reproduce the historical
//  Nodes-app behavior, so passing `.default` keeps existing rendering
//  pixel-identical. Embedders that want a different look-and-feel can
//  override individual fields without forking the engine.
//

#if canImport(AppKit)
import AppKit
#else
import UIKit
#endif
import Foundation
import MarkdownEngineSyntax

// MARK: - Top-level Configuration

/// All tunable values for the Markdown editor engine grouped by concern.
///
/// The struct is deliberately flat-with-nested-groups: top level holds
/// orthogonal feature areas (markers, code blocks, lists, …), each group
/// owns the values that belong together. Default values are the production
/// defaults used by the Nodes app and have been chosen empirically.
public struct MarkdownEditorConfiguration: Sendable {

    public var theme: MarkdownEditorTheme
    public var services: MarkdownEditorServices
    public var markers: MarkerStyle
    public var codeBlock: CodeBlockStyle
    public var inlineCode: InlineCodeStyle
    public var lists: ListStyle
    public var taskCheckbox: TaskCheckboxStyle
    public var headings: HeadingStyle
    public var imageEmbed: ImageEmbedStyle
    public var blockLatex: BlockLatexStyle
    public var inlineLatex: InlineLatexStyle
    public var blockquote: BlockquoteStyle
    public var thematicBreak: ThematicBreakStyle
    public var link: LinkStyle
    public var paragraph: ParagraphStyle
    public var overscroll: OverscrollPolicy
    public var dragSelection: DragSelectionPolicy
    public var safeAreaInsets: SafeAreaInsets
    public var scrollers: ScrollersPolicy
    public var textInsets: TextInsets
    /// Centered reading-column width; wide tables break out to full width. nil = full width (default).
    public var readingWidth: CGFloat?
    /// Whether table images reflow at every width change during live window resize.
    /// Set to false to retain their images while dragging and reflow synchronously
    /// when resizing ends, including any final width delivered by the host afterward.
    public var rendersTablesDuringLiveResize: Bool
    public var spellChecking: SpellCheckingPolicy
    /// How the editor resolves its own height.
    ///
    /// - `.scrolls` (default): the editor scrolls internally within whatever
    ///   height SwiftUI gives it. This is the historical behavior.
    /// - `.fitsContent`: the editor grows to fit its content and reports that
    ///   height to SwiftUI, so an enclosing `ScrollView` scrolls the page
    ///   instead of a nested internal scroller. The editor re-reports its
    ///   height per keystroke as well as after async content changes (image
    ///   loads, font-size changes, header band resizes).
    ///
    /// Switching at runtime is supported; the editor reconfigures immediately
    /// (scroller visibility, overscroll, inflation, and intrinsic size all
    /// update in the same SwiftUI update cycle).
    ///
    /// - SeeAlso: ``HeightBehavior``
    public var heightBehavior: HeightBehavior
    /// Present the document as raw Markdown source: no syntax hiding, no
    /// styling, no wiki-link display transform (`[[Name|UUID]]` shows verbatim).
    /// Stays editable, but smart input (list continuation, auto-wrap, ⇧⇥) is off.
    /// Runtime-switchable; a flip rebuilds immediately and drops the document's
    /// undo stack (actions from the other mode would replay at stale ranges).
    public var rawSourceMode: Bool
    /// Opt-in constructs beyond pure markdown (e.g. `==highlight==`). Empty by
    /// default: unregistered syntax stays literal text. Order defines match
    /// precedence among extensions; built-in constructs always win first.
    public var extensions: [any MarkdownExtension]
    /// Let the caret and the I-beam take the ink of the extension span they sit
    /// in, instead of `theme.bodyText` and the plain system pointer.
    ///
    /// Off by default. It only matters for an extension that INVERTS its
    /// content (dark ink on a light block), where both cursors would otherwise
    /// be drawn in the block's own color and disappear inside it. An extension
    /// whose `contentAttributes` set no foreground is unaffected either way —
    /// so this stays the embedder's explicit decision rather than something the
    /// engine infers from a color it happens to see.
    public var cursorFollowsSpanInk: Bool
    /// Opt-in inline commands (e.g. `@font(size: 18){text}`). Empty by
    /// default: an unregistered name stays literal text. Order defines match
    /// precedence among directives; built-in constructs always win first.
    public var directives: [any MarkdownDirective]
    /// Marker configuration for ``directives`` (default `@`).
    public var directiveSettings: DirectiveRegistrySettings
    /// Fork: draws Obsidian callouts (`> [!type] Title`) as panels. nil keeps them plain quotes.
    public var callouts: CalloutStyle? = nil
    /// Fork: reads `#tags` and draws them as bubbles. nil keeps them plain text.
    public var tags: TagStyle? = nil
    /// Fork: reads a task line's `>YYYY-MM-DD` and `@[[Title]]` and draws them as pills. nil reads none: they stay text.
    public var taskAttributes: TaskAttributeStyle? = nil
    /// Fork: marks spans of plain text, as attributes only (the text never changes), and reports clicks on them
    /// (`onTextMarkClick`). Called with the text of each paragraph, heading or quote the restyle covers (its source
    /// without the line ending), or of each list item's content (after its marker and any checkbox), and returns the
    /// spans to mark, as UTF-16 offsets within that text. Only a span lying entirely within plain text is kept: one
    /// that touches code, markup (`**`, link destinations, `[[ ]]`, quote markers, task attributes), or reaches past
    /// the text is dropped. Marks apply after the normal styling and win over it, including over a link's colour.
    /// It runs on the main thread for every block the restyle covers, on each restyle, so it must be cheap.
    /// nil (default) does nothing.
    public var textMarks: (@Sendable (_ text: String) -> [TextMark])? = nil
    /// Fork: on the Mac, a table is a live grid of cell editors over its source (`TableGridView`), and the caret
    /// never enters its source lines. Off keeps the rendered image and the revealed source.
    public var liveTables: Bool = false
    /// Fork: the colour of a live table's selected row or column ring and its drop line; `theme.link` when nil.
    public var tableAccent: PlatformColor? = nil
    /// Fork: the colours and corners of a table, as a live grid and as an image.
    public var table = TableStyle()

    /// Fork: a table's frame, lines and header row. Nil colours keep the theme's muted text: the frame and lines at
    /// 50%, the header fill at 8%, the header text in body text.
    public struct TableStyle: Sendable, Equatable {
        /// The frame and the lines between rows and columns.
        public var border: PlatformColor?
        /// The header row's fill.
        public var headerFill: PlatformColor?
        /// The header row's text.
        public var headerText: PlatformColor?
        public var cornerRadius: CGFloat = 0

        public init(border: PlatformColor? = nil, headerFill: PlatformColor? = nil, headerText: PlatformColor? = nil,
                    cornerRadius: CGFloat = 0) {
            self.border = border
            self.headerFill = headerFill
            self.headerText = headerText
            self.cornerRadius = cornerRadius
        }
    }
    /// Fork: callouts folded or opened on screen, by title line, overriding the file's `+` or `-`.
    var calloutFoldOverrides: [String: Bool] = [:]

    public init(
        theme: MarkdownEditorTheme = .default,
        services: MarkdownEditorServices = .default,
        markers: MarkerStyle = .default,
        codeBlock: CodeBlockStyle = .default,
        inlineCode: InlineCodeStyle = .default,
        lists: ListStyle = .default,
        taskCheckbox: TaskCheckboxStyle = .default,
        headings: HeadingStyle = .default,
        imageEmbed: ImageEmbedStyle = .default,
        blockLatex: BlockLatexStyle = .default,
        inlineLatex: InlineLatexStyle = .default,
        blockquote: BlockquoteStyle = .default,
        thematicBreak: ThematicBreakStyle = .default,
        link: LinkStyle = .default,
        paragraph: ParagraphStyle = .default,
        overscroll: OverscrollPolicy = .default,
        dragSelection: DragSelectionPolicy = .default,
        safeAreaInsets: SafeAreaInsets = .default,
        scrollers: ScrollersPolicy = .default,
        textInsets: TextInsets = .default,
        readingWidth: CGFloat? = nil,
        rendersTablesDuringLiveResize: Bool = true,
        spellChecking: SpellCheckingPolicy = .default,
        heightBehavior: HeightBehavior = .scrolls,
        rawSourceMode: Bool = false,
        extensions: [any MarkdownExtension] = [],
        cursorFollowsSpanInk: Bool = false,
        directives: [any MarkdownDirective] = [],
        directiveSettings: DirectiveRegistrySettings = .default
    ) {
        self.theme = theme
        self.services = services
        self.markers = markers
        self.codeBlock = codeBlock
        self.inlineCode = inlineCode
        self.lists = lists
        self.taskCheckbox = taskCheckbox
        self.headings = headings
        self.imageEmbed = imageEmbed
        self.blockLatex = blockLatex
        self.inlineLatex = inlineLatex
        self.blockquote = blockquote
        self.thematicBreak = thematicBreak
        self.link = link
        self.paragraph = paragraph
        self.overscroll = overscroll
        self.dragSelection = dragSelection
        self.safeAreaInsets = safeAreaInsets
        self.scrollers = scrollers
        self.textInsets = textInsets
        self.readingWidth = readingWidth
        self.rendersTablesDuringLiveResize = rendersTablesDuringLiveResize
        self.spellChecking = spellChecking
        self.heightBehavior = heightBehavior
        self.rawSourceMode = rawSourceMode
        self.extensions = extensions
        self.cursorFollowsSpanInk = cursorFollowsSpanInk
        self.directives = directives
        self.directiveSettings = directiveSettings
    }

    public static let `default` = MarkdownEditorConfiguration()
}

// MARK: - Spell checking

/// Initial state for the three "Spelling and Grammar" toggles. Only consulted
/// at `makeNSView` time; afterwards the user's context-menu choices take
/// precedence and are surfaced via ``NativeTextViewWrapper/onSpellCheckingPolicyChanged``.
public struct SpellCheckingPolicy: Sendable {
    /// Mirrors `PlatformTextView.isContinuousSpellCheckingEnabled`.
    public var continuousSpellChecking: Bool
    /// Mirrors `PlatformTextView.isGrammarCheckingEnabled`.
    public var grammarChecking: Bool
    /// Mirrors `PlatformTextView.isAutomaticSpellingCorrectionEnabled`.
    public var automaticSpellingCorrection: Bool
    /// Mirrors `NSTextView.isAutomaticQuoteSubstitutionEnabled` (smart quotes).
    /// Markdown/LaTeX source usually wants straight `'` and `"`, so embedders
    /// editing plain source can turn this off.
    public var automaticQuoteSubstitution: Bool

    public init(
        continuousSpellChecking: Bool = true,
        grammarChecking: Bool = true,
        automaticSpellingCorrection: Bool = true,
        automaticQuoteSubstitution: Bool = true
    ) {
        self.continuousSpellChecking = continuousSpellChecking
        self.grammarChecking = grammarChecking
        self.automaticSpellingCorrection = automaticSpellingCorrection
        self.automaticQuoteSubstitution = automaticQuoteSubstitution
    }

    public static let `default` = SpellCheckingPolicy()
}

// MARK: - Scroll bars

/// Scroll bar visibility. Default: vertical only, autohide on.
public struct ScrollersPolicy: Sendable {
    public var hasVerticalScroller: Bool
    public var hasHorizontalScroller: Bool
    public var autohidesScrollers: Bool
    /// Fork: thin overlay scrollers that fade when idle, even when the system setting asks for always-visible ones.
    /// False follows the system. macOS only.
    public var forcesOverlay: Bool
    #if canImport(AppKit)
    /// Fork: the scroller knob's colour; `.light` suits a dark background. macOS only.
    public var knobStyle: NSScroller.KnobStyle
    #endif

    #if canImport(AppKit)
    public init(
        hasVerticalScroller: Bool = true,
        hasHorizontalScroller: Bool = false,
        autohidesScrollers: Bool = true,
        forcesOverlay: Bool = false,
        knobStyle: NSScroller.KnobStyle = .default
    ) {
        self.hasVerticalScroller = hasVerticalScroller
        self.hasHorizontalScroller = hasHorizontalScroller
        self.autohidesScrollers = autohidesScrollers
        self.forcesOverlay = forcesOverlay
        self.knobStyle = knobStyle
    }
    #else
    public init(
        hasVerticalScroller: Bool = true,
        hasHorizontalScroller: Bool = false,
        autohidesScrollers: Bool = true,
        forcesOverlay: Bool = false
    ) {
        self.hasVerticalScroller = hasVerticalScroller
        self.hasHorizontalScroller = hasHorizontalScroller
        self.autohidesScrollers = autohidesScrollers
        self.forcesOverlay = forcesOverlay
    }
    #endif

    public static let `default` = ScrollersPolicy()
    /// No scrollers (use with a custom scroll overlay).
    public static let hidden = ScrollersPolicy(hasVerticalScroller: false, hasHorizontalScroller: false)
    /// Vertical only — same as `.default`.
    public static let vertical = ScrollersPolicy(hasVerticalScroller: true, hasHorizontalScroller: false)
    /// Both axes (code-heavy / wide content).
    public static let both = ScrollersPolicy(hasVerticalScroller: true, hasHorizontalScroller: true)
    /// Vertical, no auto-hide.
    public static let alwaysVisible = ScrollersPolicy(hasVerticalScroller: true, autohidesScrollers: false)
}

// MARK: - Text insets

/// Margins inside the text view (`PlatformTextView.textContainerInset`). Scroll bar stays at the outer edge.
public struct TextInsets: Sendable {
    /// Fork: the left and right margins may differ. `horizontal` reads their mean and sets both.
    public var leading: CGFloat
    public var trailing: CGFloat
    public var vertical: CGFloat

    public var horizontal: CGFloat {
        get { (leading + trailing) / 2 }
        set { leading = newValue; trailing = newValue }
    }

    public init(horizontal: CGFloat = 0, vertical: CGFloat = 0) {
        self.init(leading: horizontal, trailing: horizontal, vertical: vertical)
    }

    public init(leading: CGFloat, trailing: CGFloat, vertical: CGFloat = 0) {
        self.leading = leading
        self.trailing = trailing
        self.vertical = vertical
    }

    public static let `default` = TextInsets()
}

// MARK: - Marker visibility

/// How Markdown syntax markers (e.g. `**`, `*`, `$`) are visualized when
/// the cursor is not inside the corresponding token.
///
/// The engine's default approach is to keep markers in the text storage but
/// shrink them to a near-zero font size (`hiddenMarkerFontSize`). This avoids
/// any range translation between displayed and stored text — cursor movement,
/// find/replace, selection, and copy/paste all stay trivially correct.
/// The trade-off is a sub-pixel residue at extreme zoom levels.
public struct MarkerStyle: Sendable {
    /// Font size used for "hidden" inline markers. Effectively invisible at
    /// normal zoom while keeping displayed-range == stored-range.
    public var hiddenMarkerFontSize: CGFloat
    /// Alpha applied to inline-code's secondary marker color.
    public var inlineCodeMarkerAlpha: CGFloat
    /// Alpha applied to non-focused find matches when in-document search
    /// highlights are visible. The focused match is drawn at full opacity.
    public var findMatchHighlightAlpha: CGFloat

    public init(
        hiddenMarkerFontSize: CGFloat = 0.1,
        inlineCodeMarkerAlpha: CGFloat = 0.5,
        findMatchHighlightAlpha: CGFloat = 0.65
    ) {
        self.hiddenMarkerFontSize = hiddenMarkerFontSize
        self.inlineCodeMarkerAlpha = inlineCodeMarkerAlpha
        self.findMatchHighlightAlpha = findMatchHighlightAlpha
    }

    public static let `default` = MarkerStyle()
}

// MARK: - Code blocks

/// Styling for fenced code blocks (```language ... ```).
public struct CodeBlockStyle: Sendable {
    /// Code-block font size as a fraction of the document base font size.
    public var fontSizeScale: CGFloat
    /// Vertical paragraph spacing applied above and below the code block.
    public var paragraphSpacing: CGFloat
    /// Left/right indent (in points) so code blocks don't run into the gutter.
    public var horizontalIndent: CGFloat

    public init(
        fontSizeScale: CGFloat = 0.85,
        paragraphSpacing: CGFloat = 2.0,
        horizontalIndent: CGFloat = 12.0
    ) {
        self.fontSizeScale = fontSizeScale
        self.paragraphSpacing = paragraphSpacing
        self.horizontalIndent = horizontalIndent
    }

    public static let `default` = CodeBlockStyle()
}

// MARK: - Inline code

/// Styling for inline `` `code` `` spans.
public struct InlineCodeStyle: Sendable {
    /// Inline-code reuses the code block font size scale by default.
    public var fontSizeScale: CGFloat
    /// Fork: draws each span as a rounded bubble instead of a flat code-coloured fill.
    public var bubble: InlineBubble?

    public init(fontSizeScale: CGFloat = 0.85, bubble: InlineBubble? = nil) {
        self.fontSizeScale = fontSizeScale
        self.bubble = bubble
    }

    public static let `default` = InlineCodeStyle()
}

// MARK: - Lists

/// Behavior toggles and metrics for ordered / unordered list editing.
public struct ListStyle: Sendable {
    /// Master switch for list-related editing helpers (auto-continue,
    /// auto-indent, marker conversion). When `false`, lists are still
    /// rendered, but typing-time conveniences are skipped.
    public var helpersEnabled: Bool
    /// Master switch for auto-closing pairs `()`, `{}`, `[]` while typing.
    public var autoClosePairsEnabled: Bool
    /// Fork: auto-closing formatting markers `*`, `**`, `_`, `__`, `~~`, `==` and `` ` `` while typing.
    public var autoCloseFormattingEnabled: Bool
    /// Fork: completing `[[` (and `![[`) to `[[]]` while typing.
    public var autoCloseWikiLinksEnabled: Bool
    /// Indent (in points) that one nesting level adds to the list item.
    public var indentPerLevel: CGFloat
    /// Fork: indent (in points) of a top-level list item outside quotes; nil is `indentPerLevel`.
    public var firstLevelIndent: CGFloat?
    /// Maximum nesting level reachable by pressing Tab inside a list.
    public var maximumNestingLevel: Int
    /// Extra line height added on top of the default to give list items room.
    public var extraLineHeight: CGFloat
    /// Fork: SF Symbols drawn for bullets, by nesting depth (cycling).
    /// Empty draws the original `•` glyph.
    public var bulletSymbolNames: [String]
    /// Fork: bullet symbol point size as a fraction of the body font size.
    public var bulletSymbolScale: CGFloat
    /// Fork: makes some list items gutter items, e.g. items written `* 15 min: …` with a time drawn in the margin.
    /// Called with each top-level item's marker (`-`, `*`, `+`, `1.` or `1)`) and its raw content (the text after
    /// the marker); tasks, quoted items, nested items and a bare marker are not offered. Return nil for an
    /// ordinary item. A gutter item has no bullet or number and starts at the body text's left edge. Its marker
    /// and the returned prefix collapse to zero width, and the prefix's label is drawn right-aligned in the left
    /// margin (give the editor room with `textInsets.horizontal`). With the caret or a selection in the marker or
    /// prefix, the raw source shows instead. nil (default) leaves every list item as it was.
    public var gutterPrefix: (@Sendable (_ marker: String, _ content: String) -> ListGutterPrefix?)?
    /// Fork: draws the start of some list items in bold, e.g. a quantity (`2 tbsp` in `- [ ] 2 tbsp olive oil`).
    /// Called with each list item's raw content, at any depth (the text after the marker and any checkbox); return
    /// the UTF-16 length to embolden, or nil for none. Presentation only: nothing is hidden. nil (default) changes
    /// nothing.
    public var emphasizedPrefix: (@Sendable (_ content: String) -> Int?)?
    /// Fork: the colour of `emphasizedPrefix` text; nil keeps the text colour.
    public var emphasizedPrefixColor: PlatformColor?
    /// Fork: where gutter items draw their labels (see ``ListGutterLayout``).
    public var gutterLayout: ListGutterLayout
    /// Fork: the gutter label's font size as a fraction of the body font size.
    public var gutterLabelFontScale: CGFloat
    /// Fork: the gutter label's font weight. Digits are monospaced.
    public var gutterLabelFontWeight: PlatformFont.Weight
    /// Fork: the space between a label and its item's text, in points; nil is 0.75 of the label's font size.
    public var gutterLabelGap: CGFloat?
    /// Fork: a gutter item's marker and prefix, and the indentation of its continuation lines, never show, and
    /// the caret and selection keep out of them. Backspace at the start of an item's text removes the whole run.
    public var sealsGutterPrefixes: Bool
    /// Fork: a bullet's marker never shows, and the caret and selection keep out of it.
    public var sealsBulletMarkers: Bool
    /// Fork: the distance from a bullet's leading edge to its text; nil is the marker's own width.
    public var bulletContentIndent: CGFloat?
    /// Fork: change this when `gutterPrefix` or `emphasizedPrefix` would answer differently for the same text,
    /// and the editor restyles without being rebuilt.
    public var revision: Int

    public init(
        helpersEnabled: Bool = true,
        autoClosePairsEnabled: Bool = true,
        autoCloseFormattingEnabled: Bool = false,
        autoCloseWikiLinksEnabled: Bool = true,
        indentPerLevel: CGFloat = 27.5,
        firstLevelIndent: CGFloat? = nil,
        maximumNestingLevel: Int = 3,
        extraLineHeight: CGFloat = 2,
        bulletSymbolNames: [String] = ["circle.fill", "circle", "square.fill", "diamond.fill"],
        bulletSymbolScale: CGFloat = 0.4,
        gutterPrefix: (@Sendable (_ marker: String, _ content: String) -> ListGutterPrefix?)? = nil,
        emphasizedPrefix: (@Sendable (_ content: String) -> Int?)? = nil,
        emphasizedPrefixColor: PlatformColor? = nil,
        gutterLayout: ListGutterLayout = .margin,
        gutterLabelFontScale: CGFloat = 1,
        gutterLabelFontWeight: PlatformFont.Weight = .regular,
        gutterLabelGap: CGFloat? = nil,
        sealsGutterPrefixes: Bool = false,
        sealsBulletMarkers: Bool = false,
        bulletContentIndent: CGFloat? = nil,
        revision: Int = 0
    ) {
        self.gutterLayout = gutterLayout
        self.gutterLabelFontScale = gutterLabelFontScale
        self.gutterLabelFontWeight = gutterLabelFontWeight
        self.gutterLabelGap = gutterLabelGap
        self.sealsGutterPrefixes = sealsGutterPrefixes
        self.sealsBulletMarkers = sealsBulletMarkers
        self.bulletContentIndent = bulletContentIndent
        self.revision = revision
        self.gutterPrefix = gutterPrefix
        self.emphasizedPrefix = emphasizedPrefix
        self.emphasizedPrefixColor = emphasizedPrefixColor
        self.helpersEnabled = helpersEnabled
        self.autoClosePairsEnabled = autoClosePairsEnabled
        self.autoCloseFormattingEnabled = autoCloseFormattingEnabled
        self.autoCloseWikiLinksEnabled = autoCloseWikiLinksEnabled
        self.indentPerLevel = indentPerLevel
        self.firstLevelIndent = firstLevelIndent
        self.maximumNestingLevel = maximumNestingLevel
        self.extraLineHeight = extraLineHeight
        self.bulletSymbolNames = bulletSymbolNames
        self.bulletSymbolScale = bulletSymbolScale
    }

    public static let `default` = ListStyle()
}

/// Fork: where a gutter item's label draws (`ListStyle.gutterLayout`). In every layout the item's continuation
/// lines and nested items line up with its text, and their leading whitespace takes no width.
public enum ListGutterLayout: Sendable, Equatable {
    /// In the left margin, right-aligned before the text, which starts at the body text's left edge
    /// (give the editor room with `textInsets`).
    case margin
    /// Inside the item: its text and wrapped lines start at this width, and the label is right-aligned before them.
    case indent(CGFloat)
    /// On its own line above the item, leading-aligned.
    case above
}

/// Fork: how a gutter item's content starts (see `ListStyle.gutterPrefix`): the UTF-16 length of a prefix to hide
/// (0 for none), the label to draw in the margin (nil for none), and where in the prefix a click in the margin
/// puts the caret (UTF-16 offset; nil is after the prefix).
public struct ListGutterPrefix: Sendable, Equatable {
    public var length: Int
    public var label: String?
    public var caretOffset: Int?
    /// Draws the label in the theme's `disabledText`, for a value that isn't set.
    public var isPlaceholder: Bool

    public init(length: Int, label: String?, caretOffset: Int? = nil, isPlaceholder: Bool = false) {
        self.isPlaceholder = isPlaceholder
        self.length = length
        self.label = label
        self.caretOffset = caretOffset
    }
}

// MARK: - Task checkboxes

/// How task-list checkboxes draw and respond to clicks.
///
/// Fork: every character in ``TaskMarker/all`` is a checkbox, not just
/// `[ ]` / `[x]`. Each marker maps to an SF Symbol and an optional tint; a
/// marker without a tint uses `MarkdownEditorTheme/mutedText` for `[ ]` and
/// `MarkdownEditorTheme/bodyText` for everything else. A symbol name that
/// doesn't resolve falls back to `square`. A `draw` closure replaces the symbols.
public struct TaskCheckboxStyle: Sendable {
    /// SF Symbol drawn for each marker character.
    public var symbolNames: [Character: String]
    /// Tint per marker character; missing entries use the theme defaults above.
    public var tints: [Character: PlatformColor]
    /// Markers whose item text is struck through.
    public var struckMarkers: Set<Character>
    /// What a click on the box changes the marker to. Markers without an entry ignore clicks.
    public var clickTransitions: [Character: Character]
    /// Entries of the box's right-click menu, in order: marker and title.
    public var menuItems: [(marker: Character, title: String)]
    /// Box side as a fraction of the body line height.
    public var sizeScale: CGFloat
    /// Space between the box and the item text, in points.
    public var contentGap: CGFloat
    /// Draws a marker's box into the current (flipped) graphics context, given the box rect
    /// and the marker's tint. When set, it replaces `symbolNames` on the page and in the menu.
    public var draw: (@Sendable (_ marker: Character, _ rect: CGRect, _ tint: PlatformColor) -> Void)?

    public init(
        symbolNames: [Character: String] = TaskCheckboxStyle.referenceSymbols,
        tints: [Character: PlatformColor] = [:],
        struckMarkers: Set<Character> = ["x", "X"],
        clickTransitions: [Character: Character] = [" ": "x", "x": " ", "X": " "],
        menuItems: [(marker: Character, title: String)] = TaskCheckboxStyle.referenceMenu,
        sizeScale: CGFloat = 1.0,
        contentGap: CGFloat = 6,
        draw: (@Sendable (_ marker: Character, _ rect: CGRect, _ tint: PlatformColor) -> Void)? = nil
    ) {
        self.symbolNames = symbolNames
        self.tints = tints
        self.struckMarkers = struckMarkers
        self.clickTransitions = clickTransitions
        self.menuItems = menuItems
        self.sizeScale = sizeScale
        self.contentGap = contentGap
        self.draw = draw
    }

    /// SF Symbol equivalents of the reference set's Lucide icons.
    public static let referenceSymbols: [Character: String] = [
        " ": "square", "x": "checkmark.square.fill", "X": "checkmark.square.fill",
        "/": "square.dashed", "-": "nosign", ">": "paperplane", "<": "calendar",
        "?": "questionmark.circle", "!": "exclamationmark.triangle", "*": "star", "\"": "quote.opening",
        "l": "mappin", "b": "bookmark", "i": "info.circle", "S": "dollarsign", "I": "lightbulb",
        "p": "hand.thumbsup", "c": "hand.thumbsdown", "f": "flame", "k": "key", "w": "trophy",
        "u": "chart.line.uptrend.xyaxis", "d": "chart.line.downtrend.xyaxis",
    ]

    public static let referenceMenu: [(marker: Character, title: String)] = [
        (" ", "Not started"), ("/", "Doing"), ("x", "Done"), ("-", "Cancelled"),
        (">", "Forwarded"), ("<", "Scheduling"), ("?", "Question"), ("!", "Important"),
        ("*", "Star"), ("\"", "Quote"), ("l", "Location"), ("b", "Bookmark"), ("i", "Information"),
        ("S", "Savings"), ("I", "Idea"), ("p", "Pros"), ("c", "Cons"), ("f", "Fire"),
        ("k", "Key"), ("w", "Win"), ("u", "Up"), ("d", "Down"),
    ]

    public static let `default` = TaskCheckboxStyle()
}

// MARK: - Thematic breaks

/// How each thematic-break marker draws.
///
/// CommonMark gives `---`, `***` and `___` one meaning and one rendering — a
/// horizontal rule. The marker character survives into this struct so an
/// embedder can give one of the three a different look without inventing
/// syntax: a novel-style star divider on `***`, say, while `---` stays a rule.
/// Every marker still parses as a thematic break and still exports as `<hr>`,
/// so a document written this way reads correctly in any other editor.
///
/// A nil mark (the default for all three) draws the full-width rule. A non-nil
/// mark is drawn CENTERED in the text container instead, in the body font, and
/// the source characters stay hidden the way they already are — put a literal
/// string here (`"* * *"`), not a symbol name. Pick one whose glyphs exist in
/// EVERY font you ship: a glyph the body font lacks does not draw as tofu, it
/// silently falls back to another typeface — `⁂` asked for in a serif lands as
/// Helvetica mid-page — and the engine cannot tell that from a deliberate
/// choice. An ASCII `*` is the safe end of that spectrum.
///
/// The mark is presentation only. The source text is untouched, the caret
/// still reveals the raw `***` when it enters the line, and copy, export and
/// find all see the original characters.
public struct ThematicBreakStyle: Sendable {

    /// A centered mark and the size it draws at.
    ///
    /// `scale` is a multiple of the body font size, so a mark keeps its
    /// proportion when the reader changes the editor's font size. Above 1 the
    /// break's line grows to fit, rather than the mark overlapping the
    /// paragraphs around it.
    ///
    /// The mark is centered on its INK, not on its layout box. An asterisk is
    /// drawn high in its em — its optical center sits about a quarter of the
    /// font size above the lowercase center, and that gap grows with the size
    /// — so box-centering would let the mark drift toward the top of the line
    /// as it got bigger. Ink-centering holds it at the optical center of the
    /// break at any scale, in any font, with no per-font tuning.
    ///
    /// A bare string literal works wherever a `Mark` is expected:
    /// `config.thematicBreak.asteriskMark = "* * *"` is scale 1.
    public struct Mark: Sendable, Equatable, ExpressibleByStringLiteral {
        /// The literal text drawn, e.g. `"* * *"`.
        public var text: String
        /// Multiple of the body font size. 1 draws at body size.
        public var scale: CGFloat

        public init(_ text: String, scale: CGFloat = 1) {
            self.text = text
            self.scale = max(0.01, scale)
        }

        public init(stringLiteral value: String) {
            self.init(value)
        }
    }

    /// Centered mark drawn for a `---` break; nil draws the full-width rule.
    public var dashMark: Mark?
    /// Centered mark drawn for a `***` break; nil draws the full-width rule.
    public var asteriskMark: Mark?
    /// Centered mark drawn for a `___` break; nil draws the full-width rule.
    public var underscoreMark: Mark?

    public init(
        dashMark: Mark? = nil,
        asteriskMark: Mark? = nil,
        underscoreMark: Mark? = nil
    ) {
        self.dashMark = dashMark
        self.asteriskMark = asteriskMark
        self.underscoreMark = underscoreMark
    }

    public static let `default` = ThematicBreakStyle()
}

extension ThematicBreakStyle {
    /// The mark configured for a marker character, or nil to draw the rule.
    /// The parser has already proven the character is one of the three
    /// (`BlockParser.isThematicBreak`), so `default` is unreachable in practice
    /// and falls back to the rule rather than guessing.
    func mark(forMarker marker: unichar) -> Mark? {
        switch marker {
        case 0x2D: return dashMark        // -
        case 0x2A: return asteriskMark    // *
        case 0x5F: return underscoreMark  // _
        default: return nil
        }
    }
}

// MARK: - Headings

/// Per-level heading metrics. Defaults follow the historical Nodes ratios,
/// which are loosely based on browser default heading sizes.
public struct HeadingStyle: Sendable {
    /// Font-size multiplier per heading level (1...6).
    public var fontMultipliers: [CGFloat]
    /// Top spacing in `em` units per heading level (1...6).
    public var topSpacingEm: [CGFloat]
    /// Fork: an ATX heading's `#` markers never show, and the caret and selection keep out of them.
    public var sealsMarkers: Bool
    /// Fork: the space below a heading in points; nil is the paragraph spacing.
    public var bottomSpacing: CGFloat?

    public init(
        fontMultipliers: [CGFloat] = [2.0, 1.5, 1.17, 1.0, 0.83, 0.67],
        topSpacingEm: [CGFloat] = [0.35, 0.30, 0.25, 0.20, 0.15, 0.10],
        sealsMarkers: Bool = false,
        bottomSpacing: CGFloat? = nil
    ) {
        self.bottomSpacing = bottomSpacing
        self.sealsMarkers = sealsMarkers
        self.fontMultipliers = fontMultipliers
        self.topSpacingEm = topSpacingEm
    }

    public func fontMultiplier(for level: Int) -> CGFloat {
        let index = max(1, min(level, fontMultipliers.count)) - 1
        return fontMultipliers[index]
    }

    public func topSpacingEm(for level: Int) -> CGFloat {
        let index = max(1, min(level, topSpacingEm.count)) - 1
        return topSpacingEm[index]
    }

    public static let `default` = HeadingStyle()
}

// MARK: - Image embeds (![[...]])

/// Sizing and spacing rules for `![[Name]]` image embeds.
public struct ImageEmbedStyle: Sendable {
    /// Minimum allowed display width (points) for an embedded image.
    public var minimumWidth: CGFloat
    /// Fallback maximum width if no usable text container width is available.
    public var fallbackMaxWidth: CGFloat
    /// Sanity bound — container widths above this are treated as invalid.
    public var unreasonableMaxWidth: CGFloat
    /// Vertical paragraph spacing above/below the image paragraph.
    public var paragraphSpacing: CGFloat
    /// Gap between the source line and the rendered image (visibleSource mode).
    public var imageGap: CGFloat
    /// Fork: whether the caret in an image's paragraph shows its `![[ ]]` source. When false, an image shows
    /// its source only after ``SlashCommandProxy/revealImageEmbed(at:)``, until the caret leaves its paragraph.
    public var revealsSourceAtCaret = true
    /// Fork: the colour of a missing image's name, which gets a dashed underline too. Nil leaves it a link.
    public var missingText: PlatformColor?
    /// Fork: the corner radius images are clipped to.
    public var cornerRadius: CGFloat = 0
    /// Fork: on the Mac, a `</>` button over a hovered image shows its source. No button when nil.
    public var sourceButton: SourceButtonColors?
    /// Fork: with a colour, a click on a drawn image selects its `![[ ]]` and rings the image in this colour, as
    /// does an open image menu.
    public var selectionRing: PlatformColor?
    /// Fork: the file block an embed of an existing non-image file draws.
    public var file = FileEmbedStyle()

    /// Fork: the look of a file block (``EmbeddedImageProvider/isFile(for:)``): a callout-shaped row with a file
    /// badge and the file's name. Nil colours come from the theme.
    public struct FileEmbedStyle: Sendable {
        /// Block height.
        public var height: CGFloat
        /// Badge size: a page with a folded corner, holding the file's extension.
        public var badgeSize: CGSize
        public var cornerRadius: CGFloat = 10
        /// Hairline border width.
        public var borderWidth: CGFloat = 1
        public var leadingPadding: CGFloat = 10
        public var trailingPadding: CGFloat = 14
        /// Gap between the badge and the name.
        public var gap: CGFloat = 12
        /// Block fill. Nil is the code block background.
        public var background: PlatformColor?
        /// Border colour. Nil is the theme's muted text at 30%.
        public var border: PlatformColor?
        /// Badge colour; its fill and outline are this at ``badgeFillAlpha`` and ``badgeOutlineAlpha``. Nil is the theme's link colour.
        public var badge: PlatformColor?
        public var badgeFillAlpha: CGFloat = 0.2
        public var badgeOutlineAlpha: CGFloat = 0.8
        /// The name's and the extension's colour. Nil is the theme's body text.
        public var text: PlatformColor?

        public init() {
            #if os(macOS)
            height = 52
            badgeSize = CGSize(width: 28, height: 34)
            #else
            height = 56
            badgeSize = CGSize(width: 30, height: 36)
            #endif
        }
    }

    /// Fork: the source button's colours, and while the pointer is on it.
    public struct SourceButtonColors: Sendable {
        public var fill, hoverFill, ring, tint, hoverTint: PlatformColor

        public init(fill: PlatformColor, hoverFill: PlatformColor, ring: PlatformColor, tint: PlatformColor,
                    hoverTint: PlatformColor) {
            (self.fill, self.hoverFill, self.ring, self.tint, self.hoverTint) = (fill, hoverFill, ring, tint, hoverTint)
        }
    }

    public init(
        minimumWidth: CGFloat = 50,
        fallbackMaxWidth: CGFloat = 650,
        unreasonableMaxWidth: CGFloat = 1_000_000,
        paragraphSpacing: CGFloat = 8,
        imageGap: CGFloat = 8
    ) {
        self.minimumWidth = minimumWidth
        self.fallbackMaxWidth = fallbackMaxWidth
        self.unreasonableMaxWidth = unreasonableMaxWidth
        self.paragraphSpacing = paragraphSpacing
        self.imageGap = imageGap
    }

    public static let `default` = ImageEmbedStyle()
}

// MARK: - LaTeX

/// Vertical spacing for block-LaTeX `$$...$$` paragraphs.
public struct BlockLatexStyle: Sendable {
    /// Top spacing for $$...$$ block paragraphs.
    public var paragraphSpacingBefore: CGFloat
    /// Bottom spacing for $$...$$ block paragraphs.
    public var paragraphSpacing: CGFloat
    /// Extra bottom padding added to single-letter formulas to avoid clipping.
    public var singleLetterPaddingBottom: CGFloat

    public init(
        paragraphSpacingBefore: CGFloat = 16,
        paragraphSpacing: CGFloat = 20,
        singleLetterPaddingBottom: CGFloat = 1.0
    ) {
        self.paragraphSpacingBefore = paragraphSpacingBefore
        self.paragraphSpacing = paragraphSpacing
        self.singleLetterPaddingBottom = singleLetterPaddingBottom
    }

    public static let `default` = BlockLatexStyle()
}

/// Reserved for future inline-LaTeX (`$...$`) tuning. Currently has no
/// effect; inline LaTeX inherits font size from the surrounding context.
public struct InlineLatexStyle: Sendable {
    /// Reserved for future inline-LaTeX tuning — currently the engine inherits
    /// font size from the surrounding heading context.
    public var placeholder: Void

    public init() { self.placeholder = () }

    public static let `default` = InlineLatexStyle()
}

// MARK: - Blockquote

/// Extra line height added to blockquote lines.
///
/// By default blockquote lines use the font's natural line height with no
/// extra spacing. Set `extraLineHeight` to add breathing room, matching
/// the pattern used by `ListStyle.extraLineHeight` and
/// `ParagraphStyle.lineHeightExtraSpacing`.
public struct BlockquoteStyle: Sendable {
    /// Extra height (points) added to the default line height for blockquote lines.
    public var extraLineHeight: CGFloat

    public init(extraLineHeight: CGFloat = 0) {
        self.extraLineHeight = extraLineHeight
    }

    public static let `default` = BlockquoteStyle()
}

// MARK: - Links

/// Foreground alpha values applied to link content in different states.
public struct LinkStyle: Sendable {
    /// Foreground alpha for the visible label of an active markdown link.
    public var activeLinkAlpha: CGFloat
    /// Foreground alpha applied to "incomplete" link content (e.g. `[text]`
    /// without a target).
    public var incompleteLinkAlpha: CGFloat

    public init(activeLinkAlpha: CGFloat = 0.55, incompleteLinkAlpha: CGFloat = 0.7) {
        self.activeLinkAlpha = activeLinkAlpha
        self.incompleteLinkAlpha = incompleteLinkAlpha
    }

    public static let `default` = LinkStyle()
}

// MARK: - Paragraphs

/// Default paragraph spacing and line height applied to body text.
public struct ParagraphStyle: Sendable {
    /// Extra paragraph spacing as a fraction of the document's default line height.
    public var spacingFactor: CGFloat
    /// Extra height (points) added to the default paragraph line height.
    public var lineHeightExtraSpacing: CGFloat
    /// Fork: a blank line is only as tall as the font's line, and is all the space between the blocks either side:
    /// the block above drops its paragraph spacing and a heading below drops its top spacing.
    public var collapsesBlankLines: Bool

    public init(spacingFactor: CGFloat = 0.3, lineHeightExtraSpacing: CGFloat = 2, collapsesBlankLines: Bool = false) {
        self.collapsesBlankLines = collapsesBlankLines
        self.spacingFactor = spacingFactor
        self.lineHeightExtraSpacing = lineHeightExtraSpacing
    }

    public static let `default` = ParagraphStyle()
}

// MARK: - Bottom overscroll

/// Controls the empty space below the last line so that typing at the bottom
/// of a long document remains comfortable instead of pinning to the viewport
/// bottom edge.
public struct OverscrollPolicy: Sendable {
    /// Desired overscroll as a fraction of the visible viewport height.
    public var percent: CGFloat
    /// Hard upper bound for the overscroll in points.
    public var maxPoints: CGFloat
    /// Hard lower bound for the overscroll in points.
    public var minPoints: CGFloat
    /// Fraction of the viewport above which overscroll starts ramping up.
    public var activationStartFraction: CGFloat
    /// Fraction of the viewport over which overscroll fully ramps in.
    public var activationRangeFraction: CGFloat

    public init(
        percent: CGFloat = 0.5,
        maxPoints: CGFloat = 450,
        minPoints: CGFloat = 40,
        activationStartFraction: CGFloat = 0.15,
        activationRangeFraction: CGFloat = 0.85
    ) {
        self.percent = percent
        self.maxPoints = maxPoints
        self.minPoints = minPoints
        self.activationStartFraction = activationStartFraction
        self.activationRangeFraction = activationRangeFraction
    }

    public static let `default` = OverscrollPolicy()
}

// MARK: - Drag selection

/// Tuning for the auto-scroll boost that engages while the user drags a
/// selection past the visible viewport edges.
public struct DragSelectionPolicy: Sendable {
    /// Movement threshold (points) before the auto-scroll boost engages.
    public var movementThreshold: CGFloat
    /// Distance from the window edge that triggers the boost.
    public var edgeTriggerDistance: CGFloat
    /// Pixels per tick scrolled while the boost is active.
    public var scrollStepPerTick: CGFloat
    /// Boost timer frequency (ticks per second).
    public var ticksPerSecond: Double

    public init(
        movementThreshold: CGFloat = 5.0,
        edgeTriggerDistance: CGFloat = 5.0,
        scrollStepPerTick: CGFloat = 12.0,
        ticksPerSecond: Double = 60.0
    ) {
        self.movementThreshold = movementThreshold
        self.edgeTriggerDistance = edgeTriggerDistance
        self.scrollStepPerTick = scrollStepPerTick
        self.ticksPerSecond = ticksPerSecond
    }

    public static let `default` = DragSelectionPolicy()
}

// MARK: - Safe-area insets

/// Reserves space on the scroll view for system overlays (e.g. a translucent toolbar to scroll underneath). Maps to `NSScrollView.contentInsets`; scroll bar follows the inset.
public struct SafeAreaInsets: Sendable {
    public var top: CGFloat
    public var leading: CGFloat
    public var trailing: CGFloat
    public var bottom: CGFloat

    public init(
        top: CGFloat = 0,
        leading: CGFloat = 0,
        trailing: CGFloat = 0,
        bottom: CGFloat = 0
    ) {
        self.top = top
        self.leading = leading
        self.trailing = trailing
        self.bottom = bottom
    }

    public static let `default` = SafeAreaInsets()
}

// MARK: - Height behavior

extension MarkdownEditorConfiguration {
    /// How the editor resolves its own height.
    ///
    /// ## Usage
    ///
    /// ```swift
    /// // Inline editor inside a page scroll view:
    /// ScrollView {
    ///     NativeTextViewWrapper(
    ///         text: $text,
    ///         configuration: .init(heightBehavior: .fitsContent)
    ///     )
    /// }
    /// ```
    ///
    /// ## Behavior
    ///
    /// In `.fitsContent` mode:
    /// - The editor reports `headerHeight + text content height` to SwiftUI.
    /// - Typing grows/shrinks the block per keystroke; SwiftUI re-lays-out.
    /// - An empty document shows at least one body line of height.
    /// - Scroll-wheel events pass through to the enclosing scroll view.
    /// - Caret visibility propagates to the enclosing (page-level) scroll
    ///   view so editing at the bottom of a tall block keeps the caret
    ///   on-screen.
    /// - Async content changes (image/LaTeX finishing layout, font-size
    ///   change) re-report size via `invalidateIntrinsicContentSize`.
    /// - Switching between `.scrolls` and `.fitsContent` at runtime is
    ///   supported; the editor reconfigures immediately.
    ///
    /// ## Composition
    ///
    /// - **Reading column** (`readingWidth`): the centered fixed-width column
    ///   is preserved; height grows to the column's content height.
    /// - **Scroll-away header**: a static header's band is included in the
    ///   reported height. The collapse-on-scroll animation is driven by the
    ///   inner scroll offset, which is always zero in `.fitsContent`, so the
    ///   collapse never triggers. Combining a collapsing header with
    ///   `.fitsContent` is allowed but the collapse behavior is not meaningful.
    ///
    /// ## Trade-offs
    ///
    /// `.fitsContent` forces full-document layout so the total height is known.
    /// For small-to-medium documents this is fine; for very large documents it
    /// forgoes TextKit-2 viewport virtualization.
    public enum HeightBehavior: Sendable {
        /// The editor scrolls internally within the height SwiftUI gives it.
        /// This is the historical behavior and the default.
        case scrolls

        /// The editor grows to fit its content and reports that height back to
        /// SwiftUI, so an enclosing scroll view / page scrolls instead of a
        /// nested scroll view. Internal scrolling and bottom-overscroll slack
        /// are disabled in this mode.
        case fitsContent

        /// Whether the vertical scroller should be shown for this height
        /// behavior and scroller policy combination.
        ///
        /// In `.fitsContent` the editor never scrolls internally, so the
        /// vertical scroller is always hidden regardless of the policy.
        /// In `.scrolls` the policy's `hasVerticalScroller` is respected.
        public func wantsVerticalScroller(for scrollers: ScrollersPolicy) -> Bool {
            switch self {
            case .fitsContent: return false
            case .scrolls:     return scrollers.hasVerticalScroller
            }
        }
    }
}
