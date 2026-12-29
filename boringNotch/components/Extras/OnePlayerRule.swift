//
//  OnePlayerRule.swift
//  Topnook
//
//  Pauses Anghami when something else can be heard, such as a video or a call,
//  and carries on when it stops. Also keeps the notch on the video: each new
//  Anghami song would otherwise make macOS switch to Anghami.
//

import Foundation

struct OnePlayerRule {
    enum Action { case pauseAnghami, resumeAnghami }

    /// Steady sound this long is more than a ping.
    static let soundNeeded: TimeInterval = 0.7
    /// Quiet this long ends it when the other player says it's paused...
    static let quietWhenPaused: TimeInterval = 0.5
    /// ...and this long when it's still running, since films and speech have silences.
    static let quietWhenPlaying: TimeInterval = 3

    private(set) var pausedByUs = false
    private var pausedAt = Date.distantPast
    /// Each stretch of sound gets one chance to pause the music. After that your own play button wins.
    private var isSounding = false
    private var lastStep: Date?

    /// - Parameters:
    ///   - heardFor: how long the latest sound has gone on without a real gap.
    ///   - quietFor: time since anything was heard.
    ///   - otherPaused: the other player reports it is paused, or no other app has sound open.
    ///   - anghamiPlaying: nil when Anghami can't be reached.
    mutating func step(heardFor: TimeInterval, quietFor: TimeInterval, otherPaused: Bool, anghamiPlaying: Bool?, now: Date) -> Action? {
        // A long gap means the Mac slept. Music must not start by itself when the lid opens.
        if let lastStep, now.timeIntervalSince(lastStep) > 30 { pausedByUs = false }
        lastStep = now
        guard let anghamiPlaying else {
            pausedByUs = false
            return nil
        }

        if quietFor < (otherPaused ? Self.quietWhenPaused : Self.quietWhenPlaying) {
            if pausedByUs, anghamiPlaying, now.timeIntervalSince(pausedAt) > 2 { pausedByUs = false }
            guard !isSounding, heardFor >= Self.soundNeeded else { return nil }
            isSounding = true
            guard anghamiPlaying else { return nil }
            pausedByUs = true
            pausedAt = now
            return .pauseAnghami
        }

        isSounding = false
        guard pausedByUs else { return nil }
        pausedByUs = false
        // After a very long video the music isn't expected any more.
        return !anghamiPlaying && now.timeIntervalSince(pausedAt) < 2 * 3600 ? .resumeAnghami : nil
    }
}
