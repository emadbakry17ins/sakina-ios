import Foundation
import CoreFoundation

/// One device-local setting. An off switch does not discard the five waits.
struct SakinaIqamaSettings: Equatable {
    static let keys = ["Fajr", "Dhuhr", "Asr", "Maghrib", "Isha"]
    static let storageKey = "iqama-settings-v2"
    static let fallbackMinutes = 20

    let enabled: Bool
    let minutes: [String: Int]

    static func fromLegacy(_ value: Int) -> Self {
        let value = min(60, max(0, value))
        return .init(enabled: value > 0, minutes: Dictionary(uniqueKeysWithValues:
            keys.map { ($0, value == 0 ? fallbackMinutes : value) }))
    }

    /// Requires an exact, complete payload, never coerces bool/strings/fractions.
    init?(payload: Any?) {
        guard let payload = payload as? [String: Any], payload.count == 2,
              let flag = payload["enabled"] as? NSNumber,
              CFGetTypeID(flag) == CFBooleanGetTypeID(),
              let raw = payload["minutes"] as? [String: Any],
              raw.count == Self.keys.count else { return nil }
        var parsed: [String: Int] = [:]
        for key in Self.keys {
            guard let n = raw[key] as? NSNumber,
                  CFGetTypeID(n) != CFBooleanGetTypeID() else { return nil }
            let v = n.doubleValue
            guard (1.0...60.0).contains(v), v.rounded(.towardZero) == v else { return nil }
            parsed[key] = Int(v)
        }
        self.init(enabled: flag.boolValue, minutes: parsed)
    }

    private init(enabled: Bool, minutes: [String: Int]) {
        self.enabled = enabled
        self.minutes = minutes
    }

    var payload: [String: Any] { ["enabled": enabled, "minutes": minutes] }
    var uniformMinutes: Int? {
        guard let first = minutes[Self.keys[0]],
              minutes.values.allSatisfy({ $0 == first }) else { return nil }
        return first
    }
    var compatibleScalar: Int { enabled ? uniformMinutes ?? 0 : 0 }

    func applyingLegacy(_ value: Int) -> Self? {
        if value == 0 { return .init(enabled: false, minutes: minutes) }
        // A cached old page cannot truthfully show distinct values, so a
        // scalar write must never discard them. Uniform legacy use still works.
        guard uniformMinutes != nil else { return nil }
        return Self.fromLegacy(value)
    }

    func activeMinutes(adhanMaster: Bool, prayers: Set<String>) -> [String: Int] {
        guard enabled, adhanMaster else { return [:] }
        return minutes.filter { prayers.contains($0.key) }
    }

    static func futureFire(adhanAt: Date, minutes: Int, now: Date) -> Date? {
        guard (1...60).contains(minutes) else { return nil }
        let fire = adhanAt.addingTimeInterval(TimeInterval(minutes * 60))
        return fire > now ? fire : nil
    }
}

struct SakinaNotificationBudget {
    static let pendingCap = 64
    static let entryBudget = pendingCap - 2 // horizon warning and user-tapped test
    var prayerDays = 0
    var extraPrayerEvents = 0
    var taskDays = 0
    var extraTaskEvents = 0
    var iqamaSlots = 0
    var extraIqamaPrayers = 0
    var prayerHorizon: Int { prayerDays + (extraPrayerEvents > 0 ? 1 : 0) }

    /// Each full prayer day allocates Adhan, early reminders and Iqama
    /// together. Earlier days win over the distant tail. With Iqama off,
    /// the allocation is the same as the previous scheduler.
    static func allocate(fixed: Int, prayerPerDay: Int, taskPerDay: Int,
                         iqamaPerDay: Int, basePrayerDays: Int,
                         baseTaskDays: Int = 3) -> Self {
        let iqamaPerDay = prayerPerDay > 0 ? iqamaPerDay : 0
        let allPrayerPerDay = prayerPerDay + iqamaPerDay
        var left = max(0, entryBudget - fixed)
        var out = Self()
        for day in 0..<max(basePrayerDays, baseTaskDays) {
            if day < basePrayerDays, allPrayerPerDay > 0,
               out.prayerDays == day, left >= allPrayerPerDay {
                out.prayerDays += 1
                out.iqamaSlots += iqamaPerDay
                left -= allPrayerPerDay
            }
            if day < baseTaskDays, taskPerDay > 0,
               out.taskDays == day, left >= taskPerDay {
                out.taskDays += 1
                left -= taskPerDay
            }
        }
        if out.prayerDays < basePrayerDays, prayerPerDay > 0, left > 0 {
            if iqamaPerDay > 0 {
                let nonIqamaPerPrayer = prayerPerDay / iqamaPerDay
                out.extraIqamaPrayers = min(iqamaPerDay, left / (nonIqamaPerPrayer + 1))
                out.iqamaSlots += out.extraIqamaPrayers
                left -= out.extraIqamaPrayers
            }
            out.extraPrayerEvents = min(left, prayerPerDay)
            left -= out.extraPrayerEvents
        }
        if out.taskDays < baseTaskDays, taskPerDay > 0, left > 0 {
            out.extraTaskEvents = min(left, taskPerDay)
            left -= out.extraTaskEvents
        }
        if iqamaPerDay > 0 { out.iqamaSlots += left }
        return out
    }

    func actualIqamaLimit(nonIqamaCount: Int) -> Int {
        min(iqamaSlots, max(0, Self.pendingCap - nonIqamaCount))
    }
}
