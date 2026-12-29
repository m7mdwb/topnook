//
//  BackupCenter.swift
//  Topnook
//
//  Once a day, copies the notes, the kept screenshots and the pinned clipboard items
//  to iCloud Drive > Topnook Backup. The sandbox opens that one folder and nothing
//  around it (see the entitlements).
//

import AppKit
import Defaults
import SwiftUI

extension Defaults.Keys {
    static let dailyBackup = Key<Bool>("dailyBackup", default: false)
    static let lastBackup = Key<Date?>("lastBackup", default: nil)
    static let lastBackupContents = Key<String>("lastBackupContents", default: "")
    static let backupFingerprint = Key<String>("backupFingerprint", default: "")
    static let backupProblem = Key<String>("backupProblem", default: "")
}

@MainActor
final class BackupCenter: ObservableObject {
    static let shared = BackupCenter()

    @Published private(set) var isRunning = false

    static let folder: URL = {
        let home = getpwuid(getuid()).map { String(cString: $0.pointee.pw_dir) } ?? NSHomeDirectory()
        return URL(fileURLWithPath: home).appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs/Topnook Backup", isDirectory: true)
    }()

    /// Called every few minutes. Does nothing unless today has no backup yet and something changed.
    func runIfDue() async {
        guard Defaults[.dailyBackup] else { return }
        await run(always: false)
    }

    func runNow() async { await run(always: true) }

    private func run(always: Bool) async {
        guard !isRunning else { return }
        let items = Self.items(pins: PinStore.shared.pins, clips: ClipboardModel.shared.items)
        guard !items.isEmpty else {
            if always { Defaults[.backupProblem] = "There is nothing to back up yet: no notes, kept screenshots or pinned clipboard items." }
            return
        }
        isRunning = true
        defer { isRunning = false }

        let root = Self.folder, now = Date(), last = Defaults[.backupFingerprint]
        // Files are slow, and iCloud's can be slower, so none of this holds the notch up.
        let outcome = await Task.detached(priority: .utility) { () -> Result<(NotchBackup.Result, String)?, Error> in
            Result {
                let files = NotchBackup.files(for: items), current = NotchBackup.fingerprint(files), today = NotchBackup.dayName(now)
                guard always || NotchBackup.isDue(today: today, days: NotchBackup.days(in: root), last: last, current: current) else { return nil }
                let result = try NotchBackup.write(files, day: today, in: root)
                try NotchBackup.removeOldest(in: root)
                return (result, current)
            }
        }.value

        switch outcome {
        case .success(nil): break
        case .success(let (result, current)?):
            Defaults[.lastBackup] = now
            Defaults[.lastBackupContents] = Self.describe(result)
            Defaults[.backupFingerprint] = current
            Defaults[.backupProblem] = result.missing == 0 ? "" : "\(result.missing) picture\(result.missing == 1 ? "" : "s") could not be read and \(result.missing == 1 ? "is" : "are") not in the backup."
        case .failure(let error):
            Defaults[.backupProblem] = "The last try didn't work. \(error.localizedDescription)"
            NSLog("Backup: %@", String(describing: error))
        }
    }

    static func items(pins: [Pin], clips: [ClipItem]) -> [BackupItem] {
        var items: [BackupItem] = []
        for pin in pins {
            if pin.isNote {
                guard !pin.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
                items.append(BackupItem(group: .notes, title: NotchBackup.title(from: pin.text, or: "Note"), body: .text(pin.text)))
            } else if pin.isKept, let url = PinStore.shared.imageURL(for: pin) {
                let name = (PinExport.fileName(for: pin) as NSString).deletingPathExtension
                items.append(BackupItem(group: .screenshots, title: name, body: .picture(url)))
            }
        }
        // Using a pinned clip moves it to the top. In a fixed order, that isn't a change.
        for clip in clips.filter(\.pinned).sorted(by: { $0.id.uuidString < $1.id.uuidString }) {
            switch clip.kind {
            case .image:
                let url = ClipboardModel.folder.appendingPathComponent(clip.imageFile ?? "not saved")
                items.append(BackupItem(group: .clipboard, title: "Picture", body: .picture(url)))
            case .file:
                // Only where the files are. The sandbox can't read the files themselves.
                items.append(BackupItem(group: .clipboard, title: NotchBackup.title(from: "File " + clip.text, or: "File"), body: .text(clip.filePaths.joined(separator: "\n"))))
            case .link:
                items.append(BackupItem(group: .clipboard, title: NotchBackup.title(from: "Link " + (URL(string: clip.text)?.host ?? ""), or: "Link"), body: .text(clip.text)))
            case .text, .color:
                items.append(BackupItem(group: .clipboard, title: NotchBackup.title(from: clip.text, or: "Text"), body: .text(clip.text)))
            }
        }
        return items
    }

    static func describe(_ result: NotchBackup.Result) -> String {
        let parts = [(BackupItem.Group.notes, "note"), (.screenshots, "screenshot"), (.clipboard, "clipboard item")].compactMap { group, name -> String? in
            guard let count = result.counts[group], count > 0 else { return nil }
            return "\(count) \(name)\(count == 1 ? "" : "s")"
        }
        return parts.formatted(.list(type: .and).locale(Locale(identifier: "en_GB")))
    }
}

struct BackupSettingsSection: View {
    @ObservedObject private var center = BackupCenter.shared
    @Default(.lastBackup) private var last
    @Default(.lastBackupContents) private var contents
    @Default(.backupProblem) private var problem

    var body: some View {
        Section {
            Defaults.Toggle("Back up to iCloud Drive once a day", key: .dailyBackup)
            LabeledContent("Last backup") {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(last.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "Not yet")
                    if last != nil { Text(contents).font(.caption).foregroundStyle(.secondary) }
                }
            }
            if !problem.isEmpty {
                Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
            Button(center.isRunning ? "Backing up…" : "Back up now") { Task { await center.runNow() } }
                .disabled(center.isRunning)
        } header: {
            Text("Backup")
        } footer: {
            Text("Notes, screenshots marked Keep and pinned clipboard items go to iCloud Drive > Topnook Backup. The last 14 backups are kept, and days with no changes are skipped. Pinned clipboard items leave this Mac, so don't pin bank details or passwords.")
        }
    }
}
