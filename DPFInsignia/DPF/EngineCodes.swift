import Foundation

/// Jedno pytanie do sterownika i sposób odczytania odpowiedzi.
struct Query: Equatable {
    let request: String
    /// Rzadkie pytania zadajemy co kilka obiegów, bo te wartości zmieniają się powoli.
    let rare: Bool
    let decode: ([UInt8]) -> [Metric: Double]

    init(_ request: String, rare: Bool = false, decode: @escaping ([UInt8]) -> [Metric: Double]) {
        self.request = request
        self.rare = rare
        self.decode = decode
    }

    static func == (a: Query, b: Query) -> Bool { a.request == b.request }

    /// Prosta wartość: jeden wynik z całej odpowiedzi. nil oznacza „brak sensownych danych”.
    static func single(_ request: String, _ metric: Metric, rare: Bool = false,
                       _ formula: @escaping ([UInt8]) -> Double?) -> Query {
        Query(request, rare: rare) { bytes in
            guard !bytes.isEmpty, let value = formula(bytes) else { return [:] }
            return [metric: value]
        }
    }
}

/// Zestaw kodów dla danej rodziny silników. Opel nie publikuje tych kodów,
/// pochodzą od kierowców, którzy sprawdzili je w swoich autach (źródła w CZYTAJ-TO.md).
enum EngineCodes: String, CaseIterable, Codable, Identifiable {
    /// Insignia A 2.0 CDTI: A20DT, A20DTH, A20DTJ, A20DTR i pokrewne.
    case older
    /// 1.6 CDTI (B16DT…) i nowsze 2.0 CDTI (B20DTH, D20DTH).
    case newer
    /// Tylko ogólne kody OBD, gdy silnik nie zna żadnego z powyższych.
    case standard

    var id: String { rawValue }

    var title: String {
        switch self {
        case .older: return "2.0 CDTI starsze (A20DT…)"
        case .newer: return "1.6 i 2.0 CDTI nowsze (B16, B20, D20)"
        case .standard: return "Tylko ogólne kody OBD"
        }
    }

    var sootRequest: String? {
        switch self {
        case .older: return "223275"
        case .newer: return "22336A"
        case .standard: return nil
        }
    }

    var queries: [Query] {
        switch self {
        case .older:
            return [
                .single("223274", .regenProgress) { Double($0[0]) * 100 / 255 },
                .single("223275", .soot, Self.percent),
                .single("223277", .kmSinceRegen, rare: true, Self.kilometres),
                .single("223278", .kmBetweenRegens, rare: true, Self.kilometres),
                .single("223276", .kmSinceReplacement, rare: true, Self.kilometres),
                .single("223279", .regenTemperature, rare: true) { $0[0] == 0xFF ? nil : Double($0[0]) * 5 - 40 },
                .single("22327A", .regenDuration, rare: true, Self.word),
                .single("223047", .interruptedRegens, rare: true, Self.word),
            ] + Self.shared
        case .newer:
            return [
                .single("2220FA", .regenFlag) { Double($0[0] & 1) },
                .single("22336A", .soot, Self.percent),
                .single("223039", .kmSinceRegen, rare: true, Self.word),
                .single("2220F8", .regenTemperature, rare: true) { Self.word($0).map { $0 / 10 - 40 } },
            ] + Self.shared
        case .standard:
            return Self.shared
        }
    }

    /// Ogólne kody OBD, wspólne dla wszystkich silników.
    static let shared: [Query] = [
        Query("017C") { b in
            // Bajt A mówi, które czujniki temperatury przy filtrze są w aucie.
            var out: [Metric: Double] = [:]
            if b.count >= 3, b[0] & 1 != 0 { out[.temperatureBefore] = Double(Int(b[1]) << 8 | Int(b[2])) / 10 - 40 }
            if b.count >= 5, b[0] & 2 != 0 { out[.temperatureAfter] = Double(Int(b[3]) << 8 | Int(b[4])) / 10 - 40 }
            return out
        },
        Query("018B") { b in
            var out: [Metric: Double] = [:]
            if b.count >= 2, b[0] & 1 != 0 { out[.standardRegenFlag] = Double(b[1] & 1) }
            if b.count >= 7, b[0] & 0x40 != 0 {
                let km = Int(b[5]) << 8 | Int(b[6])
                if km > 0, km < 0xFFFF { out[.kmBetweenRegens] = Double(km) }
            }
            return out
        },
        Query("017A") { b in
            guard b.count >= 3, b[0] & 1 != 0 else { return [:] }
            return [.pressure: Double(Int16(bitPattern: UInt16(b[1]) << 8 | UInt16(b[2]))) / 100]
        },
        Query("010C") { b in b.count >= 2 ? [.rpm: Double(Int(b[0]) << 8 | Int(b[1])) / 4] : [:] },
        Query("010D") { b in b.isEmpty ? [:] : [.speed: Double(b[0])] },
        Query("0105", rare: true) { b in b.isEmpty ? [:] : [.coolant: Double(b[0]) - 40] },
    ]

    // MARK: - Wzory

    /// 255 to typowa wartość „brak danych”.
    private static func percent(_ b: [UInt8]) -> Double? { b[0] == 0xFF ? nil : Double(b[0]) }

    private static func word(_ b: [UInt8]) -> Double? {
        guard b.count >= 2 else { return nil }
        let value = Int(b[0]) << 8 | Int(b[1])
        return value == 0xFFFF ? nil : Double(value)
    }

    private static func kilometres(_ b: [UInt8]) -> Double? {
        guard b.count >= 3 else { return word(b) }
        let value = Int(b[0]) << 16 | Int(b[1]) << 8 | Int(b[2])
        return value == 0xFFFFFF ? nil : Double(value)
    }
}
