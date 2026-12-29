//
//  PrayerCenter.swift
//  Topnook
//

import AppKit
import Defaults
import SwiftUI

extension PrayerMethod: Defaults.Serializable {}

extension Defaults.Keys {
    /// The Prayer tab and its alerts. Off until switched on in Settings.
    static let prayerTimes = Key<Bool>("prayerTimes", default: false)
    static let prayerAlerts = Key<Bool>("prayerAlerts", default: true)
    static let prayerLeadMinutes = Key<Int>("prayerLeadMinutes", default: 15)
    static let prayerCity = Key<String>("prayerCity", default: PrayerCity.nearby.id)
    /// nil follows the city.
    static let prayerMethod = Key<PrayerMethod?>("prayerMethod", default: nil)
    static let prayerLateAsr = Key<Bool>("prayerLateAsr", default: false)
    static let prayerCorrections = Key<[String: Int]>("prayerCorrections", default: [:])
    static let prayedLog = Key<[String]>("prayedLog", default: [])
}

struct PrayerBanner: Identifiable, Equatable {
    enum Kind { case counting, due }
    let slot: PrayerSlot
    let kind: Kind
    /// Large when it first appears, then a small pill.
    let isLarge: Bool
    var id: String { "\(slot.id)|\(kind)" }
}

@MainActor
final class PrayerCenter: ObservableObject {
    static let shared = PrayerCenter()

    @Published private(set) var banners: [PrayerBanner] = []
    @Published private(set) var prayed = Set(Defaults[.prayedLog])

    private var firstShown: [String: Date] = [:]
    /// The countdown and the prayer itself are closed separately: closing "Asr in 14:48"
    /// must not swallow "Time for Asr".
    private var closed: Set<String> = []

    var schedule: PrayerSchedule {
        let city = PrayerCity.all.first { $0.id == Defaults[.prayerCity] } ?? PrayerCity.all[0]
        return PrayerSchedule(city: city, method: Defaults[.prayerMethod] ?? city.method,
                              lateAsr: Defaults[.prayerLateAsr], corrections: Defaults[.prayerCorrections])
    }

    /// Called every few seconds, and every second while something is showing.
    func update(now: Date) {
        var result: [PrayerBanner] = []
        if Defaults[.prayerTimes], Defaults[.prayerAlerts] {
            let schedule = self.schedule
            // Stays until it is ticked off, or the next prayer takes its place.
            if let current = schedule.current(at: now), !prayed.contains(current.id), !closed.contains("\(current.id)|\(PrayerBanner.Kind.due)") {
                result.append(banner(current, .due, now: now))
            }
            if let next = schedule.next(after: now), !prayed.contains(next.id), !closed.contains("\(next.id)|\(PrayerBanner.Kind.counting)"),
               next.time.timeIntervalSince(now) <= TimeInterval(Defaults[.prayerLeadMinutes] * 60) {
                result.append(banner(next, .counting, now: now))
            }
        }
        if result != banners { banners = result }
    }

    private func banner(_ slot: PrayerSlot, _ kind: PrayerBanner.Kind, now: Date) -> PrayerBanner {
        let key = "\(slot.id)|\(kind)"
        let shown = firstShown[key] ?? now
        firstShown[key] = shown
        return PrayerBanner(slot: slot, kind: kind, isLarge: now.timeIntervalSince(shown) < 45)
    }

    func setPrayed(_ slot: PrayerSlot, _ done: Bool) {
        if done { prayed.insert(slot.id) } else { prayed.remove(slot.id) }
        // Days sort as text, so the oldest go first. About three months are kept.
        prayed = Set(prayed.sorted().suffix(450))
        Defaults[.prayedLog] = prayed.sorted()
        update(now: Date())
        EventAlerts.shared.layoutNow()
    }

    func hide(_ banner: PrayerBanner) {
        closed.insert(banner.id)
        update(now: Date())
        EventAlerts.shared.layoutNow()
    }
}
