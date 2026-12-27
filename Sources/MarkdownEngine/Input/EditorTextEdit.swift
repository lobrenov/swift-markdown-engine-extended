//
//  EditorTextEdit.swift
//  MarkdownEngine
//
//  Fork: the embedder's text input hook and its edits, and the gutter click.
//

import Foundation

/// Fork: one replacement in the editor's text. Offsets are UTF-16, in the text as the editor shows it (a wiki
/// link is `[[name]]`).
public struct EditorTextEdit: Sendable, Equatable {
    /// What it replaces.
    public var range: NSRange
    public var replacement: String
    /// The selection afterwards, in the resulting text; nil keeps the selection on the same text.
    public var selection: NSRange?
    /// What Undo calls it.
    public var actionName: String?

    public init(range: NSRange, replacement: String, selection: NSRange? = nil, actionName: String? = nil) {
        self.range = range
        self.replacement = replacement
        self.selection = selection
        self.actionName = actionName
    }
}

/// Fork: an edit the user is about to make (see ``NativeTextViewWrapper/onTextInput``).
public struct EditorTextInput: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        /// Return.
        case newline
        /// Backspace, at a caret or over a selection.
        case backspace
        /// A deletion elsewhere (forward delete).
        case delete
        /// Typed or pasted text.
        case insertion
    }

    public let kind: Kind
    /// The text before the edit.
    public let text: String
    public let selection: NSRange
    /// What the edit would replace, and with what.
    public let range: NSRange
    public let replacement: String
}

/// Fork: a click or tap on a gutter item's label (see ``NativeTextViewWrapper/onGutterClick``).
public struct ListGutterClick: Sendable, Equatable {
    /// The UTF-16 offset of the item's line.
    public let location: Int
    public let label: String
    /// The label in the text view's coordinates.
    public let rect: CGRect
    /// The label in screen coordinates on the Mac and window coordinates on iOS, to anchor a popover.
    public let anchorRect: CGRect
}
