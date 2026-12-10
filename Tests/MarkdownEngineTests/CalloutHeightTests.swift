//
//  CalloutHeightTests.swift
//  MarkdownEngineTests
//
//  Fork: a callout ending the document keeps its bottom padding inside the editor's height as lines are added above it.
//

#if os(macOS)
import AppKit
import SwiftUI
import Testing
@testable import MarkdownEngine

@MainActor
@Suite("Fork — callout height at the document's end")
struct CalloutHeightTests {

    private static func findTextView(_ root: NSView?) -> NativeTextView? {
        guard let root else { return nil }
        if let textView = root as? NativeTextView { return textView }
        for sub in root.subviews {
            if let found = findTextView(sub) { return found }
        }
        return nil
    }

    /// How far the last fragment's drawing reaches below the editor's height, after each Return in the list above.
    @Test("a Return above a callout ending the document leaves room for its bottom padding")
    func returnAboveKeepsThePanelBottom() async {
        let overflows = await MainRunLoop.callout { () -> [CGFloat] in
            _ = NSApplication.shared
            var configuration = MarkdownEditorConfiguration.default
            configuration.callouts = CalloutStyle(
                tint: { _ in .systemBlue }, drawIcon: { _, _, _ in }, titleColor: .labelColor, bodyColor: .textColor,
                foldColor: .gray, targetColor: .systemRed, fillOpacity: 0.09, ringOpacity: 0.24)
            configuration.heightBehavior = .fitsContent
            configuration.textInsets = TextInsets(horizontal: 16, vertical: 8)
            let window = NSWindow(contentRect: NSRect(x: -30000, y: -30000, width: 700, height: 800),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: NativeTextViewWrapper(
                text: .constant("Intro\n- a\n\t- b\n\n> [!note] Questions\n> - "),
                configuration: configuration, documentId: "callout-height"))
            window.orderFrontRegardless()
            MainRunLoop.spin()
            defer { window.close() }
            guard let textView = Self.findTextView(window.contentView), let layoutManager = textView.textLayoutManager
            else { return [] }
            window.makeFirstResponder(textView)
            var overflows: [CGFloat] = []
            for _ in 0..<3 {
                let end = (textView.string as NSString).range(of: "\n\n>").location
                textView.setSelectedRange(NSRange(location: end, length: 0))
                textView.insertNewline(nil)
                MainRunLoop.spin(0.1)
                var last: NSTextLayoutFragment?
                layoutManager.enumerateTextLayoutFragments(from: layoutManager.documentRange.endLocation,
                                                           options: [.reverse, .ensuresLayout]) {
                    last = $0
                    return false
                }
                guard let last else { return [] }
                let panelBottom = textView.textContainerInset.height + last.layoutFragmentFrame.minY
                    + last.renderingSurfaceBounds.maxY
                overflows.append(panelBottom - textView.frame.height)
            }
            return overflows
        }
        #expect(overflows.count == 3)
        #expect(overflows.allSatisfy { $0 <= 0 }, "the panel reaches below the editor by \(overflows)")
    }
}
#endif
