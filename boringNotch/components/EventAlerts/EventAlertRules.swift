//
//  EventAlertRules.swift
//  Topnook
//
//  Decides which meetings and reminders should be on screen right now, and what
//  the time line says. No windows and no calendar access here, so it can be tested.
//

import Foundation

struct EventAlertRules {
    /// How long before a meeting the first alert comes.
    var lead: TimeInterval
    /// The early alert folds away after this, then comes back when the meeting starts.
    static let earlyShowTime: TimeInterval = 45
    static let startShowTime: TimeInterval = 3 * 60
    static let reminderShowTime: TimeInterval = 10 * 60

    private(set) var handled: Set<String> = []
    private var firstShown: [String: Date] = [:]
    private var snoozedUntil: [String: Date] = [:]

    init(lead: TimeInterval) { self.lead = lead }

    /// Repeating events share an id, so the start time is part of the key.
    static func key(_ event: EventModel) -> String { "\(event.id)|\(Int(event.start.timeIntervalSince1970))" }

    mutating func visible(from events: [EventModel], now: Date) -> [EventModel] {
        events.filter { event in
            let key = Self.key(event)
            guard !event.isAllDay, !handled.contains(key) else { return false }
            switch event.type {
            case .birthday:
                return false
            case .reminder(let completed):
                guard !completed else { return false }
                let due = max(event.start, snoozedUntil[key] ?? .distantPast)
                return now >= due && now < due.addingTimeInterval(Self.reminderShowTime)
            case .event(let answer):
                guard answer != .declined else { return false }
                guard now >= event.start.addingTimeInterval(-lead),
                      now < event.start.addingTimeInterval(Self.startShowTime) else { return false }
                let shown = firstShown[key] ?? now
                firstShown[key] = shown
                return now >= event.start || now < shown.addingTimeInterval(Self.earlyShowTime)
            }
        }
    }

    mutating func dismiss(_ event: EventModel) { handled.insert(Self.key(event)) }

    mutating func snooze(_ event: EventModel, now: Date, for time: TimeInterval = 10 * 60) {
        snoozedUntil[Self.key(event)] = now.addingTimeInterval(time)
    }

    /// The next meeting within reach, for the pill.
    static func next(in events: [EventModel], now: Date, within minutes: Int) -> EventModel? {
        events.filter { event in
            guard case .event(let answer) = event.type, answer != .declined, !event.isAllDay else { return false }
            let wait = event.start.timeIntervalSince(now)
            return wait > 0 && wait <= TimeInterval(minutes * 60)
        }.min { $0.start < $1.start }
    }

    static func shortText(_ event: EventModel, now: Date) -> String {
        let title = event.title.isEmpty ? "Meeting" : event.title
        let name = title.count > 22 ? title.prefix(20).trimmingCharacters(in: .whitespaces) + "…" : title
        return "\(name) in \(max(1, Int((event.start.timeIntervalSince(now) / 60).rounded(.up)))) min"
    }

    static func timing(of event: EventModel, now: Date) -> String {
        if event.type.isReminder { return "Due " + event.start.formatted(date: .omitted, time: .shortened) }
        let seconds = event.start.timeIntervalSince(now)
        if seconds > 0 { return "Starts in \(Int((seconds / 60).rounded(.up))) min" }
        let since = Int(-seconds / 60)
        return since < 1 ? "Starting now" : "Started \(since) min ago"
    }
}
