//
//  Headphones.swift
//  Topnook
//
//  Adapted from Veylit (github.com/code-savan/veylit), MIT, Copyright (c) 2026
//  Veylit contributors. See LICENSE-Veylit.txt.
//
//  Shows the battery of AirPods and other headphones when they connect.
//

import AppKit
import CoreAudio
import CoreBluetooth
import Defaults
import IOBluetooth
import Observation
import SwiftUI

extension Defaults.Keys {
    static let showHeadphones = Key<Bool>("showHeadphones", default: true)
}

struct BTDevice: Identifiable, Equatable {
    enum Kind: Equatable { case airpods, airpodsPro, airpodsMax, beats, headphones, speaker, keyboard, mouse, trackpad, gamepad, other }
    let id: String
    var name: String
    var kind: Kind
    var connected: Bool
    var single: Int?
    var left: Int?
    var right: Int?
    var caseLevel: Int?

    var symbol: String {
        switch kind {
        case .airpods: return "airpods"
        case .airpodsPro: return "airpodspro"
        case .airpodsMax: return "airpodsmax"
        case .beats: return "beats.headphones"
        case .headphones: return "headphones"
        case .speaker: return "hifispeaker.fill"
        case .keyboard: return "keyboard"
        case .mouse: return "computermouse.fill"
        case .trackpad: return "rectangle.and.hand.point.up.left.fill"
        case .gamepad: return "gamecontroller.fill"
        case .other: return "dot.radiowaves.left.and.right"
        }
    }
    var isAudio: Bool { [.airpods, .airpodsPro, .airpodsMax, .beats, .headphones, .speaker].contains(kind) }
    var isEarbuds: Bool { [.airpods, .airpodsPro].contains(kind) }
    var hasBattery: Bool { single != nil || left != nil || right != nil || caseLevel != nil }
    /// The lowest reported level — the one that matters.
    var lowest: Int? { [single, left, right].compactMap { $0 }.min() }

    static func kind(name: String, major: BluetoothDeviceClassMajor, minor: BluetoothDeviceClassMinor) -> Kind {
        let n = name.lowercased()
        if n.contains("airpods max") { return .airpodsMax }
        if n.contains("airpods pro") { return .airpodsPro }
        if n.contains("airpods") { return .airpods }
        if n.contains("beats") || n.contains("powerbeats") { return .beats }
        if n.contains("keyboard") { return .keyboard }
        if n.contains("trackpad") { return .trackpad }
        if n.contains("mouse") { return .mouse }
        if n.contains("controller") || n.contains("dualsense") || n.contains("xbox") { return .gamepad }
        if major == UInt32(kBluetoothDeviceClassMajorAudio) {
            let headset: [UInt32] = [UInt32(kBluetoothDeviceClassMinorAudioHeadset), UInt32(kBluetoothDeviceClassMinorAudioHeadphones), UInt32(kBluetoothDeviceClassMinorAudioHandsFree)]
            return headset.contains(minor) ? .headphones : .speaker
        }
        if major == UInt32(kBluetoothDeviceClassMajorPeripheral) { return .mouse }
        return .other
    }
}

@MainActor @Observable
final class DevicesModel {
    static let shared = DevicesModel()
    var devices: [BTDevice] = []
    var lastConnected: BTDevice?
    /// Shown under the notch for a few seconds.
    var peek: BTDevice?
    @ObservationIgnored private var peekEnds = Date.distantPast

    var connected: [BTDevice] { devices.filter(\.connected) }
    var connectedAudio: BTDevice? { connected.first(where: \.isAudio) }

    func show(_ device: BTDevice, for seconds: TimeInterval) {
        peek = device
        peekEnds = Date().addingTimeInterval(seconds)
        EventAlerts.shared.tickNow()
    }

    func update(now: Date) { if peek != nil, now >= peekEnds { peek = nil } }
}

/// Tells putting headphones on from taking them off. macOS doesn't share whether AirPods are in
/// the ears, but the sound does move. While they are taken out it leaves, comes back for about
/// a second, and leaves again.
struct SoundArrival {
    static let mustStay: TimeInterval = 1.2
    static let settling: TimeInterval = 15

    private var isOn = false
    private var leftAt = Date.distantPast

    /// Returns true if this could be headphones going on. The sound still has to stay for a moment.
    mutating func moved(toHeadphones on: Bool, now: Date) -> Bool {
        defer { isOn = on }
        if isOn, !on { leftAt = now }
        return on && !isOn && now.timeIntervalSince(leftAt) > Self.settling
    }
}

/// Watches Bluetooth connections. IOBluetooth delivers connect/disconnect
/// events; battery levels are read on connect and once a minute while connected.
@MainActor
final class BluetoothEngine: NSObject, CBCentralManagerDelegate {
    static let shared = BluetoothEngine()
    private var connectNote: IOBluetoothUserNotification?
    private var disconnectNotes: [String: IOBluetoothUserNotification] = [:]
    private var timer: Timer?
    private var started = false
    private var central: CBCentralManager?

    /// IOBluetooth blocks the calling thread until the person answers the
    /// Bluetooth permission prompt — which would freeze the island. So check
    /// permission first and ask through CoreBluetooth, which never blocks.
    func start() {
        guard Defaults[.showHeadphones], !started else { return }
        switch CBManager.authorization {
        case .allowedAlways:
            begin()
        case .notDetermined:
            central = CBCentralManager(delegate: self, queue: nil, options: [CBCentralManagerOptionShowPowerAlertKey: false])
        default:
            break
        }
    }

    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        Task { @MainActor in
            let engine = BluetoothEngine.shared
            if CBManager.authorization == .allowedAlways { engine.begin() }
            engine.central = nil
        }
    }

    private func begin() {
        guard !started else { return }
        started = true
        _ = rule.moved(toHeadphones: Self.outputIsBluetooth(), now: .distantPast)
        watchSoundOutput()
        connectNote = IOBluetoothDevice.register(forConnectNotifications: self, selector: #selector(connected(_:device:)))
        refresh(announce: nil)
        let t = Timer(timeInterval: 60, repeats: true) { _ in MainActor.assumeIsolated { BluetoothEngine.shared.refresh(announce: nil) } }
        t.tolerance = 15
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    @objc private func connected(_ note: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        events += 1
        let address = device.addressString ?? UUID().uuidString
        if disconnectNotes[address] == nil {
            disconnectNotes[address] = device.register(forDisconnectNotification: self, selector: #selector(disconnected(_:device:)))
        }
        // Battery values arrive a moment after the link comes up.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { BluetoothEngine.shared.refresh(announce: address) }
    }

    @objc private func disconnected(_ note: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        let address = device.addressString ?? ""
        disconnectNotes[address]?.unregister(); disconnectNotes[address] = nil
        refresh(announce: nil)
    }

    private static func level(_ device: IOBluetoothDevice, _ key: String) -> Int? {
        guard device.responds(to: NSSelectorFromString(key)), let n = device.value(forKey: key) as? NSNumber else { return nil }
        let v = n.intValue
        return (1...100).contains(v) ? v : nil
    }

    private var lastAnnounced = Date.distantPast

    /// Connecting and the sound moving over often come together. One card is enough.
    private func announce(_ device: BTDevice) {
        guard Date().timeIntervalSince(lastAnnounced) > 20 else { return }
        lastAnnounced = Date()
        LivingLight.shared.moment(warm: false)
        DevicesModel.shared.show(device, for: 5)
    }

    /// AirPods can count as connected long before they're in your ears. The sound moving to them is the real moment.
    private func watchSoundOutput() {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main) { _, _ in
            MainActor.assumeIsolated { BluetoothEngine.shared.soundMoved() }
        }
    }

    private var rule = SoundArrival()
    private var arrival: Task<Void, Never>?

    private func soundMoved() {
        let onHeadphones = Self.outputIsBluetooth()
        let mayBeArrival = rule.moved(toHeadphones: onHeadphones, now: Date())
        arrival?.cancel()
        if !onHeadphones, DevicesModel.shared.peek != nil {
            DevicesModel.shared.peek = nil
            EventAlerts.shared.tickNow()
        }
        guard Defaults[.showHeadphones], mayBeArrival else { return }
        arrival = Task { [weak self] in
            try? await Task.sleep(for: .seconds(SoundArrival.mustStay))
            guard let self, !Task.isCancelled, Self.outputIsBluetooth() else { return }
            self.refresh(announce: nil)
            if let device = DevicesModel.shared.connectedAudio { self.announce(device) }
        }
    }

    private static func outputIsBluetooth() -> Bool {
        func read(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32? {
            var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            var value: UInt32 = 0, size = UInt32(4)
            return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr ? value : nil
        }
        guard let device = read(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice),
              let kind = read(device, kAudioDevicePropertyTransportType) else { return false }
        return kind == kAudioDeviceTransportTypeBluetooth || kind == kAudioDeviceTransportTypeBluetoothLE
    }

    /// For troubleshooting: what the app can see, without names or addresses.
    func report() -> String {
        let access = switch CBManager.authorization {
        case .allowedAlways: "allowed"
        case .denied: "denied"
        case .restricted: "restricted"
        case .notDetermined: "not asked or not answered"
        @unknown default: "unknown"
        }
        let keys = ["batteryPercentSingle", "batteryPercentCombined", "batteryPercentLeft", "batteryPercentRight", "batteryPercentCase"]
        let paired = started ? (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? [] : []
        let lines = paired.map { device in
            let raw = keys.map { key in
                "\(key)=\(device.responds(to: NSSelectorFromString(key)) ? "\(device.value(forKey: key) ?? "nil")" : "missing")"
            }
            return "connected=\(device.isConnected()) class=\(device.deviceClassMajor)/\(device.deviceClassMinor) " + raw.joined(separator: " ")
        }
        return (["access: \(access)", "started: \(started)", "listening: \(connectNote != nil)", "paired: \(paired.count)", "events: \(events)", "hidden for privacy: \(NotchPrivacy.shared.isHidden)", "card showing: \(DevicesModel.shared.peek != nil)"] + lines).joined(separator: "\n")
    }
    private var events = 0

    func refresh(announce address: String?) {
        let paired = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? []
        let list: [BTDevice] = paired.compactMap { d in
            guard let name = d.name, let id = d.addressString else { return nil }
            if d.isConnected(), disconnectNotes[id] == nil {
                disconnectNotes[id] = d.register(forDisconnectNotification: self, selector: #selector(disconnected(_:device:)))
            }
            return BTDevice(id: id, name: name, kind: BTDevice.kind(name: name, major: d.deviceClassMajor, minor: d.deviceClassMinor),
                            connected: d.isConnected(),
                            single: Self.level(d, "batteryPercentSingle") ?? Self.level(d, "batteryPercentCombined"),
                            left: Self.level(d, "batteryPercentLeft"), right: Self.level(d, "batteryPercentRight"),
                            caseLevel: Self.level(d, "batteryPercentCase"))
        }.sorted { ($0.connected ? 0 : 1, $0.name) < ($1.connected ? 0 : 1, $1.name) }
        let model = DevicesModel.shared
        if model.devices != list { model.devices = list }
        if let address, let device = list.first(where: { $0.id == address && $0.connected }) {
            model.lastConnected = device
            // Speakers and plain headphones have no in-ear moment, so for them connecting is it.
            if device.isAudio, !device.isEarbuds { announce(device) }
        }
    }
}

// MARK: - Views

struct BatteryRing: View {
    let level: Int?
    let symbol: String
    let label: String

    private var tint: Color {
        guard let level else { return .gray }
        return level <= 20 ? Color(red: 1, green: 0.35, blue: 0.3) : level <= 40 ? NotchTint.orange : NotchTint.green
    }

    var body: some View {
        VStack(spacing: 4) {
            ZStack {
                Circle().inset(by: 2).stroke(.white.opacity(0.18), lineWidth: 3.5)
                if let level {
                    Circle().inset(by: 2).trim(from: 0, to: CGFloat(level) / 100)
                        .stroke(tint, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                Image(systemName: symbol).font(.system(size: 14, weight: .medium)).foregroundStyle(.white)
            }
            .frame(width: 40, height: 40)
            Text(level.map { "\($0)%" } ?? "–")
                .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(.white.opacity(0.85))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label) \(level.map { "\($0) percent" } ?? "unknown")")
    }
}

struct HeadphonesCard: View {
    let device: BTDevice

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: device.symbol).font(.system(size: 24, weight: .medium)).foregroundStyle(.white).frame(width: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(device.name).font(.system(size: 14, weight: .semibold, design: .rounded)).foregroundStyle(.white).lineLimit(1)
                Text("Connected").font(.system(size: 12, weight: .medium, design: .rounded)).foregroundStyle(.white.opacity(0.8))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if device.left != nil || device.right != nil {
                BatteryRing(level: device.left, symbol: "airpod.left", label: "Left")
                BatteryRing(level: device.right, symbol: "airpod.right", label: "Right")
                if device.caseLevel != nil { BatteryRing(level: device.caseLevel, symbol: "airpods.chargingcase.fill", label: "Case") }
            } else if device.single != nil {
                BatteryRing(level: device.single, symbol: "headphones", label: "Battery")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(width: 380)
        .pinGlass(cornerRadius: 24)
    }
}
