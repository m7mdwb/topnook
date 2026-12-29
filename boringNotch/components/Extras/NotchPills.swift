//
//  NotchPills.swift
//  Topnook
//
//  The small glass pills that sit in one row under the notch.
//

import SwiftUI

/// Fixed colours. The system ones are washed out to white on glass.
enum NotchTint {
    static let orange = Color(red: 1.00, green: 0.62, blue: 0.20)
    static let green = Color(red: 0.36, green: 0.84, blue: 0.45)
}

struct NotchPill: View {
    let icon: String
    var tint: Color = .white
    let text: String
    var help = ""
    let run: () -> Void

    var body: some View {
        Button(action: run) {
            HStack(spacing: 7) {
                Image(systemName: icon).font(.system(size: 11, weight: .semibold)).foregroundStyle(tint)
                Text(text)
                    .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white)
                    .lineLimit(1)
            }
            .fixedSize()
            .padding(.horizontal, 12)
            .frame(height: 30)
            .contentShape(Capsule())
        }
        .buttonStyle(NotchPress())
        .pinGlass(cornerRadius: 15)
        .help(help)
    }
}

struct ClaudePillView: View {
    let pill: ClaudePill
    let now: Date
    let run: () -> Void

    var body: some View {
        switch pill.kind {
        case .working: NotchPill(icon: "sparkle", text: pill.text(now: now), help: "Go to Claude", run: run)
        case .waiting: NotchPill(icon: "hand.raised.fill", tint: NotchTint.orange, text: pill.text(now: now), help: "Go to Claude", run: run)
        case .done: NotchPill(icon: "checkmark.circle.fill", tint: NotchTint.green, text: pill.text(now: now), help: "Go to Claude", run: run)
        }
    }
}

struct FocusDoneCard: View {
    let wasBreak: Bool
    let minutes: Int
    let focus: () -> Void
    let rest: () -> Void
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: wasBreak ? "cup.and.saucer.fill" : "timer")
                .font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(Circle().fill(wasBreak ? NotchTint.green : NotchTint.orange))
            VStack(alignment: .leading, spacing: 2) {
                Text(wasBreak ? "Break is over" : "Focus time is up")
                    .font(.system(size: 14, weight: .semibold, design: .rounded)).foregroundStyle(.white)
                Text("\(minutes) minutes").font(.system(size: 12, weight: .medium, design: .rounded)).foregroundStyle(.white.opacity(0.8))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !wasBreak { button("5 min break", strong: false, rest) }
            button("Focus 25", strong: true, focus)
            Button(action: dismiss) {
                Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white.opacity(0.8))
                    .frame(width: 24, height: 24).contentShape(Circle())
            }
            .buttonStyle(NotchPress()).help("Dismiss").accessibilityLabel("Dismiss")
        }
        .padding(.leading, 12).padding(.trailing, 8).padding(.vertical, 11)
        .frame(width: 410)
        .pinGlass(cornerRadius: 22)
    }

    private func button(_ title: String, strong: Bool, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Text(title).font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(strong ? .black : .white).fixedSize()
                .padding(.horizontal, 12).frame(height: 28)
                .background(Capsule().fill(strong ? AnyShapeStyle(.white) : AnyShapeStyle(.white.opacity(0.18))))
                .contentShape(Capsule())
        }
        .buttonStyle(NotchPress())
    }
}
