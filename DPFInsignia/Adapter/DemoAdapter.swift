import Foundation

/// Udawany adapter i udawana Insignia. Służy do trybu pokazowego i do testów:
/// odpowiada dokładnie takim tekstem, jaki przysyła prawdziwy ELM327.
@MainActor
final class DemoAdapter: ELMTransport {

    struct Car {
        var codes: EngineCodes = .older
        var ignition = true
        var soot = 78
        var km = 262
        var progress = 0        // 0–255
        var burning = false
        var temperature = 236.0
        var rpm = 1850
        var speed = 88
        var volts = 14.3
    }

    var onReceive: ((String) -> Void)?
    var car = Car()
    /// Ustawiane w testach, żeby sprawdzić dziwne zachowania adaptera.
    var override: ((String) -> String?)?
    private(set) var log: [String] = []

    private let story: Bool
    private let delay: Double
    private let startedAt = Date()

    /// `story` = true odtwarza w kółko przykładową jazdę z wypalaniem.
    init(story: Bool = false, delay: Double = 0.015) {
        self.story = story
        self.delay = delay
    }

    func useNextChannel() -> Bool { false }

    func send(_ text: String) {
        let command = text.trimmingCharacters(in: .whitespacesAndNewlines)
        log.append(command)
        if story { advanceStory() }
        let reply = (override?(command) ?? answer(command)) + "\r\r>"
        Task { @MainActor [weak self, delay] in
            if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
            // Bluetooth dzieli tekst na kawałki po 20 znaków.
            var rest = Substring(reply)
            while !rest.isEmpty {
                self?.onReceive?(String(rest.prefix(20)))
                rest = rest.dropFirst(20)
            }
        }
    }

    // MARK: - Odpowiedzi

    private func answer(_ command: String) -> String {
        if command == "ATZ" { return "\r\rELM327 v2.2" }
        if command == "ATI" { return "ELM327 v2.2" }
        if command == "ATRV" { return String(format: "%.1fV", car.ignition ? car.volts : 12.3) }
        if command == "ATDPN" { return "6" }
        if command.hasPrefix("AT") { return "OK" }
        guard car.ignition else { return "NO DATA" }

        let request = ELMParser.bytes(fromHex: command)
        guard let service = request.first else { return "?" }
        guard let data = value(command) else { return Self.frames([0x7F, service, 0x31]) }
        return Self.frames([service + 0x40] + request.dropFirst() + data)
    }

    private func value(_ request: String) -> [UInt8]? {
        let heat = UInt16((car.temperature + 40) * 10)
        let after = UInt16((car.temperature * 0.86 + 40) * 10)
        switch request {
        case "0100": return [0x98, 0x3B, 0x80, 0x13]
        case "010C": return Self.word(car.rpm * 4)
        case "010D": return [UInt8(car.speed)]
        case "0105": return [130]
        case "017A": return [0x01] + Self.word(car.burning ? 310 : 185) + [0, 0, 0, 0]
        case "017C": return [0x03] + Self.word(Int(heat)) + Self.word(Int(after)) + [0, 0, 0, 0]
        default: break
        }
        switch (car.codes, request) {
        case (.older, "223274"): return [UInt8(car.progress)]
        case (.older, "223275"): return [UInt8(car.soot)]
        case (.older, "223276"): return [0x02, 0x3A, 0x5C]
        case (.older, "223277"): return [0] + Self.word(car.km)
        case (.older, "223278"): return [0] + Self.word(341)
        case (.older, "223279"): return [130]
        case (.older, "22327A"): return Self.word(780)
        case (.older, "223047"): return Self.word(4)
        case (.newer, "22336A"): return [UInt8(car.soot)]
        case (.newer, "223039"): return Self.word(car.km)
        case (.newer, "2220FA"): return [car.burning ? 1 : 0]
        case (.newer, "2220F8"): return Self.word(6400)
        default: return nil
        }
    }

    private static func word(_ value: Int) -> [UInt8] { [UInt8(value >> 8 & 0xFF), UInt8(value & 0xFF)] }

    /// Pakuje bajty w ramki CAN tak, jak pokazuje je ELM327 z nagłówkami i bez spacji.
    static func frames(_ bytes: [UInt8]) -> String {
        func hex(_ data: [UInt8]) -> String { data.map { String(format: "%02X", $0) }.joined() }
        func pad(_ data: [UInt8]) -> [UInt8] { data + Array(repeating: 0xAA, count: max(0, 8 - data.count)) }
        if bytes.count <= 7 { return "7E8" + hex(pad([UInt8(bytes.count)] + bytes)) }
        var lines = ["7E8" + hex([0x10 | UInt8(bytes.count >> 8), UInt8(bytes.count & 0xFF)] + bytes.prefix(6))]
        var rest = Array(bytes.dropFirst(6))
        var number: UInt8 = 1
        while !rest.isEmpty {
            lines.append("7E8" + hex(pad([0x20 | number & 0x0F] + rest.prefix(7))))
            rest = Array(rest.dropFirst(7))
            number += 1
        }
        return lines.joined(separator: "\r")
    }

    // MARK: - Przykładowa jazda (90 sekund, potem od nowa)

    private func advanceStory() {
        let t = Date().timeIntervalSince(startedAt).truncatingRemainder(dividingBy: 90)
        car.speed = 88 + Int(6 * sin(t / 4))
        car.rpm = 1850 + Int(120 * sin(t / 3))
        switch t {
        case ..<14:
            car.burning = false
            car.progress = 0
            car.soot = 78 + Int(t / 4)
            car.km = 262 + Int(t / 3)
            car.temperature = 236 + 4 * sin(t / 5)
        case ..<62:
            let part = (t - 14) / 48
            car.burning = true
            car.progress = max(1, Int(part * 254))
            car.soot = 81 - Int(part * 60)
            car.temperature = min(618, 260 + part * 1500) + 6 * sin(t)
        default:
            car.burning = false
            car.progress = 0
            car.soot = 21
            car.km = Int((t - 62) / 4)
            car.temperature = max(240, 600 - (t - 62) * 22)
        }
    }
}
