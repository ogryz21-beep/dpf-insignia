import Foundation

enum RegenState: String, Codable {
    case none
    /// Auto zgłasza potrzebę wypalania, ale spaliny są jeszcze za chłodne.
    case requested
    /// Brak sygnału ze sterownika, ale temperatura spalin na to wskazuje.
    case likely
    case active

    var isBurning: Bool { self == .likely || self == .active }
}

/// Jeden zapisany przebieg wypalania.
struct RegenRecord: Codable, Identifiable, Equatable {
    enum Outcome: String, Codable {
        case running, completed, interrupted
        /// Odbyło się, gdy aplikacja nie była połączona.
        case unseen
    }

    var id = UUID()
    var start: Date
    var end: Date?
    var outcome: Outcome = .running
    var sootBefore: Double?
    var sootAfter: Double?
    var kmBefore: Double?
    var peakTemperature: Double?
}

/// Rozpoznaje początek i koniec wypalania na podstawie kolejnych odczytów.
struct RegenTracker {

    enum Change: Equatable {
        case started(RegenRecord)
        case finished(RegenRecord)
        case unseen(RegenRecord)
    }

    private(set) var state: RegenState = .none
    private(set) var current: RegenRecord?

    private var burningStreak = 0
    private var calmStreak = 0
    private var maxProgress = 0.0
    private var lastKm: Double?
    private var lastEnd: Date?

    init(lastKm: Double? = nil, lastEnd: Date? = nil) {
        self.lastKm = lastKm
        self.lastEnd = lastEnd
    }

    /// Właściwe wypalanie sadzy zaczyna się przy około 580–600 °C.
    static let burnStarts = 550.0
    static let burnEnds = 450.0

    static func classify(_ reading: Reading, burning: Bool) -> RegenState {
        let temperature = reading.exhaustTemperature
        let cold = temperature.map { $0 < 350 } ?? false

        if let progress = reading[.regenProgress], progress > 0 {
            // Pełne 100% przy zimnym filtrze to błędny odczyt, a nie wypalanie.
            return progress > 99.9 && cold && !burning ? .none : .active
        }
        if reading[.standardRegenFlag] == 1 { return .active }
        if reading[.regenFlag] == 1 {
            // Ten sygnał bywa opisywany jako „wypalanie potrzebne”, więc sprawdzamy temperaturę.
            return cold && !burning ? .requested : .active
        }
        if reading[.regenProgress] == nil, let temperature,
           temperature >= (burning ? burnEnds : burnStarts) {
            return .likely
        }
        return .none
    }

    mutating func update(_ reading: Reading) -> [Change] {
        var changes: [Change] = []
        let now = reading.date
        let seen = Self.classify(reading, burning: current != nil)
        let engineStopped = reading[.rpm] == 0

        if seen.isBurning && !engineStopped {
            burningStreak += 1
            calmStreak = 0
        } else {
            burningStreak = 0
            calmStreak += 1
        }
        maxProgress = max(maxProgress, reading[.regenProgress] ?? 0)

        if current == nil {
            if let km = reading[.kmSinceRegen], let before = lastKm, km + 5 < before, !endedRecently(now) {
                changes.append(.unseen(RegenRecord(start: now, end: now, outcome: .unseen, kmBefore: before)))
                lastEnd = now
            }
            if burningStreak >= 2 {
                let record = RegenRecord(start: now, sootBefore: reading[.soot],
                                         kmBefore: reading[.kmSinceRegen] ?? lastKm,
                                         peakTemperature: reading.exhaustTemperature)
                current = record
                maxProgress = reading[.regenProgress] ?? 0
                changes.append(.started(record))
            }
        } else {
            if let temperature = reading.exhaustTemperature {
                let peak = max(current?.peakTemperature ?? temperature, temperature)
                current?.peakTemperature = peak
            }
            if calmStreak >= 3 { changes += finish(reading, engineStopped: engineStopped) }
        }

        state = current != nil ? (seen.isBurning ? seen : (state.isBurning ? state : .active)) : (seen == .requested ? .requested : .none)
        if let km = reading[.kmSinceRegen] { lastKm = km }
        return changes
    }

    /// Zapłon wyłączony albo połączenie zerwane.
    mutating func engineGone(_ reading: Reading) -> [Change] {
        defer { state = .none; burningStreak = 0; calmStreak = 0 }
        guard current != nil else { return [] }
        return finish(reading, engineStopped: true)
    }

    private mutating func finish(_ reading: Reading, engineStopped: Bool) -> [Change] {
        guard var record = current else { return [] }
        let kmDropped = zip2(record.kmBefore, reading[.kmSinceRegen]).map { $1 + 5 < $0 } ?? false
        let sootDropped = zip2(record.sootBefore, reading[.soot]).map { $0 - $1 >= 15 } ?? false
        let done = kmDropped || maxProgress >= 90 || (sootDropped && !engineStopped)

        record.end = reading.date
        record.sootAfter = reading[.soot]
        record.outcome = done ? .completed : .interrupted
        current = nil
        burningStreak = 0
        lastEnd = reading.date
        return [.finished(record)]
    }

    private func endedRecently(_ now: Date) -> Bool {
        lastEnd.map { now.timeIntervalSince($0) < 45 * 60 } ?? false
    }

    private func zip2(_ a: Double?, _ b: Double?) -> (Double, Double)? {
        guard let a, let b else { return nil }
        return (a, b)
    }
}

enum Forecast {
    /// Szacunek: ile kilometrów zostało do następnego wypalania.
    static func kmLeft(_ reading: Reading, history: [RegenRecord]) -> Double? {
        guard let since = reading[.kmSinceRegen] else { return nil }
        let recent = history.filter { $0.outcome == .completed || $0.outcome == .unseen }
            .compactMap(\.kmBefore).filter { $0 > 20 }.prefix(5)
        let average = reading[.kmBetweenRegens] ?? (recent.isEmpty ? nil : recent.reduce(0, +) / Double(recent.count))
        guard let average, average > 20, average < 5000 else { return nil }
        return max(0, average - since)
    }
}
