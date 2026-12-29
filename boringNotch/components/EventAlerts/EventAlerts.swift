//
//  EventAlerts.swift
//  Topnook
//
//  A pane of glass under the notch shortly before a meeting, when it starts,
//  and when a reminder is due.
//

import AppKit
import Defaults
import EventKit
import SwiftUI

extension Defaults.Keys {
    static let eventAlerts = Key<Bool>("eventAlerts", default: true)
    static let eventAlertLeadMinutes = Key<Int>("eventAlertLeadMinutes", default: 5)
    /// The calendar is off in the original app. Switched on once, after that it's your choice.
    static let calendarSwitchedOnOnce = Key<Bool>("calendarSwitchedOnOnce", default: false)
}

@MainActor
final class EventAlerts: ObservableObject {
    static let shared = EventAlerts()

    @Published private(set) var visible: [EventModel] = []
    @Published private(set) var now = Date()
    @Published private(set) var nextMeeting: EventModel?

    private let service = CalendarService()
    private var rules = EventAlertRules(lead: 300)
    private var upcoming: [EventModel] = []
    private var sample: EventModel?
    private var panel: NSPanel?
    private var tickTask: Task<Void, Never>?
    private var refreshTask: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []
    private var lastRefresh = Date.distantPast

    func start() {
        guard tickTask == nil else { return }
        // Only after a yes in the welcome screens. A skipped permission is asked for again
        // when someone opens Settings > Calendar, never out of the blue.
        let mayReadEvents = EKEventStore.authorizationStatus(for: .event) != .notDetermined
        let mayReadReminders = EKEventStore.authorizationStatus(for: .reminder) != .notDetermined
        if !Defaults[.calendarSwitchedOnOnce], EKEventStore.authorizationStatus(for: .event) == .fullAccess {
            Defaults[.calendarSwitchedOnOnce] = true
            Defaults[.showCalendar] = true
        }
        observers = [
            NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { EventAlerts.shared.refreshSoon() }
            },
            NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { EventAlerts.shared.refreshSoon() }
            },
        ]
        tickTask = Task { [weak self] in
            if mayReadEvents { await CalendarManager.shared.checkCalendarAuthorization() }
            if mayReadReminders { await CalendarManager.shared.checkReminderAuthorization() }
            await self?.refresh()
            while !Task.isCancelled {
                self?.tick()
                try? await Task.sleep(for: .seconds(self?.isShowing == true ? 1 : 2))
            }
        }
    }

    private var isShowing: Bool {
        if NotchPrivacy.shared.isHidden { return visible.contains { !$0.type.isReminder } }
        return !visible.isEmpty || DevicesModel.shared.peek != nil || SoundMoved.shared.isShowing || !PrayerCenter.shared.banners.isEmpty || nextMeeting != nil
            || ClaudeStatus.shared.pill != nil || FocusTimer.shared.clock.isActive || FocusTimer.shared.clock.isFinished
    }

    func tickNow() { tick() }

    /// After a button changes what should be on screen.
    func layoutNow() { place() }

    private func refreshSoon() {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            // Syncing sends a burst of changes. CalendarManager also needs a moment to reload its lists.
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            await self?.refresh()
        }
    }

    private func refresh() async {
        lastRefresh = Date()
        PinStore.shared.removeExpired(days: Defaults[.screenshotDays])
        ClipboardModel.shared.prune()
        Task { await BackupCenter.shared.runIfDue() }
        let from = lastRefresh.addingTimeInterval(-3600), to = lastRefresh.addingTimeInterval(24 * 3600)
        upcoming = await service.events(from: from, to: to, calendars: Array(CalendarManager.shared.selectedCalendarIDs))
    }

    private func tick() {
        now = Date()
        if now.timeIntervalSince(lastRefresh) > 300 { refreshSoon(); lastRefresh = now }
        rules.lead = TimeInterval(Defaults[.eventAlertLeadMinutes] * 60)
        var due = Defaults[.eventAlerts] ? rules.visible(from: upcoming, now: now) : []
        if let sample { due.insert(sample, at: 0) }
        if due != visible { visible = due }
        PrayerCenter.shared.update(now: now)
        DevicesModel.shared.update(now: now)
        SoundMoved.shared.update(now: now)
        LivingLight.shared.watchPorts()
        ClaudeStatus.shared.update(now: now, enabled: Defaults[.claudeStatus])
        FocusTimer.shared.update(now: now, sound: Defaults[.focusSound])
        // The full card takes over from the pill.
        let soon = EventAlertRules.next(in: upcoming, now: now, within: Defaults[.nextMeetingMinutes])
        let meeting = soon.flatMap { visible.contains($0) ? nil : $0 }
        if meeting != nextMeeting { nextMeeting = meeting }
        place()
    }

    // MARK: - Buttons

    func dismiss(_ event: EventModel) {
        if event == sample { sample = nil } else { rules.dismiss(event) }
        tick()
    }

    func join(_ event: EventModel) {
        if let link = event.meetingLink { NSWorkspace.shared.open(link.url) }
        dismiss(event)
    }

    func complete(_ event: EventModel) {
        dismiss(event)
        Task { await CalendarManager.shared.setReminderCompleted(reminderID: event.id, completed: true) }
    }

    func later(_ event: EventModel) {
        rules.snooze(event, now: Date())
        tick()
    }

    /// From Settings, to see what an alert looks like.
    func showSample() {
        let start = Date().addingTimeInterval(300)
        sample = EventModel(
            id: "sample", start: start, end: start.addingTimeInterval(1800), title: "Example meeting",
            location: nil, notes: nil, url: nil, isAllDay: false, type: .event(.accepted),
            calendar: CalendarModel(id: "sample", account: "", title: "Example", color: .systemBlue, isSubscribed: false, isReminder: false),
            participants: [], timeZone: nil, hasRecurrenceRules: false, priority: nil, meetingLink: nil)
        tick()
    }

    // MARK: - Window

    private func place() {
        guard isShowing else {
            panel?.orderOut(nil)
            return
        }
        let panel = self.panel ?? makePanel()
        self.panel = panel
        guard let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main,
              let content = panel.contentView else { return }
        content.layoutSubtreeIfNeeded()
        let size = content.fittingSize
        // Moves down out of the way while the notch is open.
        let top = screen.frame.maxY - (PinPresenter.notchIsOpen ? openNotchSize.height + 4 : max(screen.safeAreaInsets.top, 24))
        let frame = CGRect(x: screen.frame.midX - size.width / 2, y: top - size.height, width: size.width, height: size.height)
        if panel.frame != frame { panel.setFrame(frame, display: true, animate: panel.isVisible) }
        panel.sharingType = Defaults[.hideFromScreenRecording] ? .none : .readOnly
        if !panel.isVisible {
            panel.orderFrontRegardless()
            // Hiding a window can drop it from the layer, so it's put back each time.
            NotchSpaceManager.shared.notchSpace.windows.remove(panel)
            NotchSpaceManager.shared.notchSpace.windows.insert(panel)
        }
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.level = .mainMenu + 4
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.contentView = AlertHostingView(rootView: EventAlertStack())
        // The notch lives in a layer of its own above all windows. Its shadow would block clicks here otherwise.
        NotchSpaceManager.shared.notchSpace.windows.insert(panel)
        return panel
    }
}

private final class AlertHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private struct EventAlertStack: View {
    @ObservedObject private var alerts = EventAlerts.shared
    @ObservedObject private var prayers = PrayerCenter.shared
    @ObservedObject private var claude = ClaudeStatus.shared
    @ObservedObject private var focus = FocusTimer.shared
    @ObservedObject private var privacy = NotchPrivacy.shared
    @ObservedObject private var sound = SoundMoved.shared

    var body: some View {
        if privacy.isHidden { whileSharing } else { everything }
    }

    /// Only that a meeting is coming, not which one.
    private var whileSharing: some View {
        VStack(spacing: 8) {
            ForEach(alerts.visible.filter { !$0.type.isReminder }.prefix(1), id: \.self.alertKey) {
                EventAlertCard(event: $0, now: alerts.now, hidesTitle: true)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    private var everything: some View {
        VStack(spacing: 8) {
            if sound.isShowing { SoundMovedCard() } else if let device = DevicesModel.shared.peek { HeadphonesCard(device: device) }
            pills
            ForEach(prayers.banners.filter(\.isLarge)) { prayer($0) }
            if focus.clock.isFinished {
                FocusDoneCard(wasBreak: focus.clock.isBreak, minutes: Int(focus.clock.length / 60)) {
                    focus.start(25)
                } rest: {
                    focus.start(5, isBreak: true)
                } dismiss: {
                    focus.stop()
                }
            }
            ForEach(alerts.visible.prefix(3), id: \.self.alertKey) { EventAlertCard(event: $0, now: alerts.now) }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    /// Everything small shares one row, so it takes one line of the screen at most.
    private var pills: some View {
        HStack(spacing: 6) {
            if let pill = claude.pill {
                ClaudePillView(pill: pill, now: alerts.now) { claude.open() }
            }
            if focus.clock.isActive {
                NotchPill(icon: focus.clock.isPaused ? "pause.fill" : focus.clock.isBreak ? "cup.and.saucer.fill" : "timer",
                          tint: focus.clock.isBreak ? NotchTint.green : NotchTint.orange,
                          text: FocusClock.text(focus.clock.left(at: alerts.now)), help: "Open the focus timer") { PinPresenter.open(.focus) }
            }
            if let meeting = alerts.nextMeeting {
                NotchPill(icon: "calendar", tint: Color(nsColor: meeting.calendar.color),
                          text: EventAlertRules.shortText(meeting, now: alerts.now), help: "Open the calendar") { PinPresenter.open(.home) }
            }
            ForEach(prayers.banners.filter { !$0.isLarge }) { prayer($0) }
        }
    }

    private func prayer(_ banner: PrayerBanner) -> some View {
        PrayerBannerView(banner: banner, now: alerts.now) {
            prayers.setPrayed(banner.slot, true)
        } hide: {
            prayers.hide(banner.slot)
        }
    }
}

private extension EventModel {
    var alertKey: String { EventAlertRules.key(self) }
}

struct EventAlertCard: View {
    let event: EventModel
    let now: Date
    var hidesTitle = false

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: event.type.isReminder ? "checklist" : event.meetingLink != nil ? "video.fill" : "calendar")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(Circle().fill(Color(nsColor: event.calendar.color)))

            VStack(alignment: .leading, spacing: 2) {
                Text(hidesTitle ? "Meeting" : event.title.isEmpty ? "Untitled" : event.title)
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                Text(detail)
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.8))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if event.type.isReminder {
                action("In 10 min") { EventAlerts.shared.later(event) }
                action("Done", strong: true) { EventAlerts.shared.complete(event) }
            } else if event.meetingLink != nil {
                action("Join", strong: true) { EventAlerts.shared.join(event) }
            }
            Button { EventAlerts.shared.dismiss(event) } label: {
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

    private var detail: String {
        let timing = EventAlertRules.timing(of: event, now: now)
        if event.type.isReminder { return timing }
        let hours = event.start.formatted(date: .omitted, time: .shortened) + " to " + event.end.formatted(date: .omitted, time: .shortened)
        return timing + ", " + hours
    }

    private func action(_ title: String, strong: Bool = false, run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Text(title)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(strong ? .black : .white)
                .fixedSize()
                .padding(.horizontal, 12)
                .frame(height: 28)
                .background(Capsule().fill(strong ? AnyShapeStyle(.white) : AnyShapeStyle(.white.opacity(0.18))))
                .contentShape(Capsule())
        }
        .buttonStyle(NotchPress())
    }
}
