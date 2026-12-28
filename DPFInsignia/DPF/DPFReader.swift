import Foundation

/// Główna pętla: przygotowuje adapter, czeka na zapłon, rozpoznaje silnik i czyta dane.
@MainActor
final class DPFReader {

    enum Phase: Equatable {
        case preparing          // rozmowa z samym adapterem
        case waitingForIgnition // adapter działa, silnik milczy
        case detecting          // sprawdzamy, jakie kody zna silnik
        case live(EngineCodes)
        case adapterSilent      // Bluetooth jest, ale adapter nie odpowiada
        case resting            // auto stoi, więc przestaliśmy pytać, żeby nie zużywać akumulatora
    }

    struct Options {
        var preferred: EngineCodes?
        /// true = używaj tylko `preferred`, bez rozpoznawania.
        var locked = false
        var limitsWaiting = true
        var isForeground: @MainActor () -> Bool = { true }
        var pause: @MainActor (Double) async -> Void = { seconds in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
        }
    }

    var onPhase: ((Phase) -> Void)?
    var onReading: ((Reading) -> Void)?
    var onAdapterReady: (() -> Void)?

    private let session: ELMSession
    private let transport: ELMTransport
    private let options: Options

    private var values: [Metric: Double] = [:]
    private var sootWindow: [Double] = []
    private var misses: [String: Int] = [:]
    private var scanRequest: (([String]) -> Void)?

    private static let rareEvery = 5

    init(transport: ELMTransport, options: Options = Options()) {
        self.transport = transport
        self.options = options
        session = ELMSession(transport: transport, limitsWaiting: options.limitsWaiting)
    }

    func close() { session.close() }

    /// Prosi pętlę o jednorazowy skan wszystkich znanych kodów.
    func requestScan(_ completion: @escaping ([String]) -> Void) { scanRequest = completion }

    func run() async {
        onPhase?(.preparing)
        do {
            try await session.prepare()
        } catch {
            guard !Task.isCancelled else { return }
            // Ten kanał milczy. Jeśli adapter ma drugi, Bluetooth zgłosi gotowość ponownie.
            if !transport.useNextChannel() { onPhase?(.adapterSilent) }
            return
        }
        onAdapterReady?()

        while !Task.isCancelled {
            guard await waitForEngine() else { return }
            onPhase?(.detecting)
            let codes = await detectCodes()
            guard !Task.isCancelled else { return }
            onPhase?(.live(codes))
            await poll(codes)
            guard !Task.isCancelled else { return }
            onPhase?(.waitingForIgnition)
        }
    }

    // MARK: - Czekanie na zapłon

    /// Przy wyłączonym zapłonie pytamy głównie sam adapter o napięcie,
    /// żeby nie wybudzać elektroniki auta i nie rozładowywać akumulatora.
    private func waitForEngine() async -> Bool {
        var round = 0
        var backgroundRounds = 0
        while !Task.isCancelled {
            await runScanIfNeeded()
            let voltage = try? await session.voltage()
            let foreground = options.isForeground()
            let charging = (voltage ?? 13) >= 13

            if foreground || charging || round % 6 == 0 {
                if case .data = (try? await session.ask("0100")) ?? .silent { return true }
                onPhase?(backgroundRounds >= 60 && !foreground ? .resting : .waitingForIgnition)
            }
            guard !Task.isCancelled else { return false }
            if session.timeoutsInRow >= 4 {
                onPhase?(.adapterSilent)
                return false
            }

            backgroundRounds = foreground ? 0 : backgroundRounds + 1
            if backgroundRounds >= 60 {
                // Około 10 minut ciszy w tle: przestajemy pytać, dopóki ktoś nie otworzy aplikacji.
                onPhase?(.resting)
                while !Task.isCancelled && !options.isForeground() { await options.pause(20) }
                backgroundRounds = 0
            }
            round += 1
            await options.pause(foreground ? 2 : 10)
        }
        return false
    }

    // MARK: - Rozpoznanie silnika

    private func detectCodes() async -> EngineCodes {
        if options.locked, let preferred = options.preferred { return preferred }
        var order: [EngineCodes] = [.older, .newer]
        if let preferred = options.preferred, let index = order.firstIndex(of: preferred) {
            order.remove(at: index)
            order.insert(preferred, at: 0)
        }
        for codes in order {
            guard let request = codes.sootRequest,
                  let query = codes.queries.first(where: { $0.request == request }) else { continue }
            for _ in 0..<2 {
                guard !Task.isCancelled else { return .standard }
                guard case .data(let bytes) = (try? await session.ask(request)) ?? .silent else { continue }
                if query.decode(bytes)[.soot] != nil { return codes }
                break
            }
        }
        return .standard
    }

    // MARK: - Odczyt

    /// Kończy się, gdy silnik przestaje odpowiadać.
    private func poll(_ codes: EngineCodes) async {
        let queries = codes.queries
        values = [:]
        sootWindow = []
        misses = [:]
        var cycle = 0
        var silentCycles = 0

        while !Task.isCancelled {
            await runScanIfNeeded()
            var answered = false
            let rareTurn = cycle % Self.rareEvery == 0

            for query in queries where rareTurn || !query.rare {
                guard !Task.isCancelled else { return }
                guard misses[query.request, default: 0] < 3 else { continue }
                switch (try? await session.ask(query.request)) ?? .silent {
                case .data(let bytes):
                    answered = true
                    misses[query.request] = 0
                    merge(query.decode(bytes), from: query.request)
                case .refused(let reason):
                    answered = true
                    // 0x22 = „nie w tej chwili”; inne odmowy są trwałe.
                    misses[query.request, default: 0] += reason == 0x22 ? 0 : 3
                case .silent, .problem:
                    if answered { misses[query.request, default: 0] += 1 }
                    // Adapter przestał reagować w ogóle, więc nie ma sensu czekać na resztę pytań.
                    if session.timeoutsInRow >= 3 { return }
                }
            }
            guard !Task.isCancelled else { return }

            if answered {
                silentCycles = 0
                if rareTurn, let voltage = try? await session.voltage() { values[.voltage] = voltage }
                guard !Task.isCancelled else { return }
                onReading?(Reading(values: values, date: Date()))
            } else {
                silentCycles += 1
                if silentCycles >= 2 { return }
            }
            cycle += 1
            await options.pause(options.isForeground() ? 0.5 : 2)
        }
    }

    private func merge(_ new: [Metric: Double], from request: String) {
        for (metric, value) in new {
            if metric == .soot {
                // Kierowcy zgłaszali chwilowe skoki (np. 100% na sekundę), więc bierzemy środkową z pięciu wartości.
                sootWindow.append(value)
                if sootWindow.count > 5 { sootWindow.removeFirst() }
                values[.soot] = sootWindow.sorted()[(sootWindow.count - 1) / 2]
            } else if metric == .kmBetweenRegens, request == "018B", misses["223278"] == 0 {
                // Kod Opla jest dokładniejszy niż ogólny, więc ogólny go nie nadpisuje.
                continue
            } else {
                values[metric] = value
            }
        }
    }

    // MARK: - Skan diagnostyczny

    static let scanRequests = ["0100", "0120", "0140", "0160", "0180", "017A", "017C", "018B",
                               "223273", "223274", "223275", "223276", "223277", "223278", "223279", "22327A", "223047",
                               "22336A", "223039", "2220F2", "2220F3", "2220F4", "2220F5", "2220F6", "2220F8", "2220FA"]

    private func runScanIfNeeded() async {
        guard let completion = scanRequest else { return }
        scanRequest = nil
        var lines: [String] = []
        for command in ["ATI", "ATDPN", "ATRV"] + Self.scanRequests {
            guard !Task.isCancelled else { break }
            let raw = (try? await session.send(command)) ?? "brak odpowiedzi"
            let text = ELMParser.cleanLines(raw).joined(separator: " | ")
            lines.append("\(command) = \(text.isEmpty ? "pusto" : text)")
        }
        completion(lines)
    }
}
