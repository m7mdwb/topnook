//
//  AnghamiBridge.swift
//  Topnook
//
//  The Anghami desktop app (Electron 11) only tells macOS the title and
//  artist: no artwork, no duration, no position. The web player inside it
//  has all of that, so we read it over Chromium's DevTools protocol on a
//  localhost-only port. Anghami has to be started with
//  --remote-debugging-port, which the launch watcher below takes care of.
//

import AppKit
import Foundation

struct AnghamiSnapshot: Sendable, Equatable {
    var title: String?
    var artist: String?
    var album: String?
    var artworkURL: String?
    var currentTime: Double?
    var duration: Double?
    var isPlaying: Bool?
    var takenAt: Date
}

@MainActor
final class AnghamiBridge {
    static let shared = AnghamiBridge()

    nonisolated static let bundleID = "com.anghami.anghami"
    static let port = 9229

    private let session: URLSession
    private let socketSession: URLSession
    private var socket: URLSessionWebSocketTask?
    private var nextMessageID = 0
    private var artworkCache: (url: String, data: Data)?
    private var launchObserver: NSObjectProtocol?
    private var relaunchInProgress = false
    private var lastRelaunch: Date = .distantPast

    private init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 2
        config.timeoutIntervalForResource = 4
        session = URLSession(configuration: config)

        // No short resource timeout here, it would cut the long-lived socket every few seconds.
        let socketConfig = URLSessionConfiguration.ephemeral
        socketConfig.timeoutIntervalForRequest = 5
        socketSession = URLSession(configuration: socketConfig)
    }

    // MARK: - Reading the player

    /// Returns nil when Anghami isn't reachable (not running, or started without the debug port).
    func snapshot() async -> AnghamiSnapshot? {
        guard let json = await evaluate(Self.snapshotScript),
              let data = json.data(using: .utf8),
              let raw = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }

        var snap = AnghamiSnapshot(takenAt: Date())
        snap.title = (raw["title"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        snap.artist = (raw["artist"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        snap.album = (raw["album"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        snap.artworkURL = (raw["art"] as? String).map(Self.largerArtworkURL)

        if let cur = raw["cur"] as? Double, let dur = raw["dur"] as? Double, dur > 0 {
            snap.currentTime = cur
            snap.duration = dur
        } else if let spans = raw["spans"] as? [String], spans.count >= 2,
                  let elapsed = Self.seconds(from: spans[0]),
                  let remaining = Self.seconds(from: spans[1]) {
            // Fallback before the audio element is captured: the player bar shows elapsed and remaining.
            snap.currentTime = elapsed
            snap.duration = elapsed + remaining
        }

        if let paused = raw["paused"] as? Bool {
            snap.isPlaying = !paused
        } else if let state = raw["state"] as? String {
            snap.isPlaying = state == "playing"
        }
        return snap
    }

    func seek(to time: Double) async -> Bool {
        let script = """
        (() => { const a = window.__topnook && window.__topnook.el;
          if (!a || !isFinite(a.duration)) return "no";
          a.currentTime = Math.max(0, Math.min(\(time), a.duration - 0.5)); return "ok"; })()
        """
        return await evaluate(script) == "ok"
    }

    /// Presses Anghami's own play button. macOS's media command often does nothing once Anghami has
    /// been paused for a while or another app has played something.
    /// - Parameter playing: true to play, false to pause, nil to switch.
    func setPlaying(_ playing: Bool?) async -> Bool {
        let wanted = playing.map { $0 ? "true" : "false" } ?? "null"
        let script = """
        (() => { const want = \(wanted), a = window.__topnook && window.__topnook.el;
          const now = a ? !a.paused : navigator.mediaSession.playbackState === "playing";
          const b = document.querySelector(".play-pause-cont anghami-icon.icon") || document.querySelector(".play-pause-cont");
          if (!b) return "no";
          if (want === null || want !== now) b.click();
          return "ok"; })()
        """
        return await evaluate(script) == "ok"
    }

    func press(_ selector: String) async -> Bool {
        await evaluate("(() => { const b = document.querySelector('\(selector)'); if (!b) return 'no'; b.click(); return 'ok'; })()") == "ok"
    }

    func artwork(for url: String) async -> Data? {
        if let cached = artworkCache, cached.url == url { return cached.data }
        guard let requestURL = URL(string: url),
              let (data, response) = try? await session.data(from: requestURL),
              (response as? HTTPURLResponse)?.statusCode == 200,
              NSImage(data: data) != nil
        else { return nil }
        artworkCache = (url, data)
        return data
    }

    // MARK: - DevTools protocol

    private func evaluate(_ expression: String) async -> String? {
        for attempt in 0..<2 {
            if socket == nil { socket = await connect() }
            guard let socket else { return nil }

            nextMessageID += 1
            let id = nextMessageID
            let message: [String: Any] = [
                "id": id,
                "method": "Runtime.evaluate",
                "params": ["expression": expression, "returnByValue": true],
            ]
            guard let body = try? JSONSerialization.data(withJSONObject: message),
                  let text = String(data: body, encoding: .utf8)
            else { return nil }

            do {
                try await socket.send(.string(text))
                while true {
                    let reply = try await socket.receive()
                    guard case .string(let replyText) = reply,
                          let replyData = replyText.data(using: .utf8),
                          let object = try? JSONSerialization.jsonObject(with: replyData) as? [String: Any],
                          object["id"] as? Int == id
                    else { continue }
                    let result = (object["result"] as? [String: Any])?["result"] as? [String: Any]
                    return result?["value"] as? String
                }
            } catch {
                // Page reloaded or Anghami quit: drop the socket and rediscover once.
                socket.cancel(with: .goingAway, reason: nil)
                self.socket = nil
                if attempt == 1 { return nil }
            }
        }
        return nil
    }

    private func connect() async -> URLSessionWebSocketTask? {
        guard let listURL = URL(string: "http://127.0.0.1:\(Self.port)/json/list"),
              let (data, _) = try? await session.data(from: listURL),
              let targets = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              let page = targets.first(where: {
                  ($0["type"] as? String) == "page" && (($0["url"] as? String) ?? "").contains("play.anghami.com")
              }),
              let wsString = page["webSocketDebuggerUrl"] as? String,
              let wsURL = URL(string: wsString),
              wsURL.host == "127.0.0.1" || wsURL.host == "localhost"
        else { return nil }

        let task = socketSession.webSocketTask(with: wsURL)
        task.maximumMessageSize = 4 * 1024 * 1024
        task.resume()
        return task
    }

    private func isDebugPortOpen() async -> Bool {
        guard let url = URL(string: "http://127.0.0.1:\(Self.port)/json/version"),
              let (_, response) = try? await session.data(from: url)
        else { return false }
        return (response as? HTTPURLResponse)?.statusCode == 200
    }

    // MARK: - Making sure Anghami runs with the debug port

    /// Watches for Anghami starting and, if it came up without the debug port,
    /// quits it and opens it again with the port. Only done at launch, when nothing is playing yet.
    func startLaunchWatcher() {
        guard launchObserver == nil else { return }
        launchObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification,
            object: nil,
            queue: .main
        ) { note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard app?.bundleIdentifier == AnghamiBridge.bundleID else { return }
            Task { @MainActor in
                await AnghamiBridge.shared.ensureDebugPort(justLaunched: true)
            }
        }
        Task { @MainActor in
            await ensureDebugPort(justLaunched: false)
        }
    }

    private func ensureDebugPort(justLaunched: Bool) async {
        guard !relaunchInProgress,
              let app = NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID).first,
              let appURL = app.bundleURL
        else { return }

        // Give a fresh launch a moment to open its port before deciding it has none.
        // At the notch's own start, give macOS time to say whether something is playing.
        try? await Task.sleep(for: .seconds(4))
        if await isDebugPortOpen() { return }

        // Anghami was already open before the notch started: only restart it if it isn't playing.
        if !justLaunched {
            let playing = await nowPlayingIsAnghamiPlaying()
            if playing { return }
        }

        // If the port still isn't there right after a relaunch, relaunching again won't help.
        // Without this check Anghami would be stuck in a quit/open loop.
        guard Date().timeIntervalSince(lastRelaunch) > 60 else {
            NSLog("AnghamiBridge: relaunched already and the port is still closed, giving up")
            return
        }
        lastRelaunch = Date()
        relaunchInProgress = true
        defer { relaunchInProgress = false }
        NSLog("AnghamiBridge: relaunching Anghami with the DevTools port")

        app.terminate()
        for _ in 0..<50 where !app.isTerminated {
            try? await Task.sleep(for: .milliseconds(100))
        }
        if !app.isTerminated {
            NSLog("AnghamiBridge: Anghami did not quit, leaving it alone")
            return
        }

        // Through the helper, because macOS ignores launch arguments from a sandboxed app.
        if await !XPCHelperClient.shared.openAnghamiForNotch() {
            NSLog("AnghamiBridge: the helper could not reopen Anghami, opening it plainly")
            _ = try? await NSWorkspace.shared.openApplication(at: appURL, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    /// Set by NowPlayingController: whether macOS Now Playing says Anghami is playing.
    /// Anghami does report play/pause correctly there, just not time or artwork.
    var isAnghamiPlaying: () -> Bool = { false }

    private func nowPlayingIsAnghamiPlaying() async -> Bool {
        isAnghamiPlaying()
    }

    // MARK: - Helpers

    private static func seconds(from text: String) -> Double? {
        let parts = text.trimmingCharacters(in: .whitespaces).split(separator: ":").compactMap { Double($0) }
        guard !parts.isEmpty, parts.count <= 3 else { return nil }
        return parts.reduce(0) { $0 * 60 + $1 }
    }

    /// Anghami hands the page a 296px cover; ask its CDN for a sharper one.
    private static func largerArtworkURL(_ url: String) -> String {
        guard var components = URLComponents(string: url),
              var items = components.queryItems,
              let index = items.firstIndex(where: { $0.name == "size" })
        else { return url }
        items[index].value = "640"
        components.queryItems = items
        return components.string ?? url
    }

    /// Installs (once per page load) hooks that remember the audio element Anghami plays through,
    /// since it is never attached to the DOM, then reports what is playing.
    private static let snapshotScript = """
    (() => {
      if (!window.__topnook) {
        window.__topnook = { el: null };
        const P = HTMLMediaElement.prototype;
        const origPlay = P.play;
        P.play = function () { window.__topnook.el = this; return origPlay.apply(this, arguments); };
        const d = Object.getOwnPropertyDescriptor(P, 'currentTime');
        if (d && d.get && d.set) {
          Object.defineProperty(P, 'currentTime', {
            configurable: true, enumerable: d.enumerable,
            get() { const n = window.__topnook; if (!n.el || (n.el.paused && !this.paused)) n.el = this; return d.get.call(this); },
            set(v) { return d.set.call(this, v); }
          });
        }
      }
      const a = window.__topnook.el;
      const ms = navigator.mediaSession;
      const m = ms && ms.metadata;
      let art = null;
      if (m && m.artwork && m.artwork.length) art = m.artwork[m.artwork.length - 1].src;
      const spans = [...document.querySelectorAll('span.duration-text')].map(e => e.textContent.trim());
      return JSON.stringify({
        title: m ? m.title : null, artist: m ? m.artist : null, album: m ? m.album : null, art,
        cur: a ? a.currentTime : null,
        dur: a && isFinite(a.duration) ? a.duration : null,
        paused: a ? a.paused : null,
        state: ms ? ms.playbackState : null,
        spans
      });
    })()
    """
}
