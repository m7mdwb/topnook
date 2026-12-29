//
//  NotchPrivacy.swift
//  Topnook
//
//  Adapted from Veylit (github.com/code-savan/veylit), MIT, Copyright (c) 2026
//  Veylit contributors. See LICENSE-Veylit.txt.
//
//  While the screen is shared, recorded or mirrored to a projector, notes,
//  screenshots, events and alerts are hidden. They come back when it's over.
//

import AppKit
import CoreMediaIO
import Defaults
import SwiftUI

extension Defaults.Keys {
    static let hideWhileSharing = Key<Bool>("hideWhileSharing", default: true)
    static let hideWithCamera = Key<Bool>("hideWithCamera", default: false)
}

/// By hand always wins over automatic, until the sharing ends.
struct PrivacyRule {
    private(set) var isHidden = false
    private var byHand = false
    private var shownAnyway = false
    private var sharing = false
    private var streak = 0

    /// Two checks in a row have to agree, so taking a screenshot doesn't hide everything for a moment.
    mutating func check(sharing now: Bool) {
        streak = now == sharing ? 0 : streak + 1
        if streak >= 2 {
            sharing = now
            streak = 0
            if !sharing { shownAnyway = false }
        }
        isHidden = byHand || (sharing && !shownAnyway)
    }

    mutating func toggle() {
        if isHidden {
            byHand = false
            shownAnyway = sharing
        } else if sharing {
            shownAnyway = false
        } else {
            byHand = true
        }
        isHidden = byHand || (sharing && !shownAnyway)
    }
}

@MainActor
final class NotchPrivacy: ObservableObject {
    static let shared = NotchPrivacy()

    @Published private(set) var isHidden = false
    private var rule = PrivacyRule()
    private var task: Task<Void, Never>?
    private var watcherPresent: (@convention(c) () -> Bool)?

    /// Helper apps that only run while a meeting app is sharing the screen.
    private static let shareHelpers: Set<String> = ["us.zoom.CptHost", "us.zoom.caphost", "com.cisco.webexmeetingsapp.sharing", "com.microsoft.teams2.sharing"]

    func start() {
        guard task == nil else { return }
        if let skyLight = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight", RTLD_LAZY),
           let symbol = dlsym(skyLight, "SLSIsScreenWatcherPresent") {
            watcherPresent = unsafeBitCast(symbol, to: (@convention(c) () -> Bool).self)
        }
        task = Task { [weak self] in
            // Nothing announces these reliably, so they are looked up. Each look costs microseconds.
            while !Task.isCancelled {
                self?.check()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    func toggle() {
        rule.toggle()
        apply()
    }

    private func check() {
        var sharing = false
        if Defaults[.hideWhileSharing] {
            sharing = watcherPresent?() == true || Self.isMirroring()
                || NSWorkspace.shared.runningApplications.contains { Self.shareHelpers.contains($0.bundleIdentifier ?? "") }
        }
        if !sharing, Defaults[.hideWithCamera] { sharing = Self.cameraInUse() }
        rule.check(sharing: sharing)
        apply()
    }

    private func apply() {
        guard rule.isHidden != isHidden else { return }
        isHidden = rule.isHidden
        PinPanels.shared.setHidden(isHidden)
        PinPreview.shared.hide()
        EventAlerts.shared.tickNow()
    }

    static func isMirroring() -> Bool {
        var count: UInt32 = 0
        CGGetOnlineDisplayList(0, nil, &count)
        guard count > 1 else { return false }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        CGGetOnlineDisplayList(count, &ids, &count)
        return ids.contains { CGDisplayIsInMirrorSet($0) != 0 }
    }

    static func cameraInUse() -> Bool {
        var addr = CMIOObjectPropertyAddress(mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices),
                                             mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
                                             mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
        var size: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(CMIOObjectID(kCMIOObjectSystemObject), &addr, 0, nil, &size) == 0, size > 0 else { return false }
        var ids = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
        var used: UInt32 = 0
        guard CMIOObjectGetPropertyData(CMIOObjectID(kCMIOObjectSystemObject), &addr, 0, nil, size, &used, &ids) == 0 else { return false }
        for id in ids {
            var a = CMIOObjectPropertyAddress(mSelector: CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere),
                                              mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeWildcard),
                                              mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementWildcard))
            var running: UInt32 = 0
            var u: UInt32 = 0
            if CMIOObjectGetPropertyData(id, &a, 0, nil, UInt32(MemoryLayout<UInt32>.size), &u, &running) == 0, running != 0 { return true }
        }
        return false
    }
}

/// Stands in for whatever is hidden.
struct HiddenForPrivacy: View {
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "eye.slash.fill").font(.system(size: 18)).foregroundStyle(.white.opacity(0.8))
            Text("Private things are hidden").font(.system(size: 13, weight: .medium, design: .rounded)).foregroundStyle(.white)
            Button("Show them") { NotchPrivacy.shared.toggle() }
                .buttonStyle(.link)
                .font(.system(size: 12, weight: .medium, design: .rounded))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
