import Foundation
import Testing
@testable import DPFInsignia

/// Cała droga: polecenia do adaptera, odpowiedzi w kawałkach, rozpoznanie silnika i odczyt.
@MainActor
struct ReaderTests {

    /// Uruchamia odczyt na udawanym aucie. Testy czekają na zdarzenia, a nie na upływ czasu.
    @MainActor
    private final class Run {
        let adapter = DemoAdapter(delay: 0)
        var phases: [DPFReader.Phase] = []
        var readings: [Reading] = []
        var ready = false

        private var task: Task<Void, Never>?
        private var reader: DPFReader?
        private var waiter: (condition: () -> Bool, continuation: CheckedContinuation<Bool, Never>)?
        private var eventsLeft = 0

        func start(preferred: EngineCodes? = nil) {
            var options = DPFReader.Options()
            options.preferred = preferred
            options.limitsWaiting = false
            options.pause = { _ in await Task.yield() }
            let reader = DPFReader(transport: adapter, options: options)
            reader.onPhase = { [weak self] in self?.phases.append($0); self?.event() }
            reader.onReading = { [weak self] in self?.readings.append($0); self?.event() }
            reader.onAdapterReady = { [weak self] in self?.ready = true }
            self.reader = reader
            task = Task { await reader.run() }
        }

        /// false, jeśli warunek nie spełnił się w ciągu 200 kolejnych zdarzeń.
        func until(_ condition: @escaping () -> Bool) async -> Bool {
            if condition() { return true }
            eventsLeft = 200
            return await withCheckedContinuation { waiter = (condition, $0) }
        }

        private func event() {
            guard let waiter else { return }
            eventsLeft -= 1
            let met = waiter.condition()
            guard met || eventsLeft <= 0 else { return }
            self.waiter = nil
            waiter.continuation.resume(returning: met)
        }

        func scan() async -> [String] {
            var result: [String]?
            reader?.requestScan { result = $0 }
            _ = await until { result != nil }
            return result ?? []
        }

        func stop() { task?.cancel(); reader?.close() }
    }

    @Test func olderInsignia() async {
        let run = Run()
        defer { run.stop() }
        run.start()
        #expect(await run.until { run.readings.count >= 2 })
        #expect(run.ready)
        #expect(run.phases.last == .live(.older))
        let reading = run.readings.last!
        #expect(reading[.soot] == 78)
        #expect(reading[.kmSinceRegen] == 262)
        #expect(reading[.kmBetweenRegens] == 341)
        #expect(reading[.regenProgress] == 0)
        #expect(reading[.temperatureBefore] == 236)
        #expect(reading[.pressure] == 1.85)
        #expect(reading[.voltage] == 14.3)
        #expect(reading[.interruptedRegens] == 4)
        #expect(run.adapter.log.prefix(9) == ["ATZ", "ATE0", "ATL0", "ATS0", "ATH1", "ATAT1", "ATSP6", "ATSH7E0", "ATCRA7E8"])
    }

    @Test func newerInsigniaIsRecognised() async {
        let run = Run()
        defer { run.stop() }
        run.adapter.car.codes = .newer
        run.start()
        #expect(await run.until { !run.readings.isEmpty })
        #expect(run.phases.last == .live(.newer))
        #expect(run.readings.last?[.soot] == 78)
        #expect(run.readings.last?[.kmSinceRegen] == 262)
        #expect(run.readings.last?[.regenFlag] == 0)
    }

    @Test func waitsForIgnitionAndComesBack() async {
        let run = Run()
        defer { run.stop() }
        run.adapter.car.ignition = false
        run.start()
        #expect(await run.until { run.phases.last == .waitingForIgnition })
        run.adapter.car.ignition = true
        #expect(await run.until { run.phases.last == .live(.older) && !run.readings.isEmpty })
        run.adapter.car.ignition = false
        #expect(await run.until { run.phases.last == .waitingForIgnition })
        let before = run.readings.count
        run.adapter.car.ignition = true
        #expect(await run.until { run.readings.count > before })
    }

    @Test func unknownEngineStillShowsStandardData() async {
        let run = Run()
        defer { run.stop() }
        run.adapter.car.codes = .standard
        run.start()
        #expect(await run.until { !run.readings.isEmpty })
        #expect(run.phases.last == .live(.standard))
        #expect(run.readings.last?[.soot] == nil)
        #expect(run.readings.last?[.temperatureBefore] == 236)
    }

    @Test func shortSootSpikeIsSmoothed() async {
        let run = Run()
        defer { run.stop() }
        run.start()
        #expect(await run.until { run.readings.count >= 4 })
        run.adapter.car.soot = 100
        let count = run.readings.count
        #expect(await run.until { run.readings.count > count })
        run.adapter.car.soot = 78
        #expect(await run.until { run.readings.count > count + 3 })
        #expect(run.readings.allSatisfy { $0[.soot] == 78 })
    }

    @Test func scanListsAnswersAndReadingContinues() async {
        let run = Run()
        defer { run.stop() }
        run.start()
        #expect(await run.until { !run.readings.isEmpty })
        let lines = await run.scan()
        #expect(lines.count == DPFReader.scanRequests.count + 3)
        #expect(lines.contains { $0.hasPrefix("223275 = 7E8046232754E") })
        #expect(lines.contains { $0.hasPrefix("22336A = 7E8037F2231") })
        let count = run.readings.count
        #expect(await run.until { run.readings.count > count })
    }
}
