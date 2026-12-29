//
//  NotchBackup.swift
//  Topnook
//
//  Writes one dated folder of plain files that open anywhere, reads it back, and
//  clears out the oldest ones. Knows nothing about the app, so it can be tested alone.
//

import CryptoKit
import Foundation

struct BackupItem: Sendable {
    enum Group: String, CaseIterable, Sendable { case notes = "Notes", screenshots = "Screenshots", clipboard = "Clipboard" }
    enum Body: Sendable {
        case text(String)
        /// A picture on disk. Its file name never changes once saved.
        case picture(URL)
    }
    var group: Group
    var title: String
    var body: Body
}

enum BackupProblem: LocalizedError {
    case noFolder, readBack(String)

    var errorDescription: String? {
        switch self {
        case .noFolder: return "iCloud Drive wasn't found on this Mac. Switch it on in System Settings, under your name > iCloud."
        case .readBack(let name): return "“\(name)” didn't read back the way it was saved."
        }
    }
}

enum NotchBackup {
    struct File: Sendable {
        var path: String
        var body: BackupItem.Body
    }

    struct Result: Sendable {
        var counts: [BackupItem.Group: Int] = [:]
        /// Pictures that were gone or unreadable. The rest is still backed up.
        var missing = 0
    }

    static let daysKept = 14
    /// Tells the iPhone the text is UTF-8. Without it, Arabic, Turkish and tick boxes can turn into gibberish there.
    private static let mark = Data([0xEF, 0xBB, 0xBF])

    // MARK: names

    static func dayName(_ date: Date, timeZone: TimeZone = .current) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.calendar = Calendar(identifier: .gregorian)
        format.timeZone = timeZone
        format.dateFormat = "yyyy-MM-dd"
        return format.string(from: date)
    }

    /// The first line with something in it, made safe as a file name.
    static func title(from text: String, or fallback: String) -> String {
        for line in text.components(separatedBy: .newlines) {
            var line = line
            if line.hasPrefix("☐") || line.hasPrefix("☑") { line.removeFirst() }
            let unsafe = CharacterSet(charactersIn: "/\\:?%*|\"<>").union(.controlCharacters)
                .subtracting(CharacterSet(charactersIn: "\u{200C}\u{200D}")) // These hold emoji and Persian words together.
            let words = line.components(separatedBy: unsafe).joined(separator: " ")
                .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
            var name = String(words.drop { ".~$ ".contains($0) }.prefix(50))
            // A file name holds 255 bytes, and one emoji can take 25 of them.
            while name.utf8.count > 150 { name.removeLast() }
            name = name.trimmingCharacters(in: CharacterSet(charactersIn: ". "))
            if !name.isEmpty { return name }
        }
        return fallback
    }

    static func files(for items: [BackupItem]) -> [File] {
        var taken = Set<String>()
        return items.map { item in
            let ending: String
            if case .text = item.body { ending = "txt" } else { ending = "png" }
            var number = 1, path: String
            repeat {
                path = "\(item.group.rawValue)/\(item.title)\(number > 1 ? " \(number)" : "").\(ending)"
                number += 1
            } while !taken.insert(path.folding(options: .caseInsensitive, locale: nil).decomposedStringWithCanonicalMapping).inserted
            return File(path: path, body: item.body)
        }
    }

    // MARK: when

    /// Changes only when something that gets backed up changes.
    static func fingerprint(_ files: [File]) -> String {
        var hash = SHA256()
        for file in files.sorted(by: { $0.path < $1.path }) {
            let content: String
            switch file.body {
            case .text(let text): content = text
            case .picture(let url): content = url.lastPathComponent
            }
            for part in [file.path, content] {
                hash.update(data: Data("\(part.utf8.count):\(part)".utf8))
            }
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func isDue(today: String, days: [String], last: String, current: String) -> Bool {
        !days.contains(today) && (days.isEmpty || last != current)
    }

    /// The dated folders, oldest first. Anything else in there is not ours to touch.
    static func days(in root: URL) -> [String] {
        let found = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey])) ?? []
        return found.filter { url in
            guard let kind = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
                  kind.isDirectory == true, kind.isSymbolicLink != true else { return false }
            return isDay(url.lastPathComponent)
        }
        .map(\.lastPathComponent).sorted()
    }

    static func isDay(_ name: String) -> Bool {
        name.utf8.count == 10 && name.range(of: "^[0-9]{4}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])$", options: .regularExpression) != nil
    }

    // MARK: writing

    /// Built aside first, so iCloud never sees half a backup and today's earlier one stays until the new one is ready.
    static func write(_ files: [File], day: String, in root: URL, aside: URL = FileManager.default.temporaryDirectory) throws -> Result {
        let fm = FileManager.default
        guard fm.fileExists(atPath: root.deletingLastPathComponent().path) else { throw BackupProblem.noFolder }
        try fm.createDirectory(at: root, withIntermediateDirectories: true)

        let draft = aside.appendingPathComponent("notch-backup-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: draft) }
        try fm.createDirectory(at: draft, withIntermediateDirectories: true)

        var result = Result()
        var written: [String: SHA256Digest] = [:]
        for file in files {
            let data: Data
            switch file.body {
            case .text(let text): data = mark + Data(text.utf8)
            case .picture(let url):
                guard let picture = try? Data(contentsOf: url), !picture.isEmpty else { result.missing += 1; continue }
                data = picture
            }
            let url = draft.appendingPathComponent(file.path)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url)
            written[file.path] = SHA256.hash(data: data)
            if let group = BackupItem.Group(rawValue: String(file.path.prefix { $0 != "/" })) { result.counts[group, default: 0] += 1 }
        }
        try check(draft, against: written)

        let target = root.appendingPathComponent(day, isDirectory: true)
        if fm.fileExists(atPath: target.path) {
            _ = try fm.replaceItemAt(target, withItemAt: draft)
        } else {
            try fm.moveItem(at: draft, to: target)
        }
        try check(target, against: written)
        return result
    }

    /// Reads every file back and compares it with what was meant to be saved.
    private static func check(_ folder: URL, against written: [String: SHA256Digest]) throws {
        for (path, digest) in written {
            guard let data = try? Data(contentsOf: folder.appendingPathComponent(path)), SHA256.hash(data: data) == digest else {
                throw BackupProblem.readBack(path)
            }
        }
    }

    /// A note as it was, from a backup.
    static func text(at url: URL) throws -> String {
        let data = try Data(contentsOf: url)
        return String(decoding: data.starts(with: mark) ? data.dropFirst(mark.count) : data, as: UTF8.self)
    }

    /// Counts backups, not calendar days: quiet weeks make no new ones, and must not cost the old ones.
    static func removeOldest(in root: URL, keeping count: Int = daysKept) throws {
        for day in days(in: root).dropLast(max(count, 1)) {
            try FileManager.default.removeItem(at: root.appendingPathComponent(day, isDirectory: true))
        }
    }
}
