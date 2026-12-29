//
//  NowPlayingController.swift
//  boringNotch
//
//  Created by Alexander on 2025-03-29.
//

import AppKit
import Combine
import Defaults
import Foundation

@MainActor
final class NowPlayingController: NowPlayingRuntimeControlling {
    func updatePlaybackInfo() async {
        await fetchFavoriteStateIfSupported()
    }

    // MARK: - Properties
    @Published private(set) var playbackState: PlaybackState = .init(
        bundleIdentifier: MediaAppBundleID.appleMusic
    )

    var playbackStatePublisher: AnyPublisher<PlaybackState, Never> {
        $playbackState.eraseToAnyPublisher()
    }

    var supportsVolumeControl: Bool {
        let bundleID = playbackState.bundleIdentifier
        return bundleID == MediaAppBundleID.appleMusic || bundleID == MediaAppBundleID.spotify
    }

    var supportsFavorite: Bool {
        let bundleID = playbackState.bundleIdentifier
        return bundleID == MediaAppBundleID.appleMusic
    }

    func setFavorite(_ favorite: Bool) async {
        let bundleID = playbackState.bundleIdentifier

        if bundleID == MediaAppBundleID.appleMusic {
            let runningApps = NSRunningApplication.runningApplications(withBundleIdentifier: MediaAppBundleID.appleMusic)
            if !runningApps.isEmpty {
                let script = """
                tell application "Music"
                    try
                        set favorited of current track to \(favorite ? "true" : "false")
                    end try
                end tell
                """
                try? await AppleScriptHelper.executeVoid(script)
            }
        }

        // Update the favorite state locally and fetch updated info
        try? await Task.sleep(for: .milliseconds(150))
        await updatePlaybackInfo()
    }

    // MARK: - Media Remote Functions
    private let mediaRemoteBundle: CFBundle
    private let MRMediaRemoteSendCommandFunction: @convention(c) (Int, AnyObject?) -> Void
    private let MRMediaRemoteSetElapsedTimeFunction: @convention(c) (Double) -> Void
    private let MRMediaRemoteSetShuffleModeFunction: @convention(c) (Int) -> Void
    private let MRMediaRemoteSetRepeatModeFunction: @convention(c) (Int) -> Void
    private let adapterScriptURL: URL
    private let adapterFrameworkPath: String

    let runtimeFailures: AsyncStream<Void>
    private let runtimeFailureContinuation: AsyncStream<Void>.Continuation

    private var streamSession: NowPlayingStreamSession?

    // Anghami: richer data read from inside the app, see AnghamiBridge.
    private var anghamiPollTask: Task<Void, Never>?
    private var anghamiSnapshot: AnghamiSnapshot?
    private var anghamiArtwork: Data?
    /// Exactly what macOS last reported, before anything from Anghami is added.
    private var macState = PlaybackState(bundleIdentifier: "")
    private var macStoppedAt = Date.distantPast
    private var onePlayer = OnePlayerRule()
    private let otherSound = OtherSound()
    private var soundTask: Task<Void, Never>?

    // MARK: - Initialization
    init() throws {
        let resources = try NowPlayingResources.load()

        guard
            let bundle = CFBundleCreate(
                kCFAllocatorDefault,
                NSURL(fileURLWithPath: "/System/Library/PrivateFrameworks/MediaRemote.framework")),
            let MRMediaRemoteSendCommandPointer = CFBundleGetFunctionPointerForName(
                bundle, "MRMediaRemoteSendCommand" as CFString),
            let MRMediaRemoteSetElapsedTimePointer = CFBundleGetFunctionPointerForName(
                bundle, "MRMediaRemoteSetElapsedTime" as CFString),
            let MRMediaRemoteSetShuffleModePointer = CFBundleGetFunctionPointerForName(
                bundle, "MRMediaRemoteSetShuffleMode" as CFString),
            let MRMediaRemoteSetRepeatModePointer = CFBundleGetFunctionPointerForName(
                bundle, "MRMediaRemoteSetRepeatMode" as CFString)
        else {
            throw NowPlayingError.unavailable
        }

        mediaRemoteBundle = bundle
        MRMediaRemoteSendCommandFunction = unsafeBitCast(
            MRMediaRemoteSendCommandPointer, to: (@convention(c) (Int, AnyObject?) -> Void).self)
        MRMediaRemoteSetElapsedTimeFunction = unsafeBitCast(
            MRMediaRemoteSetElapsedTimePointer, to: (@convention(c) (Double) -> Void).self)
        MRMediaRemoteSetShuffleModeFunction = unsafeBitCast(
            MRMediaRemoteSetShuffleModePointer, to: (@convention(c) (Int) -> Void).self)
        MRMediaRemoteSetRepeatModeFunction = unsafeBitCast(
            MRMediaRemoteSetRepeatModePointer, to: (@convention(c) (Int) -> Void).self)
        adapterScriptURL = resources.adapterScriptURL
        adapterFrameworkPath = resources.adapterFrameworkPath

        let runtimeFailureChannel = AsyncStream.makeStream(of: Void.self)
        runtimeFailures = runtimeFailureChannel.stream
        runtimeFailureContinuation = runtimeFailureChannel.continuation

        AnghamiBridge.shared.isAnghamiPlaying = { [weak self] in
            guard let self else { return false }
            return self.playbackState.bundleIdentifier == AnghamiBridge.bundleID && self.playbackState.isPlaying
        }
        if Defaults[.anghamiPlayer] { AnghamiBridge.shared.startLaunchWatcher() }
    }

    deinit {
        if let streamSession {
            Task { @MainActor in
                streamSession.stop()
            }
        }
        anghamiPollTask?.cancel()
        runtimeFailureContinuation.finish()
    }

    // MARK: - Protocol Implementation
    private var isAnghami: Bool { playbackState.bundleIdentifier == AnghamiBridge.bundleID }

    func play() async {
        if isAnghami, await AnghamiBridge.shared.setPlaying(true) { return }
        MRMediaRemoteSendCommandFunction(0, nil)
    }

    func pause() async {
        if isAnghami, await AnghamiBridge.shared.setPlaying(false) { return }
        MRMediaRemoteSendCommandFunction(1, nil)
    }

    func togglePlay() async {
        if isAnghami, await AnghamiBridge.shared.setPlaying(nil) { return }
        MRMediaRemoteSendCommandFunction(2, nil)
    }

    func nextTrack() async {
        if isAnghami, await AnghamiBridge.shared.press(".play-prev-next .icon.next") { return }
        MRMediaRemoteSendCommandFunction(4, nil)
    }

    func previousTrack() async {
        if isAnghami, await AnghamiBridge.shared.press(".play-prev-next .icon.prev") { return }
        MRMediaRemoteSendCommandFunction(5, nil)
    }

    func seek(to time: Double) async {
        if playbackState.bundleIdentifier == AnghamiBridge.bundleID,
           await AnghamiBridge.shared.seek(to: time) {
            var updated = playbackState
            updated.currentTime = time
            updated.lastUpdated = Date()
            playbackState = updated
            return
        }
        MRMediaRemoteSetElapsedTimeFunction(time)
    }

    func isActive() -> Bool {
        return true
    }

    func toggleShuffle() async {
        // MRMediaRemoteSendCommandFunction(6, nil)
        MRMediaRemoteSetShuffleModeFunction(playbackState.isShuffled ? 1 : 3)
        playbackState.isShuffled.toggle()
    }

    func toggleRepeat() async {
        // MRMediaRemoteSendCommandFunction(7, nil)
        let newRepeatMode = (playbackState.repeatMode == .off) ? 3 : (playbackState.repeatMode.rawValue - 1)
        playbackState.repeatMode = RepeatMode(rawValue: newRepeatMode) ?? .off
        MRMediaRemoteSetRepeatModeFunction(newRepeatMode)
    }

    func setVolume(_ level: Double) async {
        // MediaRemote framework doesn't provide direct volume control for the active audio session
        // As a workaround, try to control the currently active music app directly
        let clampedLevel = max(0.0, min(1.0, level))
        let volumePercentage = Int(clampedLevel * 100)

        let bundleID = playbackState.bundleIdentifier
        if !bundleID.isEmpty {
            if bundleID == MediaAppBundleID.appleMusic {
                let runningApps = NSRunningApplication.runningApplications(withBundleIdentifier: MediaAppBundleID.appleMusic)
                if !runningApps.isEmpty {
                    let script = "tell application \"Music\" to set sound volume to \(volumePercentage)"
                    try? await AppleScriptHelper.executeVoid(script)
                }
            } else if bundleID == MediaAppBundleID.spotify {
                let runningApps = NSRunningApplication.runningApplications(withBundleIdentifier: MediaAppBundleID.spotify)
                if !runningApps.isEmpty {
                    let script = "tell application \"Spotify\" to set sound volume to \(volumePercentage)"
                    try? await AppleScriptHelper.executeVoid(script)
                }
            }
        }

        playbackState.volume = clampedLevel
    }

    // MARK: - Runtime Stream Lifecycle
    func startRuntimeStream() {
        guard streamSession == nil else { return }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        process.arguments = [adapterScriptURL.path, adapterFrameworkPath, "stream"]

        let session = NowPlayingStreamSession(
            process: process,
            onUpdate: { [weak self] update in
                await self?.handleAdapterUpdate(update)
            },
            onFailure: { [weak self] in
                guard let self else { return }
                self.streamSession = nil
                self.runtimeFailureContinuation.yield()
            }
        )
        streamSession = session
        session.start()
        startAnghamiPolling()
    }

    func stopRuntimeStream() {
        let session = streamSession
        streamSession = nil
        session?.stop()
        anghamiPollTask?.cancel()
        anghamiPollTask = nil
        soundTask?.cancel()
        soundTask = nil
        otherSound.stop()
    }

    // MARK: - Update Methods
    private func handleAdapterUpdate(_ update: NowPlayingUpdate) async {
        let payload = update.payload
        let diff = update.diff ?? false
        // While Anghami is shown, its cover and times must not leak into the next app's state.
        let base = isAnghami ? macState : playbackState

        var newPlaybackState = PlaybackState(bundleIdentifier: base.bundleIdentifier)
        let resolvedBundleIdentifier = (
            payload.parentApplicationBundleIdentifier ??
            payload.bundleIdentifier ??
            (diff ? base.bundleIdentifier : "")
        )
        let captureBundleFallbackIdentifiers: [String]
        if diff {
            captureBundleFallbackIdentifiers =
                resolvedBundleIdentifier != base.bundleIdentifier
                ? [resolvedBundleIdentifier]
                : base.effectiveAudioCaptureBundleIdentifiers
        } else {
            captureBundleFallbackIdentifiers = [resolvedBundleIdentifier]
        }
        let captureBundleIdentifiers = Self.audioCaptureBundleIdentifiers(
            sourceBundleIdentifier: payload.bundleIdentifier,
            fallbackBundleIdentifiers: captureBundleFallbackIdentifiers
        )

        newPlaybackState.title = payload.title ?? (diff ? base.title : "")
        newPlaybackState.artist = payload.artist ?? (diff ? base.artist : "")
        newPlaybackState.album = payload.album ?? (diff ? base.album : "")
        newPlaybackState.duration = payload.duration ?? (diff ? base.duration : 0)

        if let elapsedTime = payload.elapsedTime {
            newPlaybackState.currentTime = elapsedTime
        } else if diff {
            if payload.playing == false {
                let timeSinceLastUpdate = Date().timeIntervalSince(base.lastUpdated)
                newPlaybackState.currentTime = base.currentTime + (base.playbackRate * timeSinceLastUpdate)
            } else {
                newPlaybackState.currentTime = base.currentTime
            }
        } else {
            newPlaybackState.currentTime = 0
        }

        if let shuffleMode = payload.shuffleMode {
            newPlaybackState.isShuffled = shuffleMode != 1
        } else if !diff {
            newPlaybackState.isShuffled = false
        } else {
            newPlaybackState.isShuffled = base.isShuffled
        }
        if let repeatModeValue = payload.repeatMode {
            newPlaybackState.repeatMode = RepeatMode(rawValue: repeatModeValue) ?? .off
        } else if !diff {
            newPlaybackState.repeatMode = .off
        } else {
            newPlaybackState.repeatMode = base.repeatMode
        }

        if let artworkDataString = payload.artworkData {
            newPlaybackState.artwork = Data(
                base64Encoded: artworkDataString.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        } else if !diff {
            newPlaybackState.artwork = nil
        } else {
            newPlaybackState.artwork = base.artwork
        }

        if let dateString = payload.timestamp,
           let date = ISO8601DateFormatter().date(from: dateString) {
            newPlaybackState.lastUpdated = date
        } else if !diff {
            newPlaybackState.lastUpdated = Date()
        } else {
            newPlaybackState.lastUpdated = base.lastUpdated
        }

        newPlaybackState.playbackRate = payload.playbackRate ?? (diff ? base.playbackRate : 1.0)
        newPlaybackState.isPlaying = payload.playing ?? (diff ? base.isPlaying : false)
        newPlaybackState.bundleIdentifier = resolvedBundleIdentifier
        newPlaybackState.audioCaptureBundleIdentifiers = captureBundleIdentifiers

        newPlaybackState.volume = payload.volume ?? (diff ? base.volume : 0.5)

        if !newPlaybackState.isPlaying, macState.isPlaying { macStoppedAt = Date() }
        macState = newPlaybackState
        updateShownPlayer(macChanged: true)
    }

    // MARK: - Anghami

    /// macOS names the app that started playing last, and stays with it even after it's paused.
    /// So Anghami is also shown when it's playing and that other app has stopped.
    static func showsAnghami(macBundle: String, macPlaying: Bool, macStoppedFor: TimeInterval, anghamiPlaying: Bool?) -> Bool {
        guard let anghamiPlaying else { return macBundle == AnghamiBridge.bundleID }
        if macBundle == AnghamiBridge.bundleID || macBundle.isEmpty { return true }
        // A video that stops for a moment to load isn't a reason to switch.
        return anghamiPlaying && !macPlaying && macStoppedFor > 2
    }

    private func updateShownPlayer(macChanged: Bool) {
        let anghami = Self.showsAnghami(macBundle: macState.bundleIdentifier, macPlaying: macState.isPlaying,
                                        macStoppedFor: Date().timeIntervalSince(macStoppedAt),
                                        anghamiPlaying: anghamiSnapshot.map { $0.isPlaying ?? false })
        if anghami {
            var state = macState.bundleIdentifier == AnghamiBridge.bundleID
                ? macState : PlaybackState(bundleIdentifier: AnghamiBridge.bundleID)
            state.volume = playbackState.volume
            applyAnghamiOverlay(to: &state)
            playbackState = state
        } else if macChanged || isAnghami {
            playbackState = macState
        }
    }

    private func startAnghamiPolling() {
        guard anghamiPollTask == nil else { return }
        soundTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                await self?.checkOtherSound()
                let busy = self?.anghamiSnapshot?.isPlaying == true || self?.onePlayer.pausedByUs == true
                try? await Task.sleep(for: .milliseconds(busy ? 200 : 1000))
            }
        }
        anghamiPollTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                await self?.pollAnghami()
                try? await Task.sleep(for: .seconds(self?.needsQuickPolling == true ? 1 : 2))
            }
        }
    }

    private var needsQuickPolling: Bool { isAnghami || anghamiSnapshot?.isPlaying == true || onePlayer.pausedByUs }

    private func pollAnghami() async {
        let isRunning = Defaults[.anghamiPlayer] && !NSRunningApplication.runningApplications(withBundleIdentifier: AnghamiBridge.bundleID).isEmpty
        let snapshot = isRunning ? await AnghamiBridge.shared.snapshot() : nil
        // Only fetch the cover of what is actually shown or playing.
        if let snapshot, isAnghami || snapshot.isPlaying == true, let url = snapshot.artworkURL {
            anghamiArtwork = await AnghamiBridge.shared.artwork(for: url)
        }
        guard !Task.isCancelled else { return }
        anghamiSnapshot = snapshot
        updateShownPlayer(macChanged: false)
    }

    /// Runs on its own, faster than the rest, so pausing and carrying on feel immediate.
    private func checkOtherSound() async {
        guard Defaults[.anghamiPlayer], Defaults[.onePlayerAtATime] else {
            onePlayer = OnePlayerRule()
            otherSound.stop()
            return
        }
        // Any app that can be heard counts, calls and voice notes too. Muted ones don't.
        let sound = otherSound.reading(measuring: anghamiSnapshot?.isPlaying == true || onePlayer.pausedByUs)
        let otherPaused = !sound.anySource || (macState.bundleIdentifier != AnghamiBridge.bundleID && !macState.isPlaying)
        switch onePlayer.step(heardFor: sound.heardFor, quietFor: sound.quietFor, otherPaused: otherPaused,
                              anghamiPlaying: anghamiSnapshot.map { $0.isPlaying ?? false }, now: Date()) {
        case .pauseAnghami:
            // Noted at once, the next full look at Anghami is up to a second away.
            anghamiSnapshot?.isPlaying = false
            _ = await AnghamiBridge.shared.setPlaying(false)
        case .resumeAnghami:
            anghamiSnapshot?.isPlaying = true
            _ = await AnghamiBridge.shared.setPlaying(true)
        case nil: break
        }
    }

    /// Fills in what Anghami doesn't tell macOS. Only touches fields the page actually reported.
    private func applyAnghamiOverlay(to state: inout PlaybackState) {
        guard let snap = anghamiSnapshot else { return }
        if let title = snap.title { state.title = title }
        if let artist = snap.artist { state.artist = artist }
        if let album = snap.album { state.album = album }
        if let isPlaying = snap.isPlaying { state.isPlaying = isPlaying }
        if let duration = snap.duration, duration > 0 { state.duration = duration }
        if let current = snap.currentTime {
            state.currentTime = current
            state.lastUpdated = snap.takenAt
        }
        state.playbackRate = state.isPlaying ? 1 : 0
        if let artwork = anghamiArtwork { state.artwork = artwork }
    }

    private func fetchFavoriteStateIfSupported() async {
        guard playbackState.bundleIdentifier == MediaAppBundleID.appleMusic else { return }

        let runningApps = NSRunningApplication.runningApplications(withBundleIdentifier: MediaAppBundleID.appleMusic)
        guard !runningApps.isEmpty else { return }

        let script = """
        tell application "Music"
            try
                return favorited of current track
            on error
                return false
            end try
        end tell
        """
        if let result = try? await AppleScriptHelper.execute(script) {
            var updated = playbackState
            updated.isFavorite = result.booleanValue
            playbackState = updated
        }
    }
}

private extension NowPlayingController {
    static func audioCaptureBundleIdentifiers(
        sourceBundleIdentifier: String?,
        fallbackBundleIdentifiers: [String]
    ) -> [String] {
        let preferred = sourceBundleIdentifier.map { [$0] } ?? fallbackBundleIdentifiers
        return preferred.normalizedBundleIdentifiers
    }
}
