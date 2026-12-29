import Foundation
import WidgetKit

/// The line the Sakina lock-screen widget draws: either a sentence the owner
/// typed in the app's settings, or a rotating dhikr from the collection the
/// site already serves.
///
/// Curation rule (Emad, Dec 29): general-purpose adhkar only — nothing tied to
/// a situation or a place. Situational adhkar (entering the toilet, putting on
/// clothes, riding or travelling, entering a mosque or a market, food,
/// marriage, sleep and dreams, rain and wind, illness and the dead, sneezing,
/// gatherings, Hajj) and condition-triggered duas (worry, grief, anger, fright,
/// pain) are deliberately absent. Every text below is quoted from Hisn
/// al-Muslim as the site serves it; nothing is composed here.
enum SakinaLockLine {
    static let modeKey = "lock-line-mode-v1"
    static let textKey = "lock-line-text-v1"
    static let maxLength = 200
    static let modes = ["rotate", "custom", "off"]
    /// How long one dhikr stays on the lock screen.
    static let step: TimeInterval = 1800

    static let pool: [String] = [
        "سبحان الله وبحمده، سبحان الله العظيم",
        "سبحان الله والحمد لله ولا إله إلا الله والله أكبر",
        "لا إله إلا الله وحده لا شريك له، له الملك وله الحمد وهو على كل شيء قدير",
        "أستغفر الله وأتوب إليه",
        "اللهم صلِّ على محمد وعلى آل محمد",
        "لا حول ولا قوة إلا بالله",
        "سبحان الله",
        "الحمد لله",
        "لا إله إلا الله",
        "الله أكبر",
        "اللهم إني أسألك العفو والعافية",
    ]

    static var mode: String {
        let stored = SakinaShared.defaults.string(forKey: modeKey) ?? "rotate"
        return modes.contains(stored) ? stored : "rotate"
    }

    static var customText: String {
        (SakinaShared.defaults.string(forKey: textKey) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Persist what changed and refresh only the widgets that draw the line.
    static func update(mode newMode: String?, text: String?) {
        if let newMode {
            SakinaShared.defaults.set(modes.contains(newMode) ? newMode : "rotate",
                                      forKey: modeKey)
        }
        if let text {
            let capped = String(text.prefix(maxLength))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            SakinaShared.defaults.set(capped, forKey: textKey)
        }
        // Every widget that draws the line, so a change shows at once
        // instead of waiting for the next prayer-time reload.
        SakinaWidgetKinds.reload([SakinaWidgetKinds.nextPrayer,
                                  SakinaWidgetKinds.combined,
                                  SakinaWidgetKinds.prayerAdhan,
                                  SakinaWidgetKinds.lockLine])
    }

    /// One dhikr per step, chosen from the clock so the app, the widget and any
    /// future Android widget agree with no synchronisation at all.
    static func dhikr(at date: Date = Date()) -> String? {
        guard !pool.isEmpty else { return nil }
        let slot = Int(floor(date.timeIntervalSince1970 / step))
        return pool[((slot % pool.count) + pool.count) % pool.count]
    }

    /// What the widget draws right now, or nil when the line is off.
    static func line(at date: Date = Date()) -> String? {
        switch mode {
        case "off":
            return nil
        case "custom":
            let typed = customText
            return typed.isEmpty ? dhikr(at: date) : typed
        default:
            return dhikr(at: date)
        }
    }
}
