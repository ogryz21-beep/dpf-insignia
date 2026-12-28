import Combine
import Foundation
import UIKit

/// Łączy wszystko: Bluetooth, odczyt, historię i powiadomienia.
@MainActor
final class AppModel: ObservableObject {

    static let shared = AppModel()

    enum Status: Equatable {
        case bluetoothOff, noPermission, unsupported
        case searching, connecting, preparing, adapterSilent
        case waitingForIgnition, resting, detecting
        case live
    }

    @Published private(set) var status: Status = .searching
    @Published private(set) var reading = Reading()
    @Published private(set) var regen: RegenState = .none
    @Published private(set) var burningSince: Date?
    @Published private(set) var codes: EngineCodes?
    @Published private(set) var history: [RegenRecord] = []
    @Published private(set) var isDemo = false
    @Published private(set) var scanRunning = false
    @Published private(set) var scanReport: String?

    @Published var notifyBurning: Bool { didSet { store.set(notifyBurning, forKey: "notifyBurning") } }
    @Published var notifyConnected: Bool { didSet { store.set(notifyConnected, forKey: "notifyConnected") } }
    /// nil = rozpoznaj silnik automatycznie.
    @Published var chosenCodes: EngineCodes? {
        didSet {
            guard chosenCodes != oldValue else { return }
            store.set(chosenCodes?.rawValue, forKey: "chosenCodes")
            restartReader()
        }
    }

    let bluetooth = BluetoothLink()

    private let notifier = Notifier()
    private let store = UserDefaults.standard
    private var tracker = RegenTracker()
    private var reader: DPFReader?
    private var readerTask: Task<Void, Never>?
    private var demoAdapter: DemoAdapter?
    private var realReading = Reading()
    private var realHistory: [RegenRecord] = []
    private var foreground = false
    private var started = false
    private var lastSaved = Date.distantPast
    private var subscriptions: Set<AnyCancellable> = []

    var isLive: Bool { status == .live }
    var kmToNext: Double? { Forecast.kmLeft(reading, history: history) }

    private init() {
        notifyBurning = store.object(forKey: "notifyBurning") as? Bool ?? true
        notifyConnected = store.object(forKey: "notifyConnected") as? Bool ?? true
        chosenCodes = store.string(forKey: "chosenCodes").flatMap(EngineCodes.init(rawValue:))
        if let data = store.data(forKey: "history"), let saved = try? JSONDecoder().decode([RegenRecord].self, from: data) {
            realHistory = saved
        }
        if let data = store.data(forKey: "lastReading"), let saved = try? JSONDecoder().decode(Reading.self, from: data) {
            realReading = saved
        }
        history = realHistory
        reading = realReading
        tracker = freshTracker()
    }

    /// Wywoływane przy każdym starcie, także gdy iOS uruchamia aplikację w tle.
    func start() {
        guard !started else { return }
        started = true
        notifier.activate()
        let center = NotificationCenter.default
        center.publisher(for: UIApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in self?.setForeground(true) }
            .store(in: &subscriptions)
        center.publisher(for: UIApplication.didEnterBackgroundNotification)
            .sink { [weak self] _ in self?.setForeground(false) }
            .store(in: &subscriptions)
        bluetooth.onEvent = { [weak self] in self?.handle($0) }
        bluetooth.start()
    }

    private func setForeground(_ value: Bool) {
        foreground = value
        keepScreenOn()
        if value, !isDemo, status == .searching { bluetooth.start() }
    }

    // MARK: - Bluetooth

    private func handle(_ event: BluetoothLink.Event) {
        guard !isDemo else { return }
        switch event {
        case .off: stopReader(); status = .bluetoothOff
        case .noPermission: status = .noPermission
        case .unsupported: status = .unsupported
        case .searching: stopReader(); status = .searching
        case .connecting: stopReader(); status = .connecting
        case .ready: startReader(bluetooth)
        case .lost:
            stopReader()
            status = .searching
        }
    }

    // MARK: - Odczyt

    private func startReader(_ transport: ELMTransport) {
        readerTask?.cancel()
        reader?.close()

        var options = DPFReader.Options()
        options.locked = chosenCodes != nil
        options.preferred = chosenCodes ?? store.string(forKey: "detectedCodes").flatMap(EngineCodes.init(rawValue:))
        options.isForeground = { [weak self] in self?.foreground ?? false }
        options.pause = { await Self.pause($0) }

        let new = DPFReader(transport: transport, options: options)
        new.onPhase = { [weak self] in self?.phaseChanged($0) }
        new.onReading = { [weak self] in self?.received($0) }
        new.onAdapterReady = { [weak self] in
            guard let self, !self.isDemo else { return }
            self.bluetooth.rememberCurrent()
        }
        reader = new
        readerTask = Task { [weak self] in
            await new.run()
            // Adapter nie odpowiedział. Próbujemy ponownie po chwili.
            guard !Task.isCancelled, self?.status == .adapterSilent else { return }
            await Self.pause(5)
            guard !Task.isCancelled else { return }
            self?.startReader(transport)
        }
    }

    private func stopReader() {
        readerTask?.cancel()
        readerTask = nil
        reader?.close()
        reader = nil
        scanRunning = false
        engineGone()
    }

    private func restartReader() {
        guard reader != nil else { return }
        stopReader()
        if let demoAdapter { startReader(demoAdapter) } else { startReader(bluetooth) }
    }

    private func phaseChanged(_ phase: DPFReader.Phase) {
        switch phase {
        case .preparing: status = .preparing
        case .adapterSilent: status = .adapterSilent
        case .waitingForIgnition:
            if status == .live { engineGone() }
            status = .waitingForIgnition
        case .resting: status = .resting
        case .detecting: status = .detecting
        case .live(let found):
            codes = found
            if !isDemo, found != .standard { store.set(found.rawValue, forKey: "detectedCodes") }
        }
        keepScreenOn()
    }

    private func received(_ new: Reading) {
        let first = status != .live
        // Rzadkie wartości przychodzą co kilka obiegów, więc zostawiamy poprzednie.
        var merged = reading.lasting
        merged.values.merge(new.values) { _, fresh in fresh }
        merged.date = new.date
        reading = merged
        status = .live

        apply(tracker.update(new))
        if first {
            keepScreenOn()
            if !isDemo {
                if !foreground, notifyConnected { notifier.connected(new) }
                if !store.bool(forKey: "askedNotifications") {
                    store.set(true, forKey: "askedNotifications")
                    notifier.askPermission()
                }
            }
        }
        if first || new.date.timeIntervalSince(lastSaved) > 20 { saveReading() }
    }

    private func engineGone() {
        apply(tracker.engineGone(reading))
        saveReading()
        reading = reading.lasting
    }

    private func apply(_ changes: [RegenTracker.Change]) {
        for change in changes {
            switch change {
            case .started(let record):
                burningSince = record.start
                if !isDemo, notifyBurning { notifier.burningStarted(record, certain: tracker.state != .likely) }
            case .finished(let record):
                burningSince = nil
                history.insert(record, at: 0)
                if !isDemo, notifyBurning { notifier.burningFinished(record) }
                saveHistory()
            case .unseen(let record):
                history.insert(record, at: 0)
                saveHistory()
            }
        }
        regen = tracker.state
    }

    // MARK: - Tryb pokazowy

    func setDemo(_ on: Bool) {
        guard on != isDemo else { return }
        if on {
            stopReader()
            bluetooth.stop()
            realReading = reading
            realHistory = history
            isDemo = true
            reading = Reading()
            history = Self.sampleHistory
            tracker = RegenTracker()
            let adapter = DemoAdapter(story: true)
            demoAdapter = adapter
            startReader(adapter)
        } else {
            readerTask?.cancel()
            reader?.close()
            reader = nil
            demoAdapter = nil
            isDemo = false
            reading = realReading
            history = realHistory
            regen = .none
            burningSince = nil
            codes = nil
            scanReport = nil
            tracker = freshTracker()
            status = .searching
            bluetooth.start()
        }
    }

    private static var sampleHistory: [RegenRecord] {
        func record(_ daysAgo: Double, _ minutes: Double, _ outcome: RegenRecord.Outcome,
                    _ before: Double, _ after: Double, _ km: Double, _ peak: Double) -> RegenRecord {
            let start = Date().addingTimeInterval(-daysAgo * 86_400)
            return RegenRecord(start: start, end: start.addingTimeInterval(minutes * 60), outcome: outcome,
                               sootBefore: before, sootAfter: after, kmBefore: km, peakTemperature: peak)
        }
        return [
            record(6.2, 13, .completed, 81, 20, 352, 624),
            record(13.1, 5, .interrupted, 79, 61, 318, 588),
            record(20.4, 15, .completed, 82, 24, 347, 631),
        ]
    }

    // MARK: - Skan diagnostyczny

    func scan() {
        guard let reader, !scanRunning else { return }
        scanRunning = true
        scanReport = nil
        reader.requestScan { [weak self] lines in
            guard let self else { return }
            let header = [
                "DPF Insignia, skan z \(Format.dateAndTime(Date()))",
                "Adapter: \(self.isDemo ? "pokazowy" : self.bluetooth.currentName ?? "nieznany")",
                "Kody: \(self.codes?.title ?? "jeszcze nierozpoznane")",
                "",
            ]
            self.scanReport = (header + lines).joined(separator: "\n")
            self.scanRunning = false
        }
    }

    func clearHistory() {
        history = []
        saveHistory()
    }

    // MARK: - Zapis i system

    private func freshTracker() -> RegenTracker {
        RegenTracker(lastKm: realReading[.kmSinceRegen], lastEnd: realHistory.first?.end)
    }

    private func saveReading() {
        guard !isDemo, !reading.isEmpty else { return }
        lastSaved = Date()
        store.set(try? JSONEncoder().encode(reading.lasting), forKey: "lastReading")
    }

    private func saveHistory() {
        guard !isDemo else { return }
        history = Array(history.prefix(200))
        store.set(try? JSONEncoder().encode(history), forKey: "history")
    }

    /// Ekran nie gaśnie, dopóki aplikacja jest otwarta i czyta dane z auta.
    private func keepScreenOn() {
        UIApplication.shared.isIdleTimerDisabled = foreground && status == .live
    }

    /// Krótka przerwa, podczas której iOS nie usypia aplikacji działającej w tle.
    private static func pause(_ seconds: Double) async {
        // Długie przerwy celowo pozwalają systemowi uśpić aplikację.
        let extra = seconds <= 10 ? BackgroundTime() : nil
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
        extra?.end()
    }
}

/// Dodatkowe sekundy pracy w tle, przyznawane przez iOS.
@MainActor
private final class BackgroundTime {
    private var id = UIBackgroundTaskIdentifier.invalid

    init() {
        id = UIApplication.shared.beginBackgroundTask(withName: "dpf-odczyt") { [weak self] in self?.end() }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
