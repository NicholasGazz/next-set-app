import Foundation

extension Locale {
    /// Australian English, whatever the phone's region is. The phone's 12 or 24-hour clock still applies.
    static let australian: Locale = {
        var parts = Locale.Components(identifier: "en_AU")
        parts.hourCycle = Locale.current.hourCycle
        return Locale(components: parts)
    }()
}

/// `date.formatted()` follows the phone's region, not the app's language, so an American phone read
/// "December 22". Every date the app writes uses one of these instead.
extension FormatStyle where Self == Date.FormatStyle {
    static var australian: Date.FormatStyle { Date.FormatStyle(locale: .australian) }

    static func australian(_ date: Date.FormatStyle.DateStyle, _ time: Date.FormatStyle.TimeStyle) -> Date.FormatStyle {
        Date.FormatStyle(date: date, time: time, locale: .australian)
    }
}
