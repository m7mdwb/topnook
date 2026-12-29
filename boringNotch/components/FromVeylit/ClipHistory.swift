//
//  ClipHistory.swift
//  Topnook
//
//  Adapted from Veylit (github.com/code-savan/veylit), MIT, Copyright (c) 2026
//  Veylit contributors. See LICENSE-Veylit.txt.
//
//  Remembers what was copied, for a day or a week. Password managers and anything
//  marked as secret are never recorded. Nothing leaves the Mac: Veylit's link
//  previews, which visit copied links, were left out.
//

import AppKit
import Defaults
import ImageIO
import Observation
import SwiftUI

extension Defaults.Keys {
    static let clipHistory = Key<Bool>("clipHistory", default: true)
    static let clipHours = Key<Int>("clipHours", default: 24)
}

struct ClipItem: Identifiable, Codable, Equatable {
    enum Kind: String, Codable, CaseIterable { case text, link, color, image, file }
    var id = UUID()
    var kind: Kind
    var text: String
    var filePaths: [String] = []
    var imageFile: String?
    var appBundleID: String?
    var date = Date()
    var pinned = false
    /// Words found inside an image, so search can find it. Read on this Mac.
    var words: String?

    var title: String {
        switch kind {
        case .text: return "Text"
        case .link: return "Link"
        case .color: return "Colour"
        case .image: return "Picture"
        case .file: return filePaths.count > 1 ? "\(filePaths.count) Files" : "File"
        }
    }
    var symbol: String {
        switch kind {
        case .text: return "text.alignleft"
        case .link: return "link"
        case .color: return "paintpalette.fill"
        case .image: return "photo.fill"
        case .file: return "doc.fill"
        }
    }
    var tint: Color {
        switch kind {
        case .text: return Color(red: 0.45, green: 0.66, blue: 1.0)
        case .link: return Color(red: 0.35, green: 0.86, blue: 0.82)
        case .color: return ClipItem.color(from: text) ?? .pink
        case .image: return Color(red: 1.0, green: 0.55, blue: 0.72)
        case .file: return Color(red: 1.0, green: 0.72, blue: 0.36)
        }
    }

    static func color(from s: String) -> Color? {
        let hex = s.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "")
        guard [3, 6].contains(hex.count), let v = UInt32(hex, radix: 16) else { return nil }
        if hex.count == 3 {
            let r = Double((v >> 8) & 0xF) / 15, g = Double((v >> 4) & 0xF) / 15, b = Double(v & 0xF) / 15
            return Color(red: r, green: g, blue: b)
        }
        return Color(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
}

enum ClipFilter: String, CaseIterable, Identifiable {
    case all, text, links, images, files, colors, pinned
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: return "All"
        case .text: return "Text"
        case .links: return "Links"
        case .images: return "Pictures"
        case .files: return "Files"
        case .colors: return "Colours"
        case .pinned: return "Pinned"
        }
    }
}

@MainActor @Observable
final class ClipboardModel {
    static let shared = ClipboardModel()

    var items: [ClipItem] = [] { didSet { version &+= 1 } }
    @ObservationIgnored private var version = 0
    @ObservationIgnored private var found: (version: Int, query: String, filter: ClipFilter, list: [ClipItem])?
    var query = ""
    var filter: ClipFilter = .all
    var selection = 0
    var visible = false
    var toast: String?
    /// The clip just copied, so its row can say so.
    var copied: UUID?
    /// The row the pointer chose last, if the pointer chose it.
    @ObservationIgnored private(set) var pointed: Int?
    @ObservationIgnored var pointerAt = CGPoint.zero

    func point(at i: Int) { pointed = i; selection = i }
    /// Follows the pointer, but only when it really moved: rows sliding under a still
    /// pointer (arrow keys, opening the window) don't count.
    func hover(_ i: Int) {
        let p = NSEvent.mouseLocation
        guard visible, copied == nil, hypot(p.x - pointerAt.x, p.y - pointerAt.y) > 2 else { return }
        pointerAt = p; point(at: i)
    }
    func keysTookOver() { pointed = nil; pointerAt = NSEvent.mouseLocation }
    /// The last clip deleted from the board, until it closes, so ⌘Z can bring it back.
    private(set) var deleted: ClipItem?

    @ObservationIgnored private var changeCount = NSPasteboard.general.changeCount
    @ObservationIgnored private var ownChangeCount = -1
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var images: [UUID: NSImage] = [:]
    @ObservationIgnored private var thumbs: [UUID: NSImage] = [:]
    @ObservationIgnored private var saveWork: DispatchWorkItem?

    static let excludedApps: Set<String> = ["com.1password.1password", "com.agilebits.onepassword7", "com.bitwarden.desktop", "com.apple.keychainaccess", "com.apple.Passwords", "com.lastpass.LastPass", "com.dashlane.dashlanephonefinal"]
    private static let concealed: Set<String> = ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType", "org.nspasteboard.AutoGeneratedType", "com.agilebits.onepassword"]

    nonisolated(unsafe) static var testFolder: URL?
    static var folder: URL {
        if let testFolder { return testFolder }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("boringNotch/Clipboard", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }

    /// Capitals and accents don't matter when searching. Comparing raw bytes is about ten times quicker than asking the text itself.
    private static func plain(_ s: String) -> String { s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
    private static func has(_ text: String, _ wanted: String) -> Bool {
        var text = text, wanted = wanted
        return text.withUTF8 { a in wanted.withUTF8 { b in b.isEmpty || (!a.isEmpty && memmem(a.baseAddress!, a.count, b.baseAddress!, b.count) != nil) } }
    }

    /// What the window shows. Worked out once per change, not on every redraw or key press.
    var filtered: [ClipItem] {
        let q = query.trimmingCharacters(in: .whitespaces)
        let list = items, kind = filter          // read first, so the window still notices changes
        if let c = found, c.version == version, c.query == q, c.filter == kind { return c.list }
        let wanted = Self.plain(q), hit: (String) -> Bool = { Self.has(Self.plain($0), wanted) }
        let out = list.filter { item in
            switch kind {
            case .all: break
            case .text: guard item.kind == .text else { return false }
            case .links: guard item.kind == .link else { return false }
            case .images: guard item.kind == .image else { return false }
            case .files: guard item.kind == .file else { return false }
            case .colors: guard item.kind == .color else { return false }
            case .pinned: guard item.pinned else { return false }
            }
            return q.isEmpty || hit(item.text) || item.filePaths.contains(where: hit) || item.words.map(hit) == true
        }
        .sorted { $0.pinned != $1.pinned ? $0.pinned : $0.date > $1.date }
        found = (version, q, kind, out)
        return out
    }

    func start() {
        load()
        let t = Timer(timeInterval: 0.5, repeats: true) { _ in MainActor.assumeIsolated { ClipboardModel.shared.poll() } }
        t.tolerance = 0.2
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    static var isBlocked: Bool {
        guard #available(macOS 15.4, *) else { return false }
        return [.ask, .alwaysDeny].contains(NSPasteboard.general.accessBehavior)
    }

    private func poll() {
        let pb = NSPasteboard.general
        guard pb.changeCount != changeCount else { return }
        changeCount = pb.changeCount
        guard Defaults[.clipHistory], pb.changeCount != ownChangeCount else { return }
        // If macOS would ask for permission at every single copy, leave the clipboard alone.
        if Self.isBlocked { return }
        let types = Set((pb.types ?? []).map(\.rawValue))
        guard types.isDisjoint(with: Self.concealed) else { return }
        // Screenshots already go to the Pins tab.
        if Defaults[.autoPinScreenshots], ScreenshotWatcher.looksLikeScreenshot(pb.types ?? []) { return }
        let app = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        if let app, Self.excludedApps.contains(app) { return }
        guard let item = capture(pb, app: app) else { return }
        insert(item)
    }

    private func capture(_ pb: NSPasteboard, app: String?) -> ClipItem? {
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            return ClipItem(kind: .file, text: urls.map(\.lastPathComponent).joined(separator: ", "), filePaths: urls.map(\.path), appBundleID: app)
        }
        if let string = pb.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !string.isEmpty {
            if let url = URL(string: string), let scheme = url.scheme, ["http", "https"].contains(scheme), url.host != nil, !string.contains(" ") {
                return ClipItem(kind: .link, text: string, appBundleID: app)
            }
            if string.count <= 9, ClipItem.color(from: string) != nil, string.hasPrefix("#") {
                return ClipItem(kind: .color, text: string.uppercased(), appBundleID: app)
            }
            return ClipItem(kind: .text, text: String(string.prefix(20_000)), appBundleID: app)
        }
        if let image = NSImage(pasteboard: pb), image.size.width > 1 {
            var item = ClipItem(kind: .image, text: "Picture \(Int(image.size.width)) × \(Int(image.size.height))", appBundleID: app)
            let name = item.id.uuidString + ".png"
            if let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) {
                try? png.write(to: Self.folder.appendingPathComponent(name))
                item.imageFile = name
            }
            // Kept in memory only if it couldn't be saved; full-size screenshots are big.
            if item.imageFile == nil { images[item.id] = image }
            return item
        }
        return nil
    }

    private func insert(_ item: ClipItem) {
        if let i = items.firstIndex(where: { $0.kind == item.kind && $0.text == item.text && $0.filePaths == item.filePaths && item.kind != .image }) {
            var existing = items.remove(at: i)
            existing.date = Date(); existing.appBundleID = item.appBundleID ?? existing.appBundleID
            items.insert(existing, at: 0)
        } else {
            items.insert(item, at: 0)
            readWords(in: item)
        }
        trim()
        scheduleSave()
    }

    private func trim() {
        // Keep pinned clips forever; keep the 300 newest others, and at most 60 images.
        var kept: [ClipItem] = []
        var others = 0, imageCount = 0
        for item in items {
            if item.pinned { kept.append(item); continue }
            if item.kind == .image { imageCount += 1; if imageCount > 60 { removeFiles(item); continue } }
            others += 1
            if others > 300 { removeFiles(item); continue }
            kept.append(item)
        }
        items = kept
    }

    private func removeFiles(_ item: ClipItem) {
        if let f = item.imageFile { try? FileManager.default.removeItem(at: Self.folder.appendingPathComponent(f)) }
        images[item.id] = nil; thumbs[item.id] = nil
    }

    /// Forgets clips past the time limit. Pinned ones stay.
    func prune() {
        let cutoff = Date().addingTimeInterval(-Double(Defaults[.clipHours]) * 3600)
        let old = items.filter { !$0.pinned && $0.date < cutoff }
        guard !old.isEmpty else { return }
        old.forEach(removeFiles)
        items.removeAll { !$0.pinned && $0.date < cutoff }
        selection = 0
        scheduleSave()
    }

    /// The full-size image, read from disk each time.
    func image(for item: ClipItem) -> NSImage? {
        images[item.id] ?? item.imageFile.flatMap { NSImage(contentsOf: Self.folder.appendingPathComponent($0)) }
    }

    /// A small version for lists.
    func thumb(for item: ClipItem) -> NSImage? {
        if let t = thumbs[item.id] { return t }
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 320] as CFDictionary
        guard let f = item.imageFile, let src = CGImageSourceCreateWithURL(Self.folder.appendingPathComponent(f) as CFURL, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, options) else { return images[item.id] }
        let t = NSImage(cgImage: cg, size: .zero)
        thumbs[item.id] = t
        return t
    }

    private func readWords(in item: ClipItem) {
        guard let f = item.imageFile else { return }
        let url = Self.folder.appendingPathComponent(f), id = item.id
        Task.detached(priority: .utility) {
            // The same reader as the Pins tab: English, Turkish and Arabic.
            let words = String(await PinTextReader.read(url).prefix(5000))
            guard !words.isEmpty else { return }
            await MainActor.run { ClipboardModel.shared.setWords(words, for: id) }
        }
    }

    private func setWords(_ words: String, for id: UUID) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].words = words
        scheduleSave()
    }

    func copyWords(_ item: ClipItem) {
        guard let words = item.words else { return }
        let pb = NSPasteboard.general
        pb.clearContents(); pb.setString(words, forType: .string)
        ownChangeCount = pb.changeCount; changeCount = pb.changeCount
        ScreenshotWatcher.shared.ignoreCurrentClipboard()
    }

    // MARK: actions

    func togglePin(_ item: ClipItem) {
        guard let i = items.firstIndex(of: item) else { return }
        withAnimation(.smooth(duration: 0.22)) { items[i].pinned.toggle() }
        scheduleSave()
    }

    func delete(_ item: ClipItem) {
        forgetDeleted()
        withAnimation(.smooth(duration: 0.22)) { items.removeAll { $0.id == item.id }; deleted = item }
        selection = min(selection, max(0, filtered.count - 1))
        scheduleSave()
    }

    func undoDelete() {
        guard let item = deleted else { return }
        withAnimation(.smooth(duration: 0.22)) { items.insert(item, at: items.firstIndex { $0.date < item.date } ?? items.count); deleted = nil }
        selection = filtered.firstIndex { $0.id == item.id } ?? 0
        scheduleSave()
    }

    /// The picture behind a deleted clip goes once it can't be brought back.
    func forgetDeleted() {
        if let item = deleted { removeFiles(item) }
        deleted = nil
    }

    func clear(keepPinned: Bool = true) {
        for item in items where !(keepPinned && item.pinned) { removeFiles(item) }
        withAnimation(.smooth(duration: 0.22)) { items.removeAll { !(keepPinned && $0.pinned) } }
        selection = 0
        scheduleSave()
    }

    /// Puts the clip back on the pasteboard. Returns true if it was written.
    @discardableResult
    func copy(_ item: ClipItem) -> Bool {
        let pb = NSPasteboard.general
        pb.clearContents()
        let written: Bool
        switch item.kind {
        case .file:
            written = pb.writeObjects(item.filePaths.map { URL(fileURLWithPath: $0) as NSURL })
        case .image:
            written = image(for: item).map { pb.writeObjects([$0]) } ?? false
        default:
            written = pb.setString(item.text, forType: .string)
        }
        ScreenshotWatcher.shared.ignoreCurrentClipboard()
        ownChangeCount = pb.changeCount
        changeCount = pb.changeCount
        if let i = items.firstIndex(of: item) { items[i].date = Date(); scheduleSave() }
        return written
    }

    // MARK: persistence

    private func scheduleSave() {
        saveWork?.cancel()
        let snapshot = items
        let work = DispatchWorkItem {
            let url = ClipboardModel.folder.appendingPathComponent("history.json")
            if let data = try? JSONEncoder().encode(snapshot) { try? data.write(to: url, options: .atomic) }
        }
        saveWork = work
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    func load() {
        let url = Self.folder.appendingPathComponent("history.json")
        guard let data = try? Data(contentsOf: url), let list = try? JSONDecoder().decode([ClipItem].self, from: data) else { return }
        items = list
        prune()
    }
}
