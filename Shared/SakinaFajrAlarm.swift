import Foundation
import UserNotifications

/// Fajr alarm settings. They live outside the AlarmKit guard on purpose: the
/// page writes them on any iOS version, and the bridge compiles everywhere.
/// Emad (Dec 29, 3:08 PM): the alarm is its own switch now, independent of the
/// adhan, and it may ring before Fajr by a chosen offset or at a time he picks.
enum SakinaFajrAlarmSettings {
    static let modeKey = "fajr-alarm-mode-v1"       // nil = legacy: follow the Fajr adhan
    static let offsetKey = "fajr-alarm-offset-v1"   // minutes before Fajr
    static let timeKey = "fajr-alarm-time-v1"       // "HH:MM" for the custom mode
    static let modes = ["off", "before", "custom"]
    static let maxOffset = 240

    static var mode: String? {
        let stored = SakinaShared.defaults.string(forKey: modeKey) ?? ""
        return modes.contains(stored) ? stored : nil
    }
    static var offsetMinutes: Int {
        let n = SakinaShared.defaults.object(forKey: offsetKey) as? Int ?? 0
        return min(max(n, 0), maxOffset)
    }
    private static func parse(_ raw: String) -> (hour: Int, minute: Int)? {
        let parts = raw.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2, (0...23).contains(parts[0]),
              (0...59).contains(parts[1]) else { return nil }
        return (parts[0], parts[1])
    }
    static var customTime: (hour: Int, minute: Int)? {
        guard let raw = SakinaShared.defaults.string(forKey: timeKey) else { return nil }
        return parse(raw)
    }
    /// Independent of the adhan switch. With no stored mode the alarm keeps
    /// the behaviour it had before this setting existed: it follows the Fajr
    /// adhan switch.
    static var enabled: Bool {
        switch mode {
        case "off": return false
        case "before", "custom": return true
        default: return SakinaNotify.adhanOn("Fajr")
        }
    }
    static func update(mode newMode: String?, offset: Int?, time: String?) {
        if let newMode, modes.contains(newMode) {
            SakinaShared.defaults.set(newMode, forKey: modeKey)
        }
        if let offset {
            SakinaShared.defaults.set(min(max(offset, 0), maxOffset), forKey: offsetKey)
        }
        if let time {
            let clean = time.trimmingCharacters(in: .whitespaces)
            if clean.isEmpty || parse(clean) != nil {
                SakinaShared.defaults.set(clean, forKey: timeKey)
            }
        }
    }
}

/// Last-resort reminder for the Fajr alarm. AlarmKit rings through silent,
/// but if the person denied the alarm permission nothing would fire at all —
/// so the same time is also scheduled as a time-sensitive notification.
/// It is removed the moment a real alarm is in place, so the two never
/// double-ring.
enum SakinaFajrFallback {
    static let id = "sakina-fajr-fallback"
    static func schedule(hour: Int, minute: Int) {
        let content = UNMutableNotificationContent()
        content.title = "الفجر"
        content.body = "حان وقت صلاة الفجر."
        content.sound = .default
        content.interruptionLevel = .timeSensitive
        var comps = DateComponents()
        comps.hour = hour
        comps.minute = minute
        let trigger = UNCalendarNotificationTrigger(dateMatching: comps,
                                                   repeats: true)
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: id, content: content,
                                  trigger: trigger))
    }
    static func cancel() {
        UNUserNotificationCenter.current()
            .removePendingNotificationRequests(withIdentifiers: [id])
    }
}

#if canImport(AlarmKit)
import AlarmKit
import SwiftUI

/// Fajr alarm that rings through silent and Focus — AlarmKit, iOS 26 and up.
/// Below iOS 26 the existing notification path stays the only Fajr reminder.
/// No AlarmKit entitlement is added on purpose: it is not in the provisioning
/// profile and adding it breaks the device build.
@available(iOS 26.0, *)
struct SakinaFajrAlarmMetadata: AlarmMetadata {
    var city: String = ""
}

@available(iOS 26.0, *)
enum SakinaFajrAlarm {
    /// Stable id: scheduling again replaces the same alarm instead of stacking.
    static let alarmID = UUID(uuidString: "6F1B0A52-9C3E-4E0B-9C21-2B7A5F0C4D11")!

    /// What the last attempt actually did: "scheduled-HH:MM", "denied",
    /// "no-timings", "failed" or "off". The page reads it so the card can
    /// stop claiming «محفوظ في التطبيق» when no alarm exists (Dec 30: the
    /// alarm did not ring and nothing anywhere said so).
    static let statusKey = "fajr-alarm-status-v1"
    static func status() -> String {
        SakinaShared.defaults.string(forKey: statusKey) ?? "unknown"
    }
    private static func note(_ value: String) {
        SakinaShared.defaults.set(value, forKey: statusKey)
    }

    /// Follow the cached Fajr time of the current city. Called whenever the app
    /// (re)schedules its notifications, so the alarm keeps up with the daily
    /// Fajr shift; a weekly repeat carries it between app launches.
    static func sync(retryWithoutCache: Bool = true) {
        guard SakinaFajrAlarmSettings.enabled else { cancel(); note("off"); return }
        // The hour and minute the alarm rings at. Custom mode uses the time he
        // picked; otherwise it is today's Fajr minus the chosen offset, which
        // wraps past midnight when the offset is longer than the night.
        var hour = 0
        var minute = 0
        let context = PrayerContext.current
        if SakinaFajrAlarmSettings.mode == "custom" {
            guard let picked = SakinaFajrAlarmSettings.customTime
            else { cancel(); note("off"); return }
            hour = picked.hour
            minute = picked.minute
        } else {
            // Today's Fajr must be known before anything can be scheduled.
            // It arrives asynchronously from the network, so a cold cache is
            // normal right after setup: fetch it once, then schedule. Never
            // return silently here — that is how the alarm disappeared.
            guard let cached = PrayerScheduler.cachedTimings(date: Date(),
                                                            context: context),
                  let raw = cached["Fajr"] else {
                note("no-timings")
                if retryWithoutCache {
                    PrayerScheduler.fetchTimings(date: Date(),
                                                 context: context) { _ in
                        sync(retryWithoutCache: false)
                    }
                }
                return
            }
            let parts = raw.split(separator: ":").compactMap { Int($0) }
            guard parts.count == 2,
                  (0...23).contains(parts[0]), (0...59).contains(parts[1])
            else { return }
            var total = parts[0] * 60 + parts[1]
                - SakinaFajrAlarmSettings.offsetMinutes
            total = ((total % 1440) + 1440) % 1440
            hour = total / 60
            minute = total % 60
        }

        // AlarmButton has no built-in .stopButton constant in the released
        // SDK (only init(text:textColor:systemImageName:)); the first button
        // of an alert is the stop action, and stopping ends the alarm.
        let stop = AlarmButton(text: "إيقاف", textColor: .white,
                               systemImageName: "stop.fill")
        let presentation = AlarmPresentation(alert: AlarmPresentation.Alert(
            title: "الفجر", stopButton: stop,
            secondaryButton: nil, secondaryButtonBehavior: nil))
        let attributes: AlarmAttributes<SakinaFajrAlarmMetadata> = AlarmAttributes(
            presentation: presentation,
            metadata: SakinaFajrAlarmMetadata(city: context.city),
            tintColor: Color(red: 0.72, green: 0.65, blue: 0.44))
        let schedule = Alarm.Schedule.relative(.init(
            time: Alarm.Schedule.Relative.Time(hour: hour, minute: minute),
            repeats: .weekly([Locale.Weekday.sunday, .monday, .tuesday,
                              .wednesday, .thursday, .friday, .saturday])))
        let configuration: AlarmManager.AlarmConfiguration<SakinaFajrAlarmMetadata> =
            AlarmManager.AlarmConfiguration.alarm(
                schedule: schedule,
                attributes: attributes,
                stopIntent: nil,
                secondaryIntent: nil,
                sound: .default)
        Task {
            let manager = AlarmManager.shared
            if case .notDetermined = manager.authorizationState {
                _ = try? await manager.requestAuthorization()
            }
            guard case .authorized = manager.authorizationState else {
                // Denied (or never granted): AlarmKit refuses every schedule.
                // Say so, and keep a time-sensitive notification on the same
                // time so Fajr is never silent.
                note("denied")
                SakinaFajrFallback.schedule(hour: hour, minute: minute)
                return
            }
            do {
                _ = try await manager.schedule(id: alarmID,
                                               configuration: configuration)
                SakinaFajrFallback.cancel()
                note(String(format: "scheduled-%02d:%02d", hour, minute))
            } catch {
                note("failed")
            }
        }
    }

    static func cancel() {
        Task { try? await AlarmManager.shared.cancel(id: alarmID) }
        SakinaFajrFallback.cancel()
    }

    /// Re-schedule right after new timings land, so a cold cache at setup
    /// time cannot leave the switch on with no alarm behind it.
    static func resyncAfterTimings() {
        guard SakinaFajrAlarmSettings.enabled else { return }
        sync(retryWithoutCache: false)
    }
}
#endif
