import Foundation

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

    /// Follow the cached Fajr time of the current city. Called whenever the app
    /// (re)schedules its notifications, so the alarm keeps up with the daily
    /// Fajr shift; a weekly repeat carries it between app launches.
    static func sync() {
        guard SakinaNotify.adhanOn("fajr") else { cancel(); return }
        let context = PrayerContext.current
        guard let cached = PrayerScheduler.cachedTimings(date: Date(),
                                                        context: context),
              let raw = cached["Fajr"] else { return }
        let parts = raw.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2,
              (0...23).contains(parts[0]), (0...59).contains(parts[1]) else { return }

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
            time: Alarm.Schedule.Relative.Time(hour: parts[0], minute: parts[1]),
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
            _ = try? await AlarmManager.shared.requestAuthorization()
            _ = try? await AlarmManager.shared.schedule(id: alarmID,
                                                       configuration: configuration)
        }
    }

    static func cancel() {
        Task { try? await AlarmManager.shared.cancel(id: alarmID) }
    }
}
#endif
