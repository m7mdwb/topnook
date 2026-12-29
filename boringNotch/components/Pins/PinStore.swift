//
//  PinStore.swift
//  Topnook
//
//  Sticky notes and screenshots kept in the notch. Everything is saved in the
//  app's own Application Support folder: pins.json plus one PNG per screenshot.
//

import AppKit
import SwiftUI

enum PinPaper: String, Codable, CaseIterable, Identifiable {
    case butter, mint, sky, blossom, plain

    var id: String { rawValue }

    var name: String {
        switch self {
        case .butter: return "Yellow"
        case .mint: return "Green"
        case .sky: return "Blue"
        case .blossom: return "Pink"
        case .plain: return "White"
        }
    }

    var color: Color {
        switch self {
        case .butter: return Color(red: 1.00, green: 0.87, blue: 0.42)
        case .mint: return Color(red: 0.70, green: 0.90, blue: 0.74)
        case .sky: return Color(red: 0.68, green: 0.85, blue: 0.98)
        case .blossom: return Color(red: 1.00, green: 0.74, blue: 0.80)
        case .plain: return Color(red: 0.96, green: 0.96, blue: 0.95)
        }
    }

    static let ink = NSColor(red: 0.13, green: 0.12, blue: 0.09, alpha: 1)
}

struct Pin: Codable, Identifiable, Equatable {
    var id = UUID()
    /// nil for a note, a file name inside the pins folder for a screenshot.
    var imageFile: String?
    var text = ""
    var paper: PinPaper = .butter
    var createdAt = Date()
    /// Where it floats on screen, nil while it is put away in the notch.
    var floatingFrame: CGRect?
    /// Where it was last time, so it reopens in the same place.
    var lastFrame: CGRect?
    var staysOnTop = true
    var isLocked = false
    // Added later. Optional, so pins saved before them still load.
    /// Text found in a screenshot. nil means not read yet, empty means there was none.
    var ocr: String?
    var keep: Bool?

    var isNote: Bool { imageFile == nil }
    var isFloating: Bool { floatingFrame != nil }
    var isKept: Bool { keep == true }
}

@MainActor
final class PinStore: ObservableObject {
    static let shared = PinStore()

    @Published private(set) var pins: [Pin] = []

    private let folder: URL
    private var indexURL: URL { folder.appendingPathComponent("pins.json") }
    private var saveTask: Task<Void, Never>?
    private var readTask: Task<Void, Never>?
    private let images = NSCache<NSString, NSImage>()

    private init() {
        let fm = FileManager.default
        let support = (try? fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? fm.temporaryDirectory
        folder = support.appendingPathComponent("boringNotch/Pins", isDirectory: true)
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        load()
    }

    func pin(_ id: UUID) -> Pin? { pins.first { $0.id == id } }

    /// A new note takes the colour of the latest one.
    var nextPaper: PinPaper { pins.first(where: \.isNote)?.paper ?? .butter }

    @discardableResult
    func addNote() -> Pin {
        let pin = Pin(paper: nextPaper)
        pins.insert(pin, at: 0)
        save()
        return pin
    }

    func addScreenshot(png: Data) throws {
        let name = UUID().uuidString + ".png"
        try png.write(to: folder.appendingPathComponent(name), options: .atomic)
        pins.insert(Pin(imageFile: name), at: 0)
        save()
        readMissingText()
    }

    func update(_ id: UUID, _ change: (inout Pin) -> Void) {
        guard let index = pins.firstIndex(where: { $0.id == id }) else { return }
        var pin = pins[index]
        change(&pin)
        guard pin != pins[index] else { return }
        pins[index] = pin
        scheduleSave()
    }

    func delete(_ id: UUID) {
        guard let pin = pin(id) else { return }
        PinPanels.shared.close(id)
        pins.removeAll { $0.id == id }
        save()
        // To the Trash where possible, so a screenshot deleted by mistake can come back.
        if let file = pin.imageFile {
            let url = folder.appendingPathComponent(file)
            if (try? FileManager.default.trashItem(at: url, resultingItemURL: nil)) == nil {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    func imageURL(for pin: Pin) -> URL? {
        pin.imageFile.map { folder.appendingPathComponent($0) }
    }

    func image(for pin: Pin) -> NSImage? {
        guard let file = pin.imageFile else { return nil }
        if let cached = images.object(forKey: file as NSString) { return cached }
        guard let image = NSImage(contentsOf: folder.appendingPathComponent(file)) else { return nil }
        images.setObject(image, forKey: file as NSString)
        return image
    }

    /// Reads screenshots one at a time in the background.
    func readMissingText() {
        guard readTask == nil else { return }
        readTask = Task { [weak self] in
            while let self, let pin = self.pins.first(where: { !$0.isNote && $0.ocr == nil }), let url = self.imageURL(for: pin) {
                let text = await PinTextReader.read(url)
                self.update(pin.id) { $0.ocr = text }
            }
            self?.readTask = nil
        }
    }

    static func expired(_ pins: [Pin], days: Int, now: Date) -> [Pin] {
        guard days > 0 else { return [] }
        return pins.filter { !$0.isNote && !$0.isKept && !$0.isFloating && now.timeIntervalSince($0.createdAt) > TimeInterval(days) * 86_400 }
    }

    func removeExpired(days: Int) {
        for pin in Self.expired(pins, days: days, now: Date()) { delete(pin.id) }
    }

    func copyText(_ pin: Pin) {
        guard let text = pin.ocr, !text.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        ScreenshotWatcher.shared.ignoreCurrentClipboard()
    }

    func copy(_ pin: Pin) {
        let board = NSPasteboard.general
        board.clearContents()
        if let image = image(for: pin) {
            board.writeObjects([image])
        } else {
            board.setString(pin.text, forType: .string)
        }
        ScreenshotWatcher.shared.ignoreCurrentClipboard()
    }

    // MARK: - Saving

    /// Typing and dragging change pins many times a second, so those wait for a pause.
    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            self?.save()
        }
    }

    func save() {
        saveTask?.cancel()
        saveTask = nil
        do {
            try JSONEncoder().encode(pins).write(to: indexURL, options: .atomic)
        } catch {
            NSLog("Pins: could not save: %@", error.localizedDescription)
        }
    }

    private func load() {
        guard let data = try? Data(contentsOf: indexURL) else { return }
        do {
            pins = try JSONDecoder().decode([Pin].self, from: data)
        } catch {
            // Keep the unreadable file: the next save would otherwise overwrite it.
            let backup = folder.appendingPathComponent("pins-unreadable-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.moveItem(at: indexURL, to: backup)
            NSLog("Pins: could not read pins.json, kept a copy: %@", error.localizedDescription)
        }
    }
}
