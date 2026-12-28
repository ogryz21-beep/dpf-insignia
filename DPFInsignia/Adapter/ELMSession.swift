import Foundation

/// Cokolwiek, co potrafi przesłać tekst do adaptera i z powrotem:
/// prawdziwy Bluetooth albo adapter udawany w trybie pokazowym.
@MainActor
protocol ELMTransport: AnyObject {
    var onReceive: ((String) -> Void)? { get set }
    func send(_ text: String)
    /// Niektóre adaptery mają kilka kanałów. Zwraca false, gdy nie ma już kolejnego.
    func useNextChannel() -> Bool
}

/// Rozmowa z adapterem: wysyła jedno polecenie i czeka na znak zachęty „>”.
@MainActor
final class ELMSession {

    enum Failure: Error { case timeout, closed, busy }

    private let transport: ELMTransport
    private let limitsWaiting: Bool
    private var buffer = ""
    private var waiting: CheckedContinuation<String, Error>?
    private var ticket = 0
    private(set) var timeoutsInRow = 0

    /// Podgląd rozmowy dla skanu diagnostycznego.
    var onExchange: ((_ command: String, _ answer: String) -> Void)?

    /// `limitsWaiting` = false wyłącza limit czasu na odpowiedź. Używane tylko w testach.
    init(transport: ELMTransport, limitsWaiting: Bool = true) {
        self.transport = transport
        self.limitsWaiting = limitsWaiting
        transport.onReceive = { [weak self] text in self?.receive(text) }
    }

    @discardableResult
    func send(_ command: String, timeout: Double = 4) async throws -> String {
        guard waiting == nil else { throw Failure.busy }
        buffer = ""
        ticket += 1
        let mine = ticket

        let timer = !limitsWaiting ? nil : Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.expire(mine)
        }
        defer { timer?.cancel() }

        do {
            let answer = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<String, Error>) in
                waiting = continuation
                transport.send(command + "\r")
            }
            timeoutsInRow = 0
            onExchange?(command, answer)
            return answer
        } catch {
            onExchange?(command, "(brak odpowiedzi)")
            throw error
        }
    }

    /// Przygotowuje adapter do rozmowy ze sterownikiem silnika Opla.
    func prepare() async throws {
        try await send("ATZ", timeout: 6)
        // E0: bez echa, L0: bez dodatkowych linii, S0: bez spacji, H1: z nagłówkami,
        // SP6: magistrala CAN 11 bitów 500 kb/s, SH/CRA: pytamy silnik (7E0), słuchamy silnika (7E8).
        for command in ["ATE0", "ATL0", "ATS0", "ATH1", "ATAT1", "ATSP6", "ATSH7E0", "ATCRA7E8"] {
            try await send(command)
        }
    }

    func ask(_ request: String) async throws -> ELMParser.Answer {
        ELMParser.parse(try await send(request), request: request)
    }

    func voltage() async throws -> Double? {
        ELMParser.voltage(from: try await send("ATRV"))
    }

    func close() {
        waiting?.resume(throwing: Failure.closed)
        waiting = nil
        buffer = ""
    }

    private func receive(_ text: String) {
        guard waiting != nil else { return }
        buffer += text
        guard let end = buffer.firstIndex(of: ">") else { return }
        let answer = String(buffer[..<end])
        buffer = ""
        waiting?.resume(returning: answer)
        waiting = nil
    }

    private func expire(_ expired: Int) {
        guard expired == ticket, waiting != nil else { return }
        timeoutsInRow += 1
        waiting?.resume(throwing: Failure.timeout)
        waiting = nil
        buffer = ""
    }
}
