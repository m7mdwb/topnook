//
//  PrayerViews.swift
//  Topnook
//

import AppKit
import SwiftUI

// MARK: - The tab

struct PrayerTabView: View {
    @ObservedObject private var center = PrayerCenter.shared

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let schedule = center.schedule
            PrayerTabContent(now: context.date, city: schedule.city.id, slots: schedule.slots(on: context.date),
                             next: schedule.next(after: context.date), prayed: center.prayed) { slot in
                center.setPrayed(slot, !center.prayed.contains(slot.id))
            }
        }
    }
}

struct PrayerTabContent: View {
    let now: Date
    let city: String
    let slots: [PrayerSlot]
    let next: PrayerSlot?
    let prayed: Set<String>
    let toggle: (PrayerSlot) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                if let next {
                    Text("\(next.name) in \(PrayerSchedule.countdown(to: next.time, from: now))")
                        .font(.system(size: 14, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(.white)
                }
                Spacer()
                Text(city)
                    .font(.system(size: 12, design: .rounded))
                    .foregroundStyle(.gray)
            }
            HStack(spacing: 8) {
                ForEach(slots) { slot in column(slot) }
            }
        }
        .padding(.top, 2)
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func column(_ slot: PrayerSlot) -> some View {
        let done = prayed.contains(slot.id)
        let isNext = slot.id == next?.id
        return Button { toggle(slot) } label: {
            VStack(spacing: 4) {
                HStack(spacing: 5) {
                    Image(systemName: slot.prayer.icon).font(.system(size: 11))
                    Text(slot.name).font(.system(size: 12, weight: .medium, design: .rounded))
                }
                .opacity(0.75)
                Text(slot.time.formatted(date: .omitted, time: .shortened))
                    .font(.system(size: 14, weight: .semibold, design: .rounded).monospacedDigit())
                Image(systemName: done ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(done ? Color.green : .white.opacity(slot.time <= now ? 0.8 : 0.25))
            }
            .foregroundStyle(.white)
            .lineLimit(1)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 12).fill(.white.opacity(isNext ? 0.2 : 0.08)))
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(NotchPress())
        .help(done ? "Prayed. Click to undo." : "Mark as prayed")
        .accessibilityLabel("\(slot.name), \(done ? "prayed" : "not marked")")
    }
}

// MARK: - Under the notch

struct PrayerBannerView: View {
    let banner: PrayerBanner
    let now: Date
    let prayed: () -> Void
    let hide: () -> Void

    private var slot: PrayerSlot { banner.slot }
    private var clock: String { slot.time.formatted(date: .omitted, time: .shortened) }
    private var countdown: String { PrayerSchedule.countdown(to: slot.time, from: now) }

    var body: some View {
        Group {
            if banner.isLarge { large } else { pill }
        }
        .contextMenu { Button("Hide \(slot.name)", action: hide) }
    }

    private var large: some View {
        HStack(spacing: 12) {
            Image(systemName: slot.prayer.icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(Circle().fill(Color(red: 0.13, green: 0.52, blue: 0.42)))
            VStack(alignment: .leading, spacing: 2) {
                Text(banner.kind == .counting ? "\(slot.name) in \(countdown)" : "Time for \(slot.name)")
                    .font(.system(size: 14, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white)
                Text(banner.kind == .counting ? "At \(clock)" : "Since \(clock)")
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.8))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if banner.kind == .due {
                Button(action: prayed) {
                    Text("Prayed")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 14)
                        .frame(height: 28)
                        .background(Capsule().fill(.white))
                        .contentShape(Capsule())
                }
                .buttonStyle(NotchPress())
            }
            close(size: 24, icon: 10)
        }
        .padding(.leading, 12)
        .padding(.trailing, 8)
        .padding(.vertical, 11)
        .frame(width: 340)
        .pinGlass(cornerRadius: 22)
    }

    private func close(size: CGFloat, icon: CGFloat) -> some View {
        Button(action: hide) {
            Image(systemName: "xmark")
                .font(.system(size: icon, weight: .bold))
                .foregroundStyle(.white.opacity(0.8))
                .frame(width: size, height: size)
                .contentShape(Circle())
        }
        .buttonStyle(NotchPress())
        .help(banner.kind == .counting ? "Close until it's time" : "Close")
        .accessibilityLabel("Close \(slot.name)")
    }

    private var pill: some View {
        HStack(spacing: 7) {
            Image(systemName: slot.prayer.icon).font(.system(size: 11, weight: .semibold))
            Text(banner.kind == .counting ? "\(slot.name) in \(countdown)" : "\(slot.name) \(clock)")
                .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
            if banner.kind == .due {
                Button(action: prayed) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 9, weight: .heavy))
                        .foregroundStyle(.black)
                        .frame(width: 20, height: 20)
                        .background(Circle().fill(.white))
                        .contentShape(Circle())
                }
                .buttonStyle(NotchPress())
                .help("Mark as prayed")
                .accessibilityLabel("Mark \(slot.name) as prayed")
            }
            close(size: 20, icon: 8)
        }
        .foregroundStyle(.white)
        .fixedSize()
        .padding(.leading, 12)
        .padding(.trailing, 5)
        .frame(height: 30)
        .pinGlass(cornerRadius: 15)
    }
}
