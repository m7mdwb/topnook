//
//  PinText.swift
//  Topnook
//
//  Reads the text in screenshots on the Mac itself, for searching and copying.
//

import AppKit
import SwiftUI
import Vision

enum PinTextReader {
    static func read(_ url: URL) async -> String {
        await Task.detached(priority: .utility) {
            // Arabic is read by a separate model, so it gets its own pass. Keep whichever fits the picture.
            let latin = pass(url, ["en-US", "tr-TR"]), arabic = pass(url, ["ar-SA"])
            let arabicLines = arabic.filter { isArabic($0.text) }
            guard !arabicLines.isEmpty else { return latin.map(\.text).joined(separator: "\n") }
            // On a mixed screen, take Arabic lines from one pass and the rest from the other.
            let others = latin.filter { line in !arabicLines.contains { overlaps($0.box, line.box) } }
            return (arabicLines + others).sorted { $0.box.midY > $1.box.midY }.map(\.text).joined(separator: "\n")
        }.value
    }

    private struct Line { let text: String; let box: CGRect }

    private static func pass(_ url: URL, _ languages: [String]) -> [Line] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        let supported = (try? request.supportedRecognitionLanguages()) ?? []
        request.recognitionLanguages = languages.filter(supported.contains)
        guard !request.recognitionLanguages.isEmpty else { return [] }
        try? VNImageRequestHandler(url: url).perform([request])
        return (request.results ?? []).compactMap { found in
            found.topCandidates(1).first.map { Line(text: $0.string, box: found.boundingBox) }
        }
    }

    static func isArabic(_ text: String) -> Bool {
        let letters = text.unicodeScalars.filter { CharacterSet.letters.contains($0) }
        let arabic = letters.filter { (0x0600...0x06FF).contains($0.value) }
        return !letters.isEmpty && arabic.count * 2 > letters.count
    }

    private static func overlaps(_ a: CGRect, _ b: CGRect) -> Bool {
        let shared = a.intersection(b)
        return !shared.isNull && shared.width * shared.height > 0.4 * min(a.width * a.height, b.width * b.height)
    }
}

enum PinSearch {
    /// Every word must appear somewhere. Capitals and accents don't matter, so "istanbul" finds "İstanbul".
    static func matches(_ pin: Pin, _ query: String) -> Bool {
        let words = fold(query).split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return true }
        let text = fold(pin.isNote ? pin.text : pin.ocr ?? "")
        return words.allSatisfy { text.contains($0) }
    }

    private static func fold(_ text: String) -> String {
        text.replacingOccurrences(of: "ı", with: "i")
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en"))
    }
}

/// The search box. The notch normally refuses the keyboard, so this borrows it and gives it back.
struct PinSearchField: NSViewRepresentable {
    @Binding var text: String
    let onEnd: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> Field {
        let field = Field()
        field.delegate = context.coordinator
        field.placeholderString = "Search pins"
        field.font = PinTextEditor.font(13)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.textColor = .white
        field.onEnd = onEnd
        return field
    }

    func updateNSView(_ field: Field, context: Context) {
        context.coordinator.parent = self
        field.onEnd = onEnd
    }

    static func dismantleNSView(_ field: Field, coordinator: Coordinator) { field.release() }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: PinSearchField
        init(_ parent: PinSearchField) { self.parent = parent }

        func controlTextDidChange(_ note: Notification) {
            if let field = note.object as? NSTextField { parent.text = field.stringValue }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard selector == #selector(NSResponder.cancelOperation(_:)) else { return false }
            parent.onEnd()
            return true
        }
    }

    final class Field: NSTextField {
        var onEnd: () -> Void = {}
        private weak var notch: BoringNotchSkyLightWindow?
        private var observer: NSObjectProtocol?
        private var isHolding = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window, !isHolding else { return }
            isHolding = true
            SharingStateManager.shared.beginInteraction()
            notch = window as? BoringNotchSkyLightWindow
            notch?.wantsKeyForTextInput = true
            observer = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.onEnd() }
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, let window = self.window else { return }
                window.makeKey()
                window.makeFirstResponder(self)
            }
        }

        func release() {
            guard isHolding else { return }
            isHolding = false
            if let observer { NotificationCenter.default.removeObserver(observer) }
            observer = nil
            SharingStateManager.shared.endInteraction()
            let hadKeyboard = notch?.isKeyWindow == true
            notch?.wantsKeyForTextInput = false
            // Typing goes back to the app you were in.
            if hadKeyboard, !NSApp.isActive { NSWorkspace.shared.frontmostApplication?.activate() }
        }

        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            guard event.modifierFlags.intersection([.command, .option, .control]) == .command, currentEditor() != nil else {
                return super.performKeyEquivalent(with: event)
            }
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "v": return NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: self)
            case "c": return NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: self)
            case "x": return NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: self)
            case "a": return NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: self)
            default: return super.performKeyEquivalent(with: event)
            }
        }
    }
}
