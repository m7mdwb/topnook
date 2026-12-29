//
//  PinTextEditor.swift
//  Topnook
//
//  The writing area of an open note: plain text with tick-box lines.
//  A tick box is simply a line starting with "☐ " or "☑ ", so notes copy
//  and paste as ordinary text.
//

import AppKit
import SwiftUI

/// Lets the note's toolbar act on its text view.
@MainActor
final class PinEditorProxy: ObservableObject {
    fileprivate(set) weak var view: PinNSTextView?
    func toggleChecklist() { view?.toggleChecklist() }
}

struct PinTextEditor: NSViewRepresentable {
    @Binding var text: String
    var fontSize: CGFloat
    var isLocked = false
    var focusOnAppear = false
    let proxy: PinEditorProxy

    static func font(_ size: CGFloat) -> NSFont {
        let base = NSFont.systemFont(ofSize: size, weight: .medium)
        guard let rounded = base.fontDescriptor.withDesign(.rounded) else { return base }
        return NSFont(descriptor: rounded, size: size) ?? base
    }

    /// One font for both boxes. Left alone, macOS draws them from two fonts at two sizes.
    static func boxFont(_ size: CGFloat) -> NSFont {
        NSFont(name: "Apple Symbols", size: size * 1.3) ?? font(size)
    }

    /// The same look for the small card in the notch.
    static func preview(_ text: String, size: CGFloat) -> AttributedString {
        var result = AttributedString()
        for (index, line) in text.components(separatedBy: "\n").enumerated() {
            if index > 0 { result += AttributedString("\n") }
            guard line.hasPrefix("☐ ") || line.hasPrefix("☑ ") else {
                result += AttributedString(line)
                continue
            }
            var box = AttributedString(String(line.prefix(1)))
            box.font = Font(boxFont(size))
            var rest = AttributedString(String(line.dropFirst()))
            if line.hasPrefix("☑") {
                rest.strikethroughStyle = .single
                rest.foregroundColor = Color(nsColor: PinPaper.ink).opacity(0.45)
            }
            result += box + rest
        }
        return result
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let view = PinNSTextView(usingTextLayoutManager: false)
        view.baseFont = Self.font(fontSize)
        view.delegate = context.coordinator
        view.string = text
        view.font = view.baseFont
        view.textColor = PinPaper.ink
        view.insertionPointColor = PinPaper.ink
        view.drawsBackground = false
        view.isRichText = false
        view.allowsUndo = true
        view.isEditable = !isLocked
        view.textContainerInset = NSSize(width: 0, height: 2)
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.isVerticallyResizable = true
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        view.autoresizingMask = [.width]
        view.focusOnAppear = focusOnAppear
        view.restyle()
        proxy.view = view

        let scroll = NSScrollView()
        scroll.documentView = view
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let view = scroll.documentView as? PinNSTextView else { return }
        if view.isEditable == isLocked { view.isEditable = !isLocked }
        if view.string != text {
            view.string = text
            view.restyle()
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: PinTextEditor
        init(_ parent: PinTextEditor) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? PinNSTextView else { return }
            view.restyle()
            parent.text = view.string
        }
    }
}

final class PinNSTextView: NSTextView {
    private static let open = "☐ "
    private static let done = "☑ "

    var baseFont = NSFont.systemFont(ofSize: 15)
    var focusOnAppear = false

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil, focusOnAppear else { return }
        focusOnAppear = false
        DispatchQueue.main.async { [weak self] in
            guard let self, let window = self.window else { return }
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(self)
            self.setSelectedRange(NSRange(location: self.string.utf16.count, length: 0))
        }
    }

    // MARK: - Tick boxes

    private func isBoxLine(_ line: String) -> Bool {
        line.hasPrefix(Self.open) || line.hasPrefix(Self.done)
    }

    /// Turns the selected lines into tick boxes, or back into plain lines if they all are already.
    func toggleChecklist() {
        guard isEditable else { return }
        window?.makeFirstResponder(self)
        let text = string as NSString
        let selection = selectedRange()
        let range = text.lineRange(for: selection)
        var block = text.substring(with: range)
        let endsWithNewline = block.hasSuffix("\n")
        if endsWithNewline { block.removeLast() }

        let lines = block.components(separatedBy: "\n")
        let removing = lines.allSatisfy(isBoxLine)
        let changed = lines.map { line in
            if removing { return String(line.dropFirst(2)) }
            return isBoxLine(line) ? line : Self.open + line
        }.joined(separator: "\n")

        insertText(changed + (endsWithNewline ? "\n" : ""), replacementRange: range)
        let caret = selection.length == 0 && lines.count == 1
            ? max(range.location, selection.location + (removing ? -2 : 2))
            : range.location + changed.utf16.count
        setSelectedRange(NSRange(location: min(caret, string.utf16.count), length: 0))
    }

    /// Return carries the list on; Return on an empty tick box ends it.
    override func insertNewline(_ sender: Any?) {
        let text = string as NSString
        let selection = selectedRange()
        let range = text.lineRange(for: NSRange(location: selection.location, length: 0))
        let line = text.substring(with: range).trimmingCharacters(in: .newlines)
        guard isBoxLine(line), selection.location >= range.location + 2 else {
            super.insertNewline(sender)
            return
        }
        if line.dropFirst(2).trimmingCharacters(in: .whitespaces).isEmpty {
            insertText("", replacementRange: NSRange(location: range.location, length: line.utf16.count))
        } else {
            insertText("\n" + Self.open, replacementRange: selection)
        }
    }

    override func mouseDown(with event: NSEvent) {
        if let box = boxLocation(at: convert(event.locationInWindow, from: nil)) {
            tick(at: box)
            return
        }
        super.mouseDown(with: event)
    }

    private func boxLocation(at point: NSPoint) -> Int? {
        guard let layoutManager, let textContainer, !string.isEmpty else { return nil }
        let inside = NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        let index = layoutManager.characterIndex(for: inside, in: textContainer, fractionOfDistanceBetweenInsertionPoints: nil)
        let text = string as NSString
        guard index < text.length else { return nil }
        let start = text.lineRange(for: NSRange(location: index, length: 0)).location
        guard isBoxLine(text.substring(from: start)) else { return nil }
        let glyphs = layoutManager.glyphRange(forCharacterRange: NSRange(location: start, length: 1), actualCharacterRange: nil)
        let rect = layoutManager.boundingRect(forGlyphRange: glyphs, in: textContainer)
        return rect.insetBy(dx: -4, dy: -3).contains(inside) ? start : nil
    }

    private func tick(at location: Int) {
        guard isEditable else { return }
        let range = NSRange(location: location, length: 1)
        let ticked = (string as NSString).substring(with: range) == "☑"
        let selection = selectedRange()
        insertText(ticked ? "☐" : "☑", replacementRange: range)
        setSelectedRange(selection)
    }

    /// Finished lines are dimmed and struck through.
    func restyle() {
        guard let storage = textStorage else { return }
        let text = string as NSString
        let all = NSRange(location: 0, length: text.length)
        let spacing = NSMutableParagraphStyle()
        spacing.lineSpacing = 4
        let plain: [NSAttributedString.Key: Any] = [
            .font: baseFont, .foregroundColor: PinPaper.ink, .paragraphStyle: spacing,
        ]
        storage.beginEditing()
        storage.setAttributes(plain, range: all)
        text.enumerateSubstrings(in: all, options: .byParagraphs) { line, range, _, _ in
            guard let line, self.isBoxLine(line) else { return }
            storage.addAttribute(.font, value: PinTextEditor.boxFont(self.baseFont.pointSize),
                                 range: NSRange(location: range.location, length: 1))
            guard line.hasPrefix(Self.done), range.length > 2 else { return }
            storage.addAttributes([
                .strikethroughStyle: NSUnderlineStyle.single.rawValue,
                .foregroundColor: PinPaper.ink.withAlphaComponent(0.45),
            ], range: NSRange(location: range.location + 2, length: range.length - 2))
        }
        storage.endEditing()
        // New text must not inherit the struck-through look.
        typingAttributes = plain
    }

    // MARK: - Keys

    /// Esc stops typing but leaves the note open.
    override func cancelOperation(_ sender: Any?) {
        window?.makeFirstResponder(nil)
    }

    /// The app stays in the background, so its Edit menu can't be relied on for these.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self else { return super.performKeyEquivalent(with: event) }
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        switch (event.charactersIgnoringModifiers?.lowercased(), modifiers) {
        case ("c", .command): copy(nil)
        case ("v", .command): pasteAsPlainText(nil)
        case ("x", .command): cut(nil)
        case ("a", .command): selectAll(nil)
        case ("z", .command): undoManager?.undo()
        case ("z", [.command, .shift]): undoManager?.redo()
        case ("l", [.command, .shift]): toggleChecklist()
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }
}
