//
//  FocusTimer.swift
//  Topnook
//

import AppKit
import SwiftUI

/// The timer itself. Time is passed in, so it can be tested and survives the Mac sleeping.
struct FocusClock: Codable, Equatable {
    var isBreak = false
    var length: TimeInterval = 0
    var endsAt: Date?
    var pausedWith: TimeInterval?
    var isFinished = false

    var isActive: Bool { endsAt != nil || pausedWith != nil }
    var isPaused: Bool { pausedWith != nil }

    func left(at now: Date) -> TimeInterval {
        pausedWith ?? endsAt.map { max(0, $0.timeIntervalSince(now)) } ?? 0
    }

    mutating func start(minutes: Int, isBreak: Bool, now: Date) {
        let seconds = TimeInterval(minutes * 60)
        self = FocusClock(isBreak: isBreak, length: seconds, endsAt: now.addingTimeInterval(seconds))
    }

    mutating func pauseOrResume(now: Date) {
        if let rest = pausedWith {
            endsAt = now.addingTimeInterval(rest)
            pausedWith = nil
        } else if endsAt != nil {
            pausedWith = left(at: now)
            endsAt = nil
        }
    }

    mutating func add(minutes: Int) {
        let extra = TimeInterval(minutes * 60)
        length += extra
        if let end = endsAt { endsAt = end.addingTimeInterval(extra) }
        if let rest = pausedWith { pausedWith = rest + extra }
    }

    /// True at the moment it runs out.
    mutating func checkFinished(now: Date) -> Bool {
        guard let end = endsAt, now >= end else { return false }
        endsAt = nil
        isFinished = true
        return true
    }

    static func text(_ seconds: TimeInterval) -> String {
        let whole = Int(seconds.rounded(.up))
        return String(format: "%d:%02d", whole / 60, whole % 60)
    }
}

@MainActor
final class FocusTimer: ObservableObject {
    static let shared = FocusTimer()

    @Published private(set) var clock: FocusClock
    private static let key = "moFocusClock"

    private init() {
        let saved = UserDefaults.standard.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(FocusClock.self, from: $0) }
        clock = saved ?? FocusClock()
        // Ran out while the app was closed: too late to be worth a card.
        if let end = clock.endsAt, end < Date() { clock = FocusClock() }
    }

    func update(now: Date, sound: Bool) {
        var next = clock
        guard next.checkFinished(now: now) else { return }
        clock = next
        save()
        if sound { NSSound(named: "Glass")?.play() }
    }

    func start(_ minutes: Int, isBreak: Bool = false) { change { $0.start(minutes: minutes, isBreak: isBreak, now: Date()) } }
    func pauseOrResume() { change { $0.pauseOrResume(now: Date()) } }
    func addFive() { change { $0.add(minutes: 5) } }
    func stop() { change { $0 = FocusClock() } }

    private func change(_ edit: (inout FocusClock) -> Void) {
        edit(&clock)
        save()
        EventAlerts.shared.tickNow()
    }

    private func save() { UserDefaults.standard.set(try? JSONEncoder().encode(clock), forKey: Self.key) }
}

// MARK: - The tab

struct FocusTabView: View {
    @ObservedObject private var timer = FocusTimer.shared
    @ObservedObject private var music = MusicManager.shared

    var body: some View {
        HStack(spacing: 14) {
            Group {
                if timer.clock.isActive { running } else { idle }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            FocusMusicView(title: music.songTitle, artist: music.artistName, cover: music.albumArt, isPlaying: music.isPlaying,
                           previous: { music.previousTrack() }, toggle: { music.togglePlay() }, next: { music.nextTrack() })
                .frame(width: 190)
        }
        .padding(.top, 2)
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var idle: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Focus for")
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
            HStack(spacing: 8) {
                ForEach([15, 25, 45, 60], id: \.self) { minutes in
                    Button { timer.start(minutes) } label: {
                        VStack(spacing: 0) {
                            Text("\(minutes)").font(.system(size: 24, weight: .semibold, design: .rounded))
                            Text("min").font(.system(size: 11, weight: .medium, design: .rounded)).opacity(0.65)
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .buttonStyle(NotchTileStyle())
                    .accessibilityLabel("Focus for \(minutes) minutes")
                }
            }
        }
    }

    private var running: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            FocusRunningView(clock: timer.clock, now: context.date, pause: { timer.pauseOrResume() },
                             add: { timer.addFive() }, stop: { timer.stop() })
        }
    }
}

struct FocusRunningView: View {
    let clock: FocusClock
    let now: Date
    let pause: () -> Void
    let add: () -> Void
    let stop: () -> Void

    var body: some View {
        let left = clock.left(at: now)
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(FocusClock.text(left))
                    .font(.system(size: 38, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white.opacity(clock.isPaused ? 0.5 : 1))
                Text(clock.isPaused ? "Paused" : clock.isBreak ? "Break" : "Focus")
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .foregroundStyle(.gray)
            }
            GeometryReader { space in
                Capsule().fill(.white.opacity(0.15))
                    .overlay(alignment: .leading) {
                        Capsule().fill(clock.isBreak ? Color.green : .orange)
                            .frame(width: space.size.width * (clock.length > 0 ? 1 - left / clock.length : 0))
                    }
            }
            .frame(height: 5)
            HStack(spacing: 8) {
                button(clock.isPaused ? "Resume" : "Pause", pause)
                button("5 more min", add)
                button("Stop", stop)
            }
        }
    }

    private func button(_ title: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Text(title)
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 28)
        }
        .buttonStyle(NotchTileStyle(radius: 9))
    }
}

struct FocusMusicView: View {
    let title: String
    let artist: String
    let cover: NSImage
    let isPlaying: Bool
    let previous: () -> Void
    let toggle: () -> Void
    let next: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 9) {
                Image(nsImage: cover).resizable().scaledToFill()
                    .frame(width: 44, height: 44)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title.isEmpty ? "Nothing playing" : title)
                        .font(.system(size: 12, weight: .semibold, design: .rounded)).foregroundStyle(.white)
                    Text(artist).font(.system(size: 11, design: .rounded)).foregroundStyle(.gray)
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 22) {
                control("backward.fill", 14, "Previous song", previous)
                control(isPlaying ? "pause.fill" : "play.fill", 20, isPlaying ? "Pause" : "Play", toggle)
                control("forward.fill", 14, "Next song", next)
            }
        }
        .padding(12)
        .frame(maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 12).fill(.white.opacity(0.08)))
    }

    private func control(_ icon: String, _ size: CGFloat, _ label: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Image(systemName: icon).font(.system(size: size)).foregroundStyle(.white)
                .frame(width: 28, height: 28).contentShape(Rectangle())
        }
        .buttonStyle(NotchPress())
        .help(label)
        .accessibilityLabel(label)
    }
}

struct NotchTileStyle: ButtonStyle {
    var radius: CGFloat = 12
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(RoundedRectangle(cornerRadius: radius).fill(.white.opacity(configuration.isPressed ? 0.24 : hovering ? 0.17 : 0.10)))
            .contentShape(RoundedRectangle(cornerRadius: radius))
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.spring(response: 0.22, dampingFraction: 0.86), value: configuration.isPressed)
            .animation(.easeOut(duration: 0.14), value: hovering)
            .onHover { hovering = $0 }
    }
}
