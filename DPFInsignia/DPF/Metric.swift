import Foundation

/// Wszystko, co aplikacja potrafi odczytać z auta.
enum Metric: String, Codable, CaseIterable {
    case soot                // zapełnienie filtra sadzą, %
    case regenProgress       // postęp wypalania, % (0 = nie trwa); starsze 2.0 CDTI
    case regenFlag           // sygnał wypalania 0/1; nowsze silniki
    case standardRegenFlag   // sygnał wypalania 0/1 z ogólnego kodu OBD
    case kmSinceRegen
    case kmSinceReplacement
    case kmBetweenRegens     // średnia ze sterownika
    case regenTemperature    // średnia temperatura podczas wypalania, °C
    case regenDuration       // średni czas wypalania, s
    case interruptedRegens
    case temperatureBefore   // spaliny przed filtrem, °C
    case temperatureAfter    // spaliny za filtrem, °C
    case pressure            // różnica ciśnień na filtrze, kPa
    case rpm
    case speed
    case coolant
    case voltage
}

/// Jeden komplet odczytów.
struct Reading: Codable, Equatable {
    var values: [Metric: Double] = [:]
    var date = Date.distantPast

    subscript(_ metric: Metric) -> Double? { values[metric] }

    var isEmpty: Bool { values[.soot] == nil && values[.kmSinceRegen] == nil }

    /// Najwyższa znana temperatura spalin przy filtrze.
    var exhaustTemperature: Double? {
        [values[.temperatureBefore], values[.temperatureAfter]].compactMap { $0 }.max()
    }

    /// Wartości, które mają sens także po wyłączeniu silnika.
    var lasting: Reading {
        let live: Set<Metric> = [.regenProgress, .regenFlag, .standardRegenFlag, .temperatureBefore,
                                 .temperatureAfter, .pressure, .rpm, .speed, .coolant, .voltage]
        return Reading(values: values.filter { !live.contains($0.key) }, date: date)
    }
}
