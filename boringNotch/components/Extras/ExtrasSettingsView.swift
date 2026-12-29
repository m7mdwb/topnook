//
//  ExtrasSettingsView.swift
//  Topnook
//

import Defaults
import SwiftUI

extension Defaults.Keys {
    static let claudeStatus = Key<Bool>("claudeStatus", default: true)
    /// Restarts Anghami with a local control port, so it stays off until someone wants it.
    static let anghamiPlayer = Key<Bool>("anghamiPlayer", default: false)
    static let onePlayerAtATime = Key<Bool>("onePlayerAtATime", default: true)
    static let focusSound = Key<Bool>("focusSound", default: true)
    /// 0 keeps screenshots for good.
    static let screenshotDays = Key<Int>("screenshotDays", default: 7)
    /// 0 never shows the next meeting early.
    static let nextMeetingMinutes = Key<Int>("nextMeetingMinutes", default: 60)
}

struct ExtrasSettingsView: View {
    @Default(.screenshotDays) private var screenshotDays
    @Default(.clipHours) private var clipHours
    @Default(.anghamiPlayer) private var anghamiPlayer

    var body: some View {
        Form {
            Section {
                Defaults.Toggle("Glass when the notch is open", key: .notchGlass)
            } header: {
                Text("Look")
            } footer: {
                Text("Off brings back plain black. Restart the notch after changing it.")
            }
            Section {
                Defaults.Toggle("Pin screenshots I copy", key: .autoPinScreenshots)
                Picker("Delete screenshots after", selection: $screenshotDays) {
                    ForEach([1, 3, 7, 14, 30], id: \.self) { Text($0 == 1 ? "1 day" : "\($0) days").tag($0) }
                    Text("Never").tag(0)
                }
            } header: {
                Text("Screenshots")
            } footer: {
                Text("Right-click a screenshot and choose Keep to hold on to it. Notes and screenshots open on your screen are never deleted.")
            }
            Section {
                Defaults.Toggle("Remember what I copy", key: .clipHistory)
                Picker("Keep it for", selection: $clipHours) {
                    Text("1 day").tag(24)
                    Text("7 days").tag(168)
                }
                Button("Delete everything that isn't pinned") { ClipboardModel.shared.clear() }
            } header: {
                Text("Clipboard")
            } footer: {
                Text("Control-Option-V opens it. Password managers are never recorded. Screenshots go to the Pins tab instead.")
            }
            BackupSettingsSection()
            Section {
                Defaults.Toggle("Hide private things while I share my screen", key: .hideWhileSharing)
                Defaults.Toggle("Also while the camera is on", key: .hideWithCamera)
            } header: {
                Text("Privacy")
            } footer: {
                Text("Hides notes, screenshots, events and alerts. Sharing from a browser may not be noticed: press Control-Option-H to hide or show everything yourself.")
            }
            Section("Headphones") {
                Defaults.Toggle("Show the battery when headphones connect", key: .showHeadphones)
                    .onChange(of: Defaults[.showHeadphones]) { BluetoothEngine.shared.start() }
                Button("Show the card now") {
                    if let device = DevicesModel.shared.connectedAudio { DevicesModel.shared.show(device, for: 5) }
                }
                Defaults.Toggle("Tell me when AirPods move to my iPhone", key: .showSoundMoved)
                Button("Show that message now") { SoundMoved.shared.show() }
            }
            Section {
                Defaults.Toggle("Show what Claude Code is doing", key: .claudeStatus)
            } header: {
                Text("Claude Code")
            } footer: {
                Text("Working and done show while you're in another app. If Claude needs you, it shows everywhere.")
            }
            Section {
                Defaults.Toggle("Show Anghami's cover, song time and controls", key: .anghamiPlayer)
                Defaults.Toggle("Pause Anghami when something else has sound", key: .onePlayerAtATime)
                    .disabled(!anghamiPlayer)
            } header: {
                Text("Anghami")
            } footer: {
                Text("Needs the older Anghami desktop app, version 2.4.0. Topnook closes and reopens Anghami once with a control port that only this Mac can reach, but any other app on this Mac could use that port too. Restart Topnook after changing this. Videos, calls and voice notes count. Muted ones don't. Anghami carries on a few seconds after the sound stops. This needs System Audio Recording in System Settings > Privacy & Security: the notch checks how loud other apps are, and keeps nothing.")
            }
            Section {
                Defaults.Toggle("Light when the charger goes in or out", key: .chargingLight)
                Defaults.Toggle("Glow for headphones and low battery", key: .momentLight)
                HStack {
                    Button("Show plugging in") { LivingLight.shared.play(.plugIn) }
                    Button("Show unplugging") { LivingLight.shared.play(.unplug) }
                    Button("Show the glow") { LivingLight.shared.play(.glow(warm: false)) }
                }
            } header: {
                Text("Light")
            } footer: {
                Text("From Veylit, an open-source notch app (MIT licence).")
            }
            Section("Focus timer") {
                Defaults.Toggle("Play a sound when time is up", key: .focusSound)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Extras")
    }
}
