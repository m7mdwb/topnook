//
//  PrayerTimes.swift
//  Topnook
//
//  Works out prayer times on the Mac from the sun's position. No internet needed.
//  The formulas are the standard ones (US Naval Observatory low-precision sun
//  position, as used by PrayTimes and Adhan).
//

import Foundation

enum Prayer: String, CaseIterable, Identifiable, Codable {
    case fajr, dhuhr, asr, maghrib, isha

    var id: String { rawValue }

    var name: String {
        switch self {
        case .fajr: return "Fajr"
        case .dhuhr: return "Dhuhr"
        case .asr: return "Asr"
        case .maghrib: return "Maghrib"
        case .isha: return "Isha"
        }
    }

    var icon: String {
        switch self {
        case .fajr: return "sunrise.fill"
        case .dhuhr: return "sun.max.fill"
        case .asr: return "sun.haze.fill"
        case .maghrib: return "sunset.fill"
        case .isha: return "moon.stars.fill"
        }
    }
}

enum PrayerMethod: String, CaseIterable, Identifiable {
    case turkey, egypt, muslimWorldLeague, ummAlQura, dubai, qatar, kuwait, karachi, northAmerica

    var id: String { rawValue }

    var name: String {
        switch self {
        case .turkey: return "Turkey and North Cyprus (Diyanet)"
        case .egypt: return "Egypt"
        case .muslimWorldLeague: return "Muslim World League"
        case .ummAlQura: return "Saudi Arabia (Umm al-Qura)"
        case .dubai: return "UAE (Dubai)"
        case .qatar: return "Qatar"
        case .kuwait: return "Kuwait"
        case .karachi: return "Karachi"
        case .northAmerica: return "North America (ISNA)"
        }
    }

    struct Rules {
        var fajrAngle: Double
        var ishaAngle: Double?
        var ishaMinutes: Double = 0
        /// Minutes the authority adds for safety: sunrise, dhuhr, asr, maghrib.
        var added: (sunrise: Double, dhuhr: Double, asr: Double, maghrib: Double) = (0, 0, 0, 0)
    }

    var rules: Rules {
        switch self {
        case .turkey: return Rules(fajrAngle: 18, ishaAngle: 17, added: (-7, 5, 4, 7))
        case .egypt: return Rules(fajrAngle: 19.5, ishaAngle: 17.5)
        case .muslimWorldLeague: return Rules(fajrAngle: 18, ishaAngle: 17)
        case .ummAlQura: return Rules(fajrAngle: 18.5, ishaAngle: nil, ishaMinutes: 90)
        case .dubai: return Rules(fajrAngle: 18.2, ishaAngle: 18.2, added: (0, 3, 0, 3))
        case .qatar: return Rules(fajrAngle: 18, ishaAngle: nil, ishaMinutes: 90)
        case .kuwait: return Rules(fajrAngle: 18, ishaAngle: 17.5)
        case .karachi: return Rules(fajrAngle: 18, ishaAngle: 18)
        case .northAmerica: return Rules(fajrAngle: 15, ishaAngle: 15)
        }
    }
}

struct PrayerCity: Identifiable, Equatable {
    let id: String
    let latitude: Double
    let longitude: Double
    let zone: String
    let method: PrayerMethod

    var timeZone: TimeZone { TimeZone(identifier: zone) ?? .current }

    /// A first guess from the Mac's time zone.
    static var nearby: PrayerCity { all.first { $0.zone == TimeZone.current.identifier } ?? all.first { $0.id == "Makkah" }! }

    static let all: [PrayerCity] = [
        .init(id: "Famagusta", latitude: 35.1250, longitude: 33.9410, zone: "Asia/Famagusta", method: .turkey),
        .init(id: "Iskele", latitude: 35.2865, longitude: 33.8917, zone: "Asia/Famagusta", method: .turkey),
        .init(id: "Nicosia", latitude: 35.1856, longitude: 33.3823, zone: "Asia/Famagusta", method: .turkey),
        .init(id: "Kyrenia", latitude: 35.3364, longitude: 33.3182, zone: "Asia/Famagusta", method: .turkey),
        .init(id: "Istanbul", latitude: 41.0082, longitude: 28.9784, zone: "Europe/Istanbul", method: .turkey),
        .init(id: "Ankara", latitude: 39.9334, longitude: 32.8597, zone: "Europe/Istanbul", method: .turkey),
        .init(id: "Izmir", latitude: 38.4237, longitude: 27.1428, zone: "Europe/Istanbul", method: .turkey),
        .init(id: "Antalya", latitude: 36.8969, longitude: 30.7133, zone: "Europe/Istanbul", method: .turkey),
        .init(id: "Cairo", latitude: 30.0444, longitude: 31.2357, zone: "Africa/Cairo", method: .egypt),
        .init(id: "Alexandria", latitude: 31.2001, longitude: 29.9187, zone: "Africa/Cairo", method: .egypt),
        .init(id: "Makkah", latitude: 21.3891, longitude: 39.8579, zone: "Asia/Riyadh", method: .ummAlQura),
        .init(id: "Madinah", latitude: 24.5247, longitude: 39.5692, zone: "Asia/Riyadh", method: .ummAlQura),
        .init(id: "Jeddah", latitude: 21.4858, longitude: 39.1925, zone: "Asia/Riyadh", method: .ummAlQura),
        .init(id: "Riyadh", latitude: 24.7136, longitude: 46.6753, zone: "Asia/Riyadh", method: .ummAlQura),
        .init(id: "Dubai", latitude: 25.2048, longitude: 55.2708, zone: "Asia/Dubai", method: .dubai),
        .init(id: "Abu Dhabi", latitude: 24.4539, longitude: 54.3773, zone: "Asia/Dubai", method: .dubai),
        .init(id: "Doha", latitude: 25.2854, longitude: 51.5310, zone: "Asia/Qatar", method: .qatar),
        .init(id: "Kuwait City", latitude: 29.3759, longitude: 47.9774, zone: "Asia/Kuwait", method: .kuwait),
        .init(id: "Amman", latitude: 31.9539, longitude: 35.9106, zone: "Asia/Amman", method: .muslimWorldLeague),
        .init(id: "Valletta", latitude: 35.8989, longitude: 14.5146, zone: "Europe/Malta", method: .muslimWorldLeague),
        .init(id: "London", latitude: 51.5074, longitude: -0.1278, zone: "Europe/London", method: .muslimWorldLeague),
        .init(id: "Paris", latitude: 48.8566, longitude: 2.3522, zone: "Europe/Paris", method: .muslimWorldLeague),
        .init(id: "Berlin", latitude: 52.5200, longitude: 13.4050, zone: "Europe/Berlin", method: .muslimWorldLeague),
        .init(id: "Madrid", latitude: 40.4168, longitude: -3.7038, zone: "Europe/Madrid", method: .muslimWorldLeague),
    ]
}

struct PrayerDay {
    let times: [Prayer: Date]
    let sunrise: Date

    /// - Parameter lateAsr: Hanafi Asr, when a shadow is twice its object's length.
    init(year: Int, month: Int, day: Int, city: PrayerCity, method: PrayerMethod, lateAsr: Bool = false) {
        let rules = method.rules
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let midnight = utc.date(from: DateComponents(year: year, month: month, day: day))!
        let julian = midnight.timeIntervalSince1970 / 86_400 + 2_440_587.5 - city.longitude / 360
        let latitude = city.latitude

        // Hours of local solar clock. Each guess is refined by using the sun's position at that hour.
        func noon(_ hour: Double) -> Double { Self.wrap(12 - Self.sun(julian + hour / 24).equation, 24) }
        func hour(of angle: (Double) -> Double, before: Bool, guess: Double) -> Double? {
            var time = guess
            for _ in 0..<3 {
                let declination = Self.sun(julian + time / 24).declination
                let cosine = (-Self.sin(angle(declination)) - Self.sin(declination) * Self.sin(latitude))
                    / (Self.cos(declination) * Self.cos(latitude))
                guard abs(cosine) <= 1 else { return nil }
                let offset = acos(cosine) * 180 / .pi / 15
                time = noon(time) + (before ? -offset : offset)
            }
            return time
        }
        func asrAngle(_ declination: Double) -> Double {
            -atan(1 / ((lateAsr ? 2 : 1) + tan(abs(latitude - declination) * .pi / 180))) * 180 / .pi
        }

        let dhuhr = noon(12)
        let rise = hour(of: { _ in 0.833 }, before: true, guess: 6) ?? 6
        let set = hour(of: { _ in 0.833 }, before: false, guess: 18) ?? 18
        let night = 24 - set + rise
        // In far northern summers the sun never gets low enough. Then half the night is the limit.
        let fajr = hour(of: { _ in rules.fajrAngle }, before: true, guess: 5) ?? rise - night / 2
        let asr = hour(of: asrAngle, before: false, guess: 15) ?? dhuhr + 3
        var isha: Double
        if let angle = rules.ishaAngle {
            isha = hour(of: { _ in angle }, before: false, guess: 19) ?? set + night / 2
        } else {
            isha = set + rules.ishaMinutes / 60
        }
        if method == .ummAlQura {
            var hijri = Calendar(identifier: .islamicUmmAlQura)
            hijri.timeZone = utc.timeZone
            if hijri.component(.month, from: midnight.addingTimeInterval(43_200)) == 9 { isha += 0.5 }
        }

        func date(_ hour: Double, plus minutes: Double = 0) -> Date {
            let seconds = (hour - city.longitude / 15) * 3600 + minutes * 60
            return midnight.addingTimeInterval((seconds / 60).rounded() * 60)
        }
        sunrise = date(rise, plus: rules.added.sunrise)
        times = [
            .fajr: date(fajr),
            .dhuhr: date(dhuhr, plus: rules.added.dhuhr),
            .asr: date(asr, plus: rules.added.asr),
            .maghrib: date(set, plus: rules.added.maghrib),
            .isha: date(isha),
        ]
    }

    private static func sun(_ julian: Double) -> (declination: Double, equation: Double) {
        let days = julian - 2_451_545
        let anomaly = wrap(357.529 + 0.98560028 * days, 360)
        let mean = wrap(280.459 + 0.98564736 * days, 360)
        let longitude = wrap(mean + 1.915 * sin(anomaly) + 0.020 * sin(2 * anomaly), 360)
        let tilt = 23.439 - 0.00000036 * days
        let ascension = wrap(atan2(cos(tilt) * sin(longitude), cos(longitude)) * 180 / .pi / 15, 24)
        var equation = mean / 15 - ascension
        if equation > 12 { equation -= 24 } else if equation < -12 { equation += 24 }
        return (asin(sin(tilt) * sin(longitude)) * 180 / .pi, equation)
    }

    private static func sin(_ degrees: Double) -> Double { Foundation.sin(degrees * .pi / 180) }
    private static func cos(_ degrees: Double) -> Double { Foundation.cos(degrees * .pi / 180) }
    private static func wrap(_ value: Double, _ limit: Double) -> Double {
        let rest = value.truncatingRemainder(dividingBy: limit)
        return rest < 0 ? rest + limit : rest
    }
}
