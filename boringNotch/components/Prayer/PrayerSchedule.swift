//
//  PrayerSchedule.swift
//  Topnook
//
//  Which prayer is waiting to be marked as prayed, and which one comes next.
//

import Foundation

struct PrayerSlot: Identifiable, Equatable {
    let prayer: Prayer
    let time: Date
    /// The day the prayer belongs to, in the chosen city: "2026-12-22".
    let day: String
    let isFriday: Bool

    var id: String { "\(day)|\(prayer.rawValue)" }
    var name: String { prayer == .dhuhr && isFriday ? "Jumuah" : prayer.name }
}

struct PrayerSchedule {
    var city: PrayerCity
    var method: PrayerMethod
    var lateAsr = false
    /// Minutes to add to each prayer, to match a local mosque.
    var corrections: [String: Int] = [:]

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = city.timeZone
        return calendar
    }

    func slots(on date: Date) -> [PrayerSlot] {
        let parts = calendar.dateComponents([.year, .month, .day, .weekday], from: date)
        guard let year = parts.year, let month = parts.month, let day = parts.day else { return [] }
        let times = PrayerDay(year: year, month: month, day: day, city: city, method: method, lateAsr: lateAsr).times
        let key = String(format: "%04d-%02d-%02d", year, month, day)
        return Prayer.allCases.compactMap { prayer in
            times[prayer].map {
                PrayerSlot(prayer: prayer, time: $0.addingTimeInterval(TimeInterval((corrections[prayer.rawValue] ?? 0) * 60)),
                           day: key, isFriday: parts.weekday == 6)
            }
        }
    }

    /// Yesterday to tomorrow, so late evenings and the hours before Fajr work out.
    private func nearby(_ now: Date) -> [PrayerSlot] {
        [-1, 0, 1].flatMap { offset in
            calendar.date(byAdding: .day, value: offset, to: now).map(slots(on:)) ?? []
        }
    }

    func current(at now: Date) -> PrayerSlot? { nearby(now).last { $0.time <= now } }
    func next(after now: Date) -> PrayerSlot? { nearby(now).first { $0.time > now } }

    static func countdown(to time: Date, from now: Date) -> String {
        let left = max(0, Int(time.timeIntervalSince(now).rounded(.up)))
        if left >= 3600 { return "\(left / 3600) h \((left % 3600) / 60) min" }
        return String(format: "%d:%02d", left / 60, left % 60)
    }
}
