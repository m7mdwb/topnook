//
//  OtherSound.swift
//  Topnook
//
//  Tells whether any app other than Anghami can really be heard. A muted video
//  still counts as "playing" for macOS, so the loudness itself is measured.
//  Only the loudest value of each moment is looked at. Nothing is kept or sent.
//

import Accelerate
import CoreAudio
import Foundation
import os

@MainActor
final class OtherSound {
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var deviceID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private var listeningTo: Set<AudioObjectID> = []
    private let queue = DispatchQueue(label: "notch.other-sound")
    private let heard = OSAllocatedUnfairLock(initialState: Heard())

    /// The latest stretch of sound.
    struct Heard {
        var began = Date.distantPast
        var last = Date.distantPast

        mutating func loud(at now: Date) {
            // Gaps between words don't end it, the silence after a ping does.
            if now.timeIntervalSince(last) > 0.5 { began = now }
            last = now
        }
    }

    struct Reading {
        var heardFor: TimeInterval = 0
        var quietFor: TimeInterval = .infinity
        var anySource = false
    }

    /// About -48 dB: quiet speech is above it, noise in a silent stream is below.
    nonisolated static let threshold: Float = 0.004

    private static let ignored = [
        "com.anghami.anghami", "io.github.m7mdwb.topnook", "systemsoundserverd",
        "com.apple.PowerChime", "com.apple.controlcenter", "com.apple.mediaremoted", "com.apple.audiomxd",
    ]

    /// Call a few times a second. Pass false when the answer isn't needed, so nothing is measured.
    func reading(measuring: Bool, now: Date = Date()) -> Reading {
        guard measuring, #available(macOS 14.2, *) else {
            stop()
            return Reading()
        }
        let sources = Self.appsSendingSound()
        if sources != listeningTo {
            stop()
            if !sources.isEmpty { start(sources) }
        }
        let latest = heard.withLock { $0 }
        return Reading(heardFor: latest.last.timeIntervalSince(latest.began), quietFor: now.timeIntervalSince(latest.last),
                       anySource: !sources.isEmpty)
    }

    func stop() {
        if let procID {
            AudioDeviceStop(deviceID, procID)
            AudioDeviceDestroyIOProcID(deviceID, procID)
        }
        procID = nil
        if deviceID != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(deviceID) }
        deviceID = AudioObjectID(kAudioObjectUnknown)
        if #available(macOS 14.2, *), tapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tapID) }
        tapID = AudioObjectID(kAudioObjectUnknown)
        listeningTo = []
    }

    @available(macOS 14.2, *)
    private func start(_ sources: Set<AudioObjectID>) {
        // Remembered even if this fails, so a refusal isn't retried every second.
        listeningTo = sources
        let tap = CATapDescription(monoMixdownOfProcesses: Array(sources))
        tap.muteBehavior = .unmuted
        tap.isPrivate = true
        guard AudioHardwareCreateProcessTap(tap, &tapID) == noErr else { return }

        let device: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Notch sound check",
            kAudioAggregateDeviceUIDKey: "topnook.sound.\(UUID().uuidString)",
            kAudioAggregateDeviceIsPrivateKey: 1,
            kAudioAggregateDeviceIsStackedKey: 0,
            kAudioAggregateDeviceTapAutoStartKey: 1,
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: tap.uuid.uuidString, kAudioSubTapDriftCompensationKey: 0]],
        ]
        guard AudioHardwareCreateAggregateDevice(device as CFDictionary, &deviceID) == noErr else { return }

        let heard = self.heard
        let status = AudioDeviceCreateIOProcIDWithBlock(&procID, deviceID, queue) { _, input, _, _, _ in
            if Self.peak(input) > Self.threshold { heard.withLock { $0.loud(at: Date()) } }
        }
        guard status == noErr, let procID else { return }
        AudioDeviceStart(deviceID, procID)
    }

    /// Taps always deliver 32-bit float samples.
    nonisolated static func peak(_ input: UnsafePointer<AudioBufferList>) -> Float {
        var loudest: Float = 0
        for buffer in UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input)) {
            guard let data = buffer.mData else { continue }
            var value: Float = 0
            vDSP_maxmgv(data.assumingMemoryBound(to: Float.self), 1, &value, vDSP_Length(Int(buffer.mDataByteSize) / 4))
            loudest = max(loudest, value)
        }
        return loudest
    }

    // MARK: - Which apps have sound open

    /// Any app with sound open, Anghami too, but not the short sounds macOS makes itself.
    static var isAnythingPlaying: Bool { !appsSendingSound(ignoring: ignored.filter { $0 != "com.anghami.anghami" }).isEmpty }

    private static func appsSendingSound(ignoring ignored: [String] = ignored) -> Set<AudioObjectID> {
        var address = property(kAudioHardwarePropertyProcessObjectList)
        let system = AudioObjectID(kAudioObjectSystemObject)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var all = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &all) == noErr else { return [] }
        return Set(all.filter { app in
            guard isSending(app) else { return false }
            let name = bundleID(app)
            return !ignored.contains { name.hasPrefix($0) }
        })
    }

    private static func isSending(_ app: AudioObjectID) -> Bool {
        var address = property(kAudioProcessPropertyIsRunningOutput), value: UInt32 = 0, size = UInt32(4)
        return AudioObjectGetPropertyData(app, &address, 0, nil, &size, &value) == noErr && value == 1
    }

    private static func bundleID(_ app: AudioObjectID) -> String {
        var address = property(kAudioProcessPropertyBundleID), size = UInt32(MemoryLayout<CFString?>.size)
        var value: Unmanaged<CFString>?
        guard AudioObjectGetPropertyData(app, &address, 0, nil, &size, &value) == noErr else { return "" }
        return value?.takeRetainedValue() as String? ?? ""
    }

    private static func property(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }
}
