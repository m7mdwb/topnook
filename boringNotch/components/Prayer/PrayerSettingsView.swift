//
//  PrayerSettingsView.swift
//  Topnook
//

import Defaults
import SwiftUI

struct PrayerSettingsView: View {
    @ObservedObject private var center = PrayerCenter.shared
    @Default(.prayerTimes) private var isOn
    @Default(.prayerAlerts) private var alerts
    @Default(.prayerLeadMinutes) private var lead
    @Default(.prayerCity) private var city
    @Default(.prayerMethod) private var method
    @Default(.prayerLateAsr) private var lateAsr
    @Default(.prayerCorrections) private var corrections

    var body: some View {
        Form {
            Section {
                Toggle("Show prayer times", isOn: $isOn)
                Toggle("Show prayer alerts under the notch", isOn: $alerts)
                    .disabled(!isOn)
                Picker("Count down from", selection: $lead) {
                    ForEach([5, 10, 15, 20, 30], id: \.self) { Text("\($0) minutes before").tag($0) }
                }
                .disabled(!isOn || !alerts)
            } footer: {
                Text("Adds a Prayer tab to the notch. Pick your city below. A prayer stays under the notch until you mark it as prayed or the next one begins. The X closes it. After closing a countdown, you still get told when the prayer begins.")
            }
            Section("Calculation") {
                Picker("City", selection: $city) {
                    ForEach(PrayerCity.all) { Text($0.id).tag($0.id) }
                }
                Picker("Method", selection: $method) {
                    Text("The usual one for this city").tag(PrayerMethod?.none)
                    ForEach(PrayerMethod.allCases) { Text($0.name).tag(PrayerMethod?.some($0)) }
                }
                Picker("Asr", selection: $lateAsr) {
                    Text("Standard").tag(false)
                    Text("Hanafi (later)").tag(true)
                }
            }
            Section {
                ForEach(center.schedule.slots(on: Date())) { slot in
                    Stepper(value: correction(slot.prayer), in: -30...30) {
                        HStack {
                            Text(slot.name)
                            Spacer()
                            let minutes = corrections[slot.prayer.rawValue] ?? 0
                            if minutes != 0 {
                                Text("\(minutes > 0 ? "+" : "")\(minutes) min").foregroundStyle(.secondary)
                            }
                            Text(slot.time.formatted(date: .omitted, time: .shortened)).monospacedDigit()
                        }
                    }
                }
            } header: {
                Text("Today")
            } footer: {
                Text("If your mosque's times differ by a few minutes, adjust them here.")
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Prayer")
    }

    private func correction(_ prayer: Prayer) -> Binding<Int> {
        Binding(get: { corrections[prayer.rawValue] ?? 0 },
                set: { corrections[prayer.rawValue] = $0 == 0 ? nil : $0 })
    }
}
