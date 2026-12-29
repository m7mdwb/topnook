//
//  ClaudeStatus.swift
//  Topnook
//
//  Shows what Claude Code is doing. A hook (claude-code/topnook-status.js, see the README)
//  writes one small file per session; this reads them.
//

import AppKit
import Foundation

struct ClaudeSession: Codable, Equatable {
    var session: String
    /// working, waiting or done
    var state: String
    var project: String
    var app: String
    /// Milliseconds since 1970: when this state began, and the last sign of life.
    var since: Double
    var updated: Double

    var key: String { "\(session)|\(state)|\(Int(since))" }
}

struct ClaudePill: Equatable {
    enum Kind { case working, waiting, done }
    var kind: Kind
    var session: ClaudeSession
    var count: Int

    func text(now: Date) -> String {
        let place = session.project.isEmpty ? "" : " in \(session.project)"
        switch kind {
        case .waiting: return "Claude needs you" + place
        case .done: return "Claude is done" + place
        case .working:
            let elapsed = max(0, Int(now.timeIntervalSince1970 - session.since / 1000))
            let time = String(format: "%d:%02d", elapsed / 60, elapsed % 60)
            return count > 1 ? "Claude working on \(count)" : "Claude \(time)"
        }
    }
}

enum ClaudeStatusRules {
    /// One pill at most: needing you comes first, then finished, then working.
    static func pill(for sessions: [ClaudeSession], now: Date, frontApp: String?, seen: Set<String>) -> ClaudePill? {
        func age(_ time: Double) -> TimeInterval { now.timeIntervalSince1970 - time / 1000 }
        let newest = sessions.sorted { $0.since > $1.since }

        // Shown even over the app Claude runs in, since it may be another chat that asks.
        if let one = newest.first(where: { $0.state == "waiting" && age($0.updated) < 12 * 3600 && !seen.contains($0.key) }) {
            return ClaudePill(kind: .waiting, session: one, count: 1)
        }
        let elsewhere = newest.filter { $0.app.isEmpty || $0.app != frontApp }
        if let one = elsewhere.first(where: { $0.state == "done" && age($0.updated) < 180 && !seen.contains($0.key) }) {
            return ClaudePill(kind: .done, session: one, count: 1)
        }
        // A crashed session never says it stopped, so silence for this long counts as gone.
        let busy = elsewhere.filter { $0.state == "working" && age($0.updated) < 20 * 60 }
        return busy.last.map { ClaudePill(kind: .working, session: $0, count: busy.count) }
    }
}

@MainActor
final class ClaudeStatus: ObservableObject {
    static let shared = ClaudeStatus()

    @Published private(set) var pill: ClaudePill?
    private var seen: Set<String> = []

    func update(now: Date, enabled: Bool) {
        guard enabled else {
            if pill != nil { pill = nil }
            return
        }
        let sessions = Self.read(PinExport.folder.appendingPathComponent("claude", isDirectory: true))
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        // Finished while you were looking at it: no need to say so later.
        for one in sessions where one.state == "done" && one.app == front { seen.insert(one.key) }
        let next = ClaudeStatusRules.pill(for: sessions, now: now, frontApp: front, seen: seen)
        if next != pill { pill = next }
    }

    func open() {
        guard let pill else { return }
        seen.insert(pill.session.key)
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: pill.session.app) {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
        EventAlerts.shared.tickNow()
    }

    nonisolated static func read(_ folder: URL) -> [ClaudeSession] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }.compactMap { file in
            (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(ClaudeSession.self, from: $0) }
        }
    }
}
