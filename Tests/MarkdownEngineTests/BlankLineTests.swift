//
//  BlankLineTests.swift
//  MarkdownEngineTests
//
//  Fork: `ParagraphStyle.collapsesBlankLines` and `HeadingStyle.bottomSpacing`.
//

import Foundation
import Testing
@testable import MarkdownEngine

#if canImport(AppKit)
import AppKit
#else
import UIKit
#endif

@Suite("Fork — blank lines")
struct BlankLineTests {
    private static var configuration: MarkdownEditorConfiguration {
        var configuration = MarkdownEditorConfiguration.default
        configuration.paragraph = ParagraphStyle(spacingFactor: 0.6, lineHeightExtraSpacing: 6, collapsesBlankLines: true)
        configuration.headings.bottomSpacing = 6
        return configuration
    }

    /// The paragraph style the styler leaves on the line holding `needle`, or on the line after it.
    private func style(of needle: String, in text: String, lineAfter: Bool = false) -> NSParagraphStyle? {
        let ns = text as NSString
        var line = ns.paragraphRange(for: ns.range(of: needle))
        if lineAfter { line = ns.paragraphRange(for: NSRange(location: NSMaxRange(line), length: 0)) }
        return MarkdownASTStyler.styleAttributes(text: text, fontName: "SF Pro", fontSize: 17,
                                                 configuration: Self.configuration)
            .last { NSLocationInRange(line.location, $0.range) && $0.attributes[.paragraphStyle] != nil }?
            .attributes[.paragraphStyle] as? NSParagraphStyle
    }

    @Test("a blank line is the font's height, without spacing")
    func blankLine() throws {
        let blank = try #require(style(of: "One", in: "One\n\nTwo\n", lineAfter: true))
        #expect(blank.maximumLineHeight < 22)
        #expect(blank.paragraphSpacing == 0 && blank.paragraphSpacingBefore == 0)
    }

    @Test("the block above a blank line and a heading below one drop their spacing", arguments: [
        "One\n\n## Two\n", "- One\n\n## Two\n", "1. One\n\n## Two\n",
    ])
    func neighbours(_ text: String) throws {
        #expect(try #require(style(of: "One", in: text)).paragraphSpacing == 0)
        #expect(try #require(style(of: "Two", in: text)).paragraphSpacingBefore == 0)
    }

    @Test("without a blank line a heading keeps its top spacing and takes the spacing below it asked for")
    func tight() throws {
        let heading = try #require(style(of: "Two", in: "One\n## Two\n- Three\n"))
        #expect(heading.paragraphSpacingBefore > 0)
        #expect(heading.paragraphSpacing == 6)
    }

    @Test("a blank line in code is left as code")
    func code() throws {
        let blank = try #require(style(of: "One", in: "```\nOne\n\nTwo\n```\n", lineAfter: true))
        #expect(blank.lineBreakMode == .byCharWrapping)
    }
}
