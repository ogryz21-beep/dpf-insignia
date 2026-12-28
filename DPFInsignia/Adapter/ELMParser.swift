import Foundation

/// Zamienia tekst z adaptera ELM327 na bajty odpowiedzi sterownika silnika.
///
/// Adapter pracuje z włączonymi nagłówkami (ATH1) i bez spacji (ATS0),
/// więc odpowiedź wygląda na przykład tak: `7E8046232754F`
/// (7E8 = sterownik silnika, 04 = długość, 62 32 75 = potwierdzenie kodu, 4F = wartość).
enum ELMParser {

    enum Answer: Equatable {
        /// Same dane, już bez potwierdzenia kodu.
        case data([UInt8])
        /// Sterownik odpowiedział, że nie zna tego kodu lub nie może go teraz podać.
        case refused(UInt8)
        /// Sterownik milczy, zwykle dlatego, że zapłon jest wyłączony.
        case silent
        /// Adapter zgłosił błąd połączenia z autem.
        case problem(String)
    }

    private static let problems: [(marker: String, text: String)] = [
        ("UNABLETOCONNECT", "UNABLE TO CONNECT"),
        ("CANERROR", "CAN ERROR"),
        ("BUSERROR", "BUS ERROR"),
        ("BUSBUSY", "BUS BUSY"),
        ("BUSINIT", "BUS INIT"),
        ("BUFFERFULL", "BUFFER FULL"),
        ("STOPPED", "STOPPED"),
        ("LVRESET", "LV RESET"),
        ("RXERROR", "RX ERROR"),
        ("DATAERROR", "DATA ERROR"),
        ("FBERROR", "FB ERROR"),
    ]

    /// `request` to wysłane zapytanie w zapisie szesnastkowym, np. "223275" albo "017C".
    static func parse(_ raw: String, request: String) -> Answer {
        let requestBytes = bytes(fromHex: request)
        guard let service = requestBytes.first else { return .problem("Puste zapytanie") }
        let expected = [service &+ 0x40] + requestBytes.dropFirst()

        let lines = cleanLines(raw)
        var refusal: UInt8?

        for message in messages(from: lines) {
            if message.starts(with: expected) {
                return .data(Array(message.dropFirst(expected.count)))
            }
            // 7F <usługa> 78 znaczy „poczekaj, zaraz odpowiem”, więc to jeszcze nie odmowa.
            if message.count >= 3, message[0] == 0x7F, message[1] == service, message[2] != 0x78 {
                refusal = message[2]
            }
        }
        if let refusal { return .refused(refusal) }

        for line in lines {
            if let problem = problems.first(where: { line.contains($0.marker) }) {
                return .problem(problem.text)
            }
        }
        return .silent
    }

    /// Napięcie z polecenia ATRV, np. "14.2V".
    static func voltage(from raw: String) -> Double? {
        for line in cleanLines(raw) where line.hasSuffix("V") {
            if let value = Double(line.dropLast()), (5...20).contains(value) { return value }
        }
        return nil
    }

    // MARK: - Szczegóły

    static func cleanLines(_ raw: String) -> [String] {
        raw.uppercased()
            .split(whereSeparator: { $0 == "\r" || $0 == "\n" || $0 == ">" || $0 == "\r\n" })
            .map { $0.filter { !$0.isWhitespace && $0 != "\0" } }
            .filter { !$0.isEmpty }
    }

    static func bytes(fromHex hex: String) -> [UInt8] {
        let digits = hex.compactMap { $0.hexDigitValue }
        return stride(from: 0, to: digits.count - 1, by: 2).map { UInt8(digits[$0] * 16 + digits[$0 + 1]) }
    }

    /// Skleja ramki CAN w pełne wiadomości. Dłuższe odpowiedzi przychodzą w kilku liniach.
    private static func messages(from lines: [String]) -> [[UInt8]] {
        var complete: [[UInt8]] = []
        var long: [UInt8] = []
        var longLength = 0

        for line in lines {
            guard let frame = engineFrame(line), let first = frame.first else { continue }
            switch first >> 4 {
            case 0:
                let length = Int(first & 0x0F)
                guard length > 0, frame.count > length else { continue }
                complete.append(Array(frame[1...length]))
            case 1:
                guard frame.count >= 2 else { continue }
                longLength = Int(first & 0x0F) << 8 | Int(frame[1])
                long = Array(frame.dropFirst(2))
            case 2:
                guard longLength > 0 else { continue }
                long += frame.dropFirst()
            default:
                continue
            }
            if longLength > 0, long.count >= longLength {
                complete.append(Array(long.prefix(longLength)))
                long = []
                longLength = 0
            }
        }
        return complete
    }

    /// Zwraca bajty ramki, ale tylko od sterownika silnika (7E8).
    private static func engineFrame(_ line: String) -> [UInt8]? {
        guard line.hasPrefix("7E8"), line.count >= 5, line.allSatisfy(\.isHexDigit) else { return nil }
        return bytes(fromHex: String(line.dropFirst(3)))
    }
}
