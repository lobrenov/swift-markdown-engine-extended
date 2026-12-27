//
//  MarkdownASTStyler+BlankLines.swift
//  MarkdownEngine
//
//  Fork: `ParagraphStyle.collapsesBlankLines`. A blank line takes the font's line height and no spacing, and
//  stands for all the space between the blocks either side of it.
//

#if canImport(AppKit)
import AppKit
#else
import UIKit
#endif
import MarkdownEngineSyntax

extension MarkdownASTStyler {
    static func styleBlankLines(in blocks: [BlockNode], ctx: Ctx, into attrs: inout [StyledRange]) {
        guard ctx.config.paragraph.collapsesBlankLines else { return }
        let ns = ctx.ns
        // Blank lines inside these are part of their content.
        let verbatim = blocks.compactMap { block -> NSRange? in
            switch block {
            case .codeBlock, .indentedCode, .blockquote, .html, .blockLatex, .table, .ext: block.range
            default: nil
            }
        }
        func isVerbatim(_ location: Int) -> Bool { verbatim.contains { NSLocationInRange(location, $0) } }
        func line(at location: Int) -> NSRange { ns.paragraphRange(for: NSRange(location: location, length: 0)) }
        func isBlank(_ line: NSRange) -> Bool {
            !isVerbatim(line.location) && ns.substring(with: line).allSatisfy(\.isWhitespace)
        }

        // The paragraph style each line has so far, by the line's start.
        var styles: [Int: NSParagraphStyle] = [:]
        for styled in attrs {
            guard let style = styled.attributes[.paragraphStyle] as? NSParagraphStyle else { continue }
            var location = styled.range.location
            while location < NSMaxRange(styled.range), location < ns.length {
                let found = line(at: location)
                styles[found.location] = style
                location = NSMaxRange(found)
            }
        }
        let base = TextStylingService.makeBaseFontAndStyle(fontName: ctx.fontName, fontSize: ctx.baseFont.pointSize,
                                                          configuration: ctx.config).style

        var done = Set<Int>()
        for scope in ctx.scanRanges {
            var location = scope.location
            while location < min(NSMaxRange(scope), ns.length) {
                let current = line(at: location)
                location = NSMaxRange(current)
                guard done.insert(current.location).inserted, !isVerbatim(current.location),
                      let style = (styles[current.location] ?? base).mutableCopy() as? NSMutableParagraphStyle
                else { continue }
                if isBlank(current) {
                    style.minimumLineHeight = ctx.baseLineHeight
                    style.maximumLineHeight = ctx.baseLineHeight
                    style.lineSpacing = 0
                    style.paragraphSpacing = 0
                    style.paragraphSpacingBefore = 0
                } else {
                    let followedByBlank = NSMaxRange(current) < ns.length && isBlank(line(at: NSMaxRange(current)))
                    let isHeadingBelowBlank = current.location > 0 && isBlank(line(at: current.location - 1))
                        && blocks.contains { block in
                            if case .heading = block { NSLocationInRange(current.location, block.range) } else { false }
                        }
                    guard followedByBlank || isHeadingBelowBlank else { continue }
                    if followedByBlank { style.paragraphSpacing = 0 }
                    if isHeadingBelowBlank { style.paragraphSpacingBefore = 0 }
                }
                attrs.append((current, [.paragraphStyle: style]))
            }
        }
    }
}
