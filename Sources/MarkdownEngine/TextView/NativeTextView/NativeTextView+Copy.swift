//
//  NativeTextView+Copy.swift
//  MarkdownEngine
//
//  Created by Luca Chen on 09.07.26.
//
//  Copy override. The storage holds RAW markdown styled in place, so the
//  default copy serializes junk (leaked syntax markers, raw caret line,
//  missing thematic breaks). Instead we hand the selected raw markdown to
//  `MarkdownPasteboardWriter`, which renders a clean HTML/RTF/web-archive set
//  and keeps the raw markdown as the plain-text flavor.
//

#if os(macOS)
import AppKit

extension NativeTextView {
    override func copy(_ sender: Any?) {
        // Fork: a selected image goes to `onImageEmbed`.
        if sendSelectedImageEmbed(.copy) { return }
        guard selectedRange().length > 0 else {
            super.copy(sender)
            return
        }
        // Fork: with the markers sealed, a copy of whole items takes the first one's marker too.
        let sel = (delegate as? NativeTextViewCoordinator)?.copyRange(for: selectedRange(), in: self) ?? selectedRange()
        let raw = (string as NSString).substring(with: sel)
        MarkdownPasteboardWriter.write(markdown: raw, storageMarkdown: storageMarkdown(in: sel),
                                       to: pasteboard, extensions: configuration.extensions,
                                       directives: configuration.directives,
                                       directiveSettings: configuration.directiveSettings)
    }
}
#endif
