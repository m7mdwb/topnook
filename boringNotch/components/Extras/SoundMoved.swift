//
//  SoundMoved.swift
//  Topnook
//
//  Says so when the iPhone takes the AirPods while something plays here: music, a
//  voice note, a video. Then one of two things happens. The iPhone gives them back at
//  once, and the Mac keeps playing into a closed channel. Or it keeps them, and macOS
//  moves the sound to the Mac's speakers, which may be muted. "Play here" fixes both.
//

import AppKit
import CoreAudio
import Defaults
import SwiftUI

extension Defaults.Keys {
    static let showSoundMoved = Key<Bool>("showSoundMoved", default: true)
}

struct SoundMovedRule {
    /// The two devices can pass the AirPods back and forth. One message covers it.
    static let pause: TimeInterval = 30

    private var isOurs: Bool?
    private var lastTold = Date.distantPast

    /// Another output, or the same one again. Only a change on the same device counts as moving.
    mutating func watching(ours: Bool?) { isOurs = ours }

    /// Returns true if it's worth telling.
    mutating func changed(ours: Bool?, playing: Bool, now: Date) -> Bool {
        let was = isOurs
        isOurs = ours
        guard was == true, ours == false, playing, now.timeIntervalSince(lastTold) > Self.pause else { return false }
        lastTold = now
        return true
    }
}

@MainActor
final class SoundMoved: ObservableObject {
    static let shared = SoundMoved()

    @Published private(set) var isShowing = false
    @Published private(set) var isBringingBack = false
    @Published private(set) var name = "AirPods"

    private var ends = Date.distantPast
    private var rule = SoundMovedRule()
    private var device = AudioObjectID(kAudioObjectUnknown)
    private var listener: AudioObjectPropertyListenerBlock?
    /// The headphones that were taken. macOS may have moved to the speakers since.
    private var taken: AudioObjectID?
    private var musicWasPlaying = false
    private var lastSound = Date.distantPast
    private var started = false

    func start() {
        guard !started else { return }
        started = true
        var address = Output.address(kAudioHardwarePropertyDefaultOutputDevice)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main) { _, _ in
            MainActor.assumeIsolated { SoundMoved.shared.watchOutput() }
        }
        watchOutput()
    }

    private func watchOutput() {
        var address = Output.address(Output.isOurs)
        if let listener { AudioObjectRemovePropertyListenerBlock(device, &address, .main, listener) }
        listener = nil
        device = Output.current
        rule.watching(ours: Output.ours(device))
        guard AudioObjectHasProperty(device, &address) else { return }
        let block: AudioObjectPropertyListenerBlock = { _, _ in MainActor.assumeIsolated { SoundMoved.shared.ownerChanged() } }
        if AudioObjectAddPropertyListenerBlock(device, &address, .main, block) == noErr { listener = block }
    }

    private func ownerChanged() {
        let now = Date(), ours = Output.ours(device)
        // Voice notes and calls aren't music to macOS, so any app with sound open counts.
        // It may already have been stopped by the time this arrives.
        let music = MusicManager.shared.isPlaying
        let sounding = music || OtherSound.isAnythingPlaying || now.timeIntervalSince(lastSound) < 3
        let tell = rule.changed(ours: ours, playing: sounding, now: now)
        NSLog("SoundMoved: ours=%@ sounding=%@ music=%@ telling=%@", ours.map { "\($0)" } ?? "unknown", "\(sounding)", "\(music)", "\(tell)")
        guard tell, Defaults[.showSoundMoved], !isBringingBack else { return }
        taken = device
        musicWasPlaying = music
        show()
    }

    func show() {
        let full = Output.name(Output.current)
        name = full.isEmpty || full.localizedCaseInsensitiveContains("airpods") ? "AirPods" : full
        ends = Date().addingTimeInterval(20)
        isShowing = true
        EventAlerts.shared.tickNow()
    }

    func hide() {
        isShowing = false
        EventAlerts.shared.tickNow()
    }

    func update(now: Date) {
        if isShowing, !isBringingBack, now >= ends { isShowing = false }
        if device != kAudioObjectUnknown, Output.ours(device) == true, OtherSound.isAnythingPlaying { lastSound = now }
    }

    /// Pausing alone keeps the closed channel. Moving the output away and back opens a new one.
    /// Music is paused meanwhile. A voice note can't be, so the speakers are muted for that moment.
    func bringBack() {
        guard !isBringingBack else { return }
        isBringingBack = true
        Task {
            let headphones = taken.flatMap { Output.isBluetooth($0) ? $0 : nil } ?? Output.current
            let music = musicWasPlaying || MusicManager.shared.isPlaying
            taken = nil
            musicWasPlaying = false
            if music {
                MusicManager.shared.pause()
                try? await Task.sleep(for: .milliseconds(400))
            }
            if Output.isBluetooth(headphones) {
                if Output.current == headphones, let speakers = Output.builtIn {
                    let wasMuted = Output.isMuted(speakers)
                    Output.setMuted(speakers, true)
                    if Output.select(speakers) { try? await Task.sleep(for: .milliseconds(600)) }
                    if !wasMuted { Output.setMuted(speakers, false) }
                }
                if Output.ours(headphones) == false { Output.claim(headphones) }
                if !Output.select(headphones) { NSLog("SoundMoved: could not go back to the headphones") }
                try? await Task.sleep(for: .milliseconds(300))
                NSLog("SoundMoved: brought back, on headphones=%@ ours=%@", "\(Output.current == headphones)", "\(Output.ours(headphones) == true)")
            }
            // Only what was playing before. Starting a song over a voice note would be worse.
            if music { MusicManager.shared.play() }
            isBringingBack = false
            hide()
        }
    }
}

/// The few things needed from the Mac's sound system.
private enum Output {
    /// 'boac': whether headphones shared with an iPhone belong to this Mac right now.
    /// Apple doesn't document it. Siri's own process watches the same one.
    static let isOurs: AudioObjectPropertySelector = 0x626f_6163

    static func address(_ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    static func read(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32? {
        var address = address(selector), value: UInt32 = 0, size = UInt32(4)
        guard AudioObjectHasProperty(object, &address) else { return nil }
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr ? value : nil
    }

    static var current: AudioObjectID {
        read(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice) ?? AudioObjectID(kAudioObjectUnknown)
    }

    static func ours(_ device: AudioObjectID) -> Bool? { read(device, isOurs).map { $0 != 0 } }

    static func claim(_ device: AudioObjectID) {
        var address = address(isOurs), value: UInt32 = 1
        AudioObjectSetPropertyData(device, &address, 0, nil, 4, &value)
    }

    private static let muted = address(kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput)

    static func isMuted(_ device: AudioObjectID) -> Bool {
        var address = muted, value: UInt32 = 0, size = UInt32(4)
        return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr && value != 0
    }

    static func setMuted(_ device: AudioObjectID, _ on: Bool) {
        var address = muted, value: UInt32 = on ? 1 : 0
        AudioObjectSetPropertyData(device, &address, 0, nil, 4, &value)
    }

    static func isBluetooth(_ device: AudioObjectID) -> Bool {
        let kind = read(device, kAudioDevicePropertyTransportType)
        return kind == kAudioDeviceTransportTypeBluetooth || kind == kAudioDeviceTransportTypeBluetoothLE
    }

    static func select(_ device: AudioObjectID) -> Bool {
        var address = address(kAudioHardwarePropertyDefaultOutputDevice), value = device
        return AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, 4, &value) == noErr
    }

    /// The Mac's own speakers.
    static var builtIn: AudioObjectID? {
        var address = address(kAudioHardwarePropertyDevices), size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return nil }
        var all = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &all) == noErr else { return nil }
        return all.first { device in
            var streams = self.address(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeOutput), size: UInt32 = 0
            return read(device, kAudioDevicePropertyTransportType) == kAudioDeviceTransportTypeBuiltIn
                && AudioObjectGetPropertyDataSize(device, &streams, 0, nil, &size) == noErr && size > 0
        }
    }

    static func name(_ device: AudioObjectID) -> String {
        var address = address(kAudioObjectPropertyName), size = UInt32(MemoryLayout<CFString?>.size)
        var value: Unmanaged<CFString>?
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr else { return "" }
        return value?.takeRetainedValue() as String? ?? ""
    }
}

struct SoundMovedCard: View {
    @ObservedObject private var moved = SoundMoved.shared

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "iphone.gen3")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(Circle().fill(.white.opacity(0.18)))
            VStack(alignment: .leading, spacing: 2) {
                Text("\(moved.name) moved to your iPhone")
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text("You may not hear this Mac")
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.8))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button { moved.bringBack() } label: {
                Text(moved.isBringingBack ? "One moment" : "Play here")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(.black)
                    .fixedSize()
                    .padding(.horizontal, 12)
                    .frame(height: 28)
                    .background(Capsule().fill(.white))
                    .contentShape(Capsule())
            }
            .buttonStyle(NotchPress())
            .disabled(moved.isBringingBack)
            Button { moved.hide() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white.opacity(0.8))
                    .frame(width: 24, height: 24)
                    .contentShape(Circle())
            }
            .buttonStyle(NotchPress())
            .help("Dismiss")
            .accessibilityLabel("Dismiss")
        }
        .padding(.leading, 12)
        .padding(.trailing, 8)
        .padding(.vertical, 11)
        .frame(width: 410)
        .pinGlass(cornerRadius: 22)
    }
}
