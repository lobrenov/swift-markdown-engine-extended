//
//  ListGutterLines.swift
//  MarkdownEngine
//
//  Fork: line-level reading of gutter items and sealed block markers, for the styler and the editor.
//

import Foundation
import MarkdownEngineSyntax

/// The hidden start of a line that the caret and selection keep out of: from the line's start to its text.
struct SealedRun: Equatable {
    let range: NSRange
    /// Only the indentation of a gutter item's continuation line, so removing it joins the line to the one above.
    var isIndentation = false
    var end: Int { NSMaxRange(range) }
}

enum ListGutterLines {
    /// A list marker and one space or tab, not a task's: indentation, marker.
    private static let marker = try! NSRegularExpression(
        pattern: #"^([ \t]*)(\d{1,9}[.)]|[-*+])[ \t](?![ \t]*"# + TaskMarker.boxPattern + #"[ \t])"#)
    private static let headingMarker = try! NSRegularExpression(pattern: #"^[ \t]*#{1,6} +"#)
    private static let topLevelItem = try! NSRegularExpression(pattern: #"^(\d{1,9}[.)]|[-*+])([ \t\r\n]|$)"#)
    /// Lines that are blocks of their own when not indented, so no item runs through them.
    private static let blockStart = try! NSRegularExpression(pattern: #"^(#{1,6} |>|```|~~~|\||(-{3,}|_{3,}|\*{3,})\s*$)"#)
    /// How far back an item is looked for.
    private static let maximumLines = 200

    private static func matches(_ regex: NSRegularExpression, _ line: String) -> NSTextCheckingResult? {
        regex.firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length))
    }

    private static func contentLine(at location: Int, in text: NSString) -> String {
        var start = 0, contentsEnd = 0
        text.getLineStart(&start, end: nil, contentsEnd: &contentsEnd, for: NSRange(location: location, length: 0))
        return text.substring(with: NSRange(location: start, length: contentsEnd - start))
    }

    /// The gutter prefix of a top-level item's line, and the UTF-16 offset in the line where its text starts.
    private static func gutterItem(_ line: String, lists: ListStyle) -> (prefix: ListGutterPrefix, textStart: Int)? {
        guard lists.helpersEnabled, let find = lists.gutterPrefix, let match = matches(marker, line),
              match.range(at: 1).length == 0 else { return nil }
        let ns = line as NSString
        let content = ns.substring(from: match.range.length)
        guard let prefix = find(ns.substring(with: match.range(at: 2)), content),
              prefix.length >= 0, prefix.length <= (content as NSString).length else { return nil }
        return (prefix, match.range.length + prefix.length)
    }

    /// Whether the line at `lineStart` (not itself a top-level item) belongs to a gutter item above it: it's
    /// indented, or carries on the text straight after the item's lines.
    static func belongsToGutterItem(lineStart: Int, in text: NSString, lists: ListStyle) -> Bool {
        var location = lineStart
        for _ in 0..<maximumLines {
            let line = contentLine(at: location, in: text)
            if matches(topLevelItem, line) != nil { return location != lineStart && gutterItem(line, lists: lists) != nil }
            let isBlank = line.allSatisfy(\.isWhitespace)
            if isBlank, location == lineStart { return false }
            guard location > 0 else { return false }
            let previous = text.lineRange(for: NSRange(location: location - 1, length: 0)).location
            if !isBlank, line.first != " ", line.first != "\t" {
                // Unindented text carries on only straight after a line with text.
                if matches(blockStart, line) != nil
                    || contentLine(at: previous, in: text).allSatisfy(\.isWhitespace) { return false }
            }
            location = previous
        }
        return false
    }

    /// The sealed run of the line at `location`, if the configuration seals one there. `blocks` are the
    /// document's, so code and quotes are left alone.
    static func sealedRun(at location: Int, in text: NSString, blocks: [Block],
                          configuration: MarkdownEditorConfiguration) -> SealedRun? {
        let lists = configuration.lists
        guard lists.sealsGutterPrefixes || lists.sealsBulletMarkers || configuration.headings.sealsMarkers,
              location >= 0, location <= text.length else { return nil }
        var start = 0, contentsEnd = 0
        text.getLineStart(&start, end: nil, contentsEnd: &contentsEnd, for: NSRange(location: location, length: 0))
        guard contentsEnd > start, let block = block(at: start, in: blocks) else { return nil }
        let line = text.substring(with: NSRange(location: start, length: contentsEnd - start))
        func run(_ length: Int, indentation: Bool = false) -> SealedRun {
            SealedRun(range: NSRange(location: start, length: length), isIndentation: indentation)
        }
        func indentationRun() -> SealedRun? {
            let length = line.prefix { $0 == " " || $0 == "\t" }.utf16.count
            guard length > 0, lists.sealsGutterPrefixes, lists.gutterPrefix != nil, lists.helpersEnabled,
                  belongsToGutterItem(lineStart: start, in: text, lists: lists) else { return nil }
            return run(length, indentation: true)
        }
        switch block.kind {
        case .heading:
            guard configuration.headings.sealsMarkers, let match = matches(headingMarker, line) else { return nil }
            return run(match.range.length)
        case .list:
            guard lists.helpersEnabled, let match = matches(marker, line) else { return indentationRun() }
            if lists.sealsGutterPrefixes, let item = gutterItem(line, lists: lists) { return run(item.textStart) }
            let isBullet = !((line as NSString).substring(with: match.range(at: 2)).first?.isNumber ?? false)
            if lists.sealsBulletMarkers, isBullet, gutterItem(line, lists: lists) == nil { return run(match.range.length) }
            return indentationRun()
        case .paragraph:
            return indentationRun()
        default:
            return nil
        }
    }

    private static func block(at location: Int, in blocks: [Block]) -> Block? {
        var low = 0, high = blocks.count - 1
        while low <= high {
            let middle = (low + high) / 2
            let range = blocks[middle].range
            if location < range.location { high = middle - 1 }
            else if location >= NSMaxRange(range) { low = middle + 1 }
            else { return blocks[middle] }
        }
        return nil
    }

    /// The end of the lines an edit ending at `location` can re-indent: up to the next top-level item or heading.
    static func bodyEnd(after location: Int, in text: NSString) -> Int {
        var end = NSMaxRange(text.lineRange(for: NSRange(location: min(location, text.length), length: 0)))
        for _ in 0..<maximumLines where end < text.length {
            let line = contentLine(at: end, in: text)
            if matches(topLevelItem, line) != nil || line.hasPrefix("#") { break }
            end = NSMaxRange(text.lineRange(for: NSRange(location: end, length: 0)))
        }
        return end
    }

    /// `selection` moved out of sealed runs: a caret goes to the text's start; a selection's ends leave the run
    /// (the start forwards, the end back). A selection of whole lines is left as it is.
    static func snapped(_ selection: NSRange, in text: NSString, run: (Int) -> SealedRun?) -> NSRange {
        func isLineStart(_ location: Int) -> Bool {
            location == 0 || text.character(at: location - 1) == 0x0A
        }
        var start = selection.location
        var end = NSMaxRange(selection)
        guard end <= text.length else { return selection }
        if selection.length > 0, isLineStart(start), isLineStart(end) || end == text.length { return selection }
        if let sealed = run(start), start < sealed.end { start = sealed.end }
        if selection.length == 0 { return NSRange(location: start, length: 0) }
        if let sealed = run(end), end > sealed.range.location, end < sealed.end { end = sealed.range.location }
        return NSRange(location: start, length: max(0, end - start))
    }
}
