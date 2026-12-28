import SwiftUI

/// Kolory wzięte z samego filtra: popiół, ceramika i żar.
enum Theme {
    static let night = Color(red: 0.055, green: 0.063, blue: 0.067)
    static let ceramic = Color(red: 0.914, green: 0.898, blue: 0.855)
    static let ash = Color(red: 0.612, green: 0.631, blue: 0.624)
    static let line = Color.white.opacity(0.10)
    static let ember = Color(red: 1.0, green: 0.478, blue: 0.184)
    static let amber = Color(red: 0.965, green: 0.733, blue: 0.259)
}

enum Format {
    private static let polish = Locale(identifier: "pl_PL")

    /// Na przykład „22 gru 2026, 04:38”.
    static func dateAndTime(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: polish))
    }

    static func time(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: polish))
    }

    static func whole(_ value: Double?, _ unit: String) -> String {
        guard let value else { return "–" }
        return "\(Int(value.rounded()).formatted(.number.locale(polish)))\u{00A0}\(unit)"
    }

    static func decimal(_ value: Double?, _ unit: String, digits: Int) -> String {
        guard let value else { return "–" }
        return "\(value.formatted(.number.precision(.fractionLength(digits)).locale(polish)))\u{00A0}\(unit)"
    }

    static func minutes(_ seconds: Double) -> String {
        let minutes = Int((seconds / 60).rounded())
        return minutes < 1 ? "poniżej minuty" : "\(minutes) min"
    }
}
