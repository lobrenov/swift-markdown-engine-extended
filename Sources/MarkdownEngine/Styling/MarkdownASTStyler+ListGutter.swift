//
//  MarkdownASTStyler+ListGutter.swift
//  MarkdownEngine
//
//  Fork: gutter items (`ListStyle.gutterPrefix`): the collapsed marker and prefix, the label's attributes, and
//  the indentation of the lines that belong to an item. The paragraph style of an item's own line is set in
//  `styleListItem`.
//

#if canImport(AppKit)
import AppKit
#else
import UIKit
#endif
import MarkdownEngineSyntax

extension ListStyle {
    /// Where a gutter item's text starts, from the body text's left edge.
    var gutterTextIndent: CGFloat {
        if case .indent(let width) = gutterLayout { return width }
        return 0
    }

    func gutterLabelFont(base: PlatformFont) -> PlatformFont {
        .monospacedDigitSystemFont(ofSize: base.pointSize * gutterLabelFontScale, weight: gutterLabelFontWeight)
    }

    /// The space `.above` keeps over an item for its label.
    func gutterLabelReserve(base: PlatformFont) -> CGFloat {
        let font = gutterLabelFont(base: base)
        return ceil(font.ascender - font.descender + font.leading) + 4
    }
}

extension MarkdownASTStyler {
    /// The embedder's gutter prefix for a plain top-level item; nil for an ordinary item.
    static func gutterPrefix(for item: ListItem, ctx: Ctx) -> ListGutterPrefix? {
        guard ctx.config.lists.helpersEnabled, let find = ctx.config.lists.gutterPrefix,
              item.checkbox == nil, item.indent == 0, item.marker.length > 0,
              item.contentRange.location > NSMaxRange(item.marker),   // not a bare marker
              let prefix = find(ctx.ns.substring(with: item.marker), ctx.ns.substring(with: item.contentRange)),
              prefix.length >= 0, prefix.length <= item.contentRange.length else { return nil }
        return prefix
    }

    /// Collapses each gutter item's marker and prefix to zero width and marks it with its label and the caret
    /// offset a click in the gutter selects (unless unsealed with the caret or a selection in it: then the raw
    /// source shows), and indents the lines that belong to an item.
    static func styleListGutters(in blocks: [BlockNode], ctx: Ctx, into attrs: inout [StyledRange]) {
        let lists = ctx.config.lists
        guard lists.gutterPrefix != nil, lists.helpersEnabled else { return }
        // Unsealed in the margin, an item's lines keep their own indentation: nothing keeps the caret out of it.
        let alignsBody = lists.sealsGutterPrefixes || lists.gutterLayout != .margin
        for block in blocks where ctx.inScope(block.range) {
            switch block {
            case .list(_, let items):
                for item in items {
                    if let prefix = gutterPrefix(for: item, ctx: ctx) {
                        styleGutterRun(item, prefix: prefix, ctx: ctx, into: &attrs)
                    } else if alignsBody {
                        styleBodyItem(item, ctx: ctx, into: &attrs)
                    }
                }
            case .paragraph(let range, _) where alignsBody:
                var start = range.location
                while start < NSMaxRange(range) {
                    let line = ctx.ns.lineRange(for: NSRange(location: start, length: 0))
                    styleBodyLine(line, ctx: ctx, into: &attrs)
                    start = NSMaxRange(line)
                }
            default:
                break
            }
        }
    }

    private static func styleGutterRun(_ item: ListItem, prefix: ListGutterPrefix, ctx: Ctx,
                                       into attrs: inout [StyledRange]) {
        let hidden = NSRange(location: item.marker.location,
                             length: item.contentRange.location + prefix.length - item.marker.location)
        guard hidden.length > 0 else { return }
        if !ctx.config.lists.sealsGutterPrefixes,
           NSLocationInRange(ctx.caret, hidden) || ctx.caret == NSMaxRange(hidden)
               || ctx.selectionIntersects(hidden) { return }
        let caretOffset = item.contentRange.location - hidden.location
            + min(max(prefix.caretOffset ?? prefix.length, 0), prefix.length)
        collapse(hidden, ctx: ctx, into: &attrs)
        attrs.append((hidden, [.listGutterCaret: caretOffset]))
        guard let label = prefix.label else { return }
        var labelAttrs: [NSAttributedString.Key: Any] = [.listGutterLabel: label]
        if prefix.isPlaceholder { labelAttrs[.listGutterPlaceholder] = true }
        attrs.append((NSRange(location: hidden.location, length: 1), labelAttrs))
    }

    /// A nested item that belongs to a gutter item: indented from the item's text, one level per level past
    /// the first.
    private static func styleBodyItem(_ item: ListItem, ctx: Ctx, into attrs: inout [StyledRange]) {
        guard item.indent > 0 else { return }
        let lineStart = item.marker.location - item.indent
        guard ListGutterLines.belongsToGutterItem(lineStart: lineStart, in: ctx.ns, lists: ctx.config.lists) else { return }
        let level = MarkdownLists.indentLevel(from: ctx.ns.substring(with: NSRange(location: lineStart, length: item.indent)))
        let x = ctx.config.lists.gutterTextIndent + CGFloat(max(0, level - 1)) * ctx.config.lists.indentPerLevel
        // The hanging indent `styleListItem` set, less its own first-line indent, is the marker slot's width.
        guard let line = attrs.last(where: { $0.range.location == lineStart && $0.attributes[.paragraphStyle] != nil }),
              let old = line.attributes[.paragraphStyle] as? NSParagraphStyle,
              let style = old.mutableCopy() as? NSMutableParagraphStyle else { return }
        let firstIndent = ctx.config.lists.firstLevelIndent ?? ctx.config.lists.indentPerLevel
        let slot = old.headIndent - firstIndent - CGFloat(MarkdownLists.indentLevel(
            from: ctx.ns.substring(with: NSRange(location: lineStart, length: item.indent)))) * ctx.config.lists.indentPerLevel
        style.firstLineHeadIndent = x
        style.headIndent = x + slot
        collapseIndentation(NSRange(location: lineStart, length: item.indent), style: style, ctx: ctx, into: &attrs)
        attrs.append((line.range, [.paragraphStyle: style]))
    }

    /// A continuation line of a gutter item: it starts where the item's text does.
    private static func styleBodyLine(_ line: NSRange, ctx: Ctx, into attrs: inout [StyledRange]) {
        guard ListGutterLines.belongsToGutterItem(lineStart: line.location, in: ctx.ns, lists: ctx.config.lists) else { return }
        let base = TextStylingService.makeBaseFontAndStyle(fontName: ctx.fontName, fontSize: ctx.baseFont.pointSize,
                                                          configuration: ctx.config).style
        base.firstLineHeadIndent = ctx.config.lists.gutterTextIndent
        base.headIndent = ctx.config.lists.gutterTextIndent
        var length = 0
        while length < line.length, [0x20, 0x09].contains(ctx.ns.character(at: line.location + length)) { length += 1 }
        if length > 0 {
            collapseIndentation(NSRange(location: line.location, length: length), style: base, ctx: ctx, into: &attrs)
        }
        attrs.append((line, [.paragraphStyle: base]))
    }

    private static func collapseIndentation(_ range: NSRange, style: NSMutableParagraphStyle, ctx: Ctx,
                                            into attrs: inout [StyledRange]) {
        // A tab advances to the next tab stop whatever its font, so the stops close up.
        if ctx.ns.substring(with: range).contains("\t") {
            style.tabStops = []
            style.defaultTabInterval = 0.01
        }
        collapse(range, ctx: ctx, into: &attrs)
    }

    /// Hides `range` at zero width.
    private static func collapse(_ range: NSRange, ctx: Ctx, into attrs: inout [StyledRange]) {
        let width = (ctx.ns.substring(with: range) as NSString).size(withAttributes: [.font: ctx.inlineMarkerFont]).width
        attrs.append((range, [.font: ctx.inlineMarkerFont, .foregroundColor: PlatformColor.clear, .kern: 0]))
        // Kern the run's last character back by the run's width: zero advance overall.
        attrs.append((NSRange(location: NSMaxRange(range) - 1, length: 1), [.kern: -width]))
    }
}
