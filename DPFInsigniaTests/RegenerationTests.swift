import Foundation
import Testing
@testable import DPFInsignia

@MainActor
struct RegenerationTests {

    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func reading(_ seconds: Double, _ values: [Metric: Double]) -> Reading {
        Reading(values: values.merging([.rpm: 1800]) { old, _ in old }, date: start.addingTimeInterval(seconds))
    }

    @Test func fullBurnOnOlderEngine() {
        var tracker = RegenTracker(lastKm: 340)
        #expect(tracker.update(reading(0, [.regenProgress: 0, .soot: 81, .kmSinceRegen: 341])).isEmpty)
        #expect(tracker.update(reading(1, [.regenProgress: 1, .soot: 81, .kmSinceRegen: 341])).isEmpty) // jeden odczyt to za mało
        let started = tracker.update(reading(2, [.regenProgress: 2, .soot: 81, .kmSinceRegen: 341, .temperatureBefore: 300]))
        #expect(started.count == 1)
        #expect(tracker.state == .active)
        _ = tracker.update(reading(600, [.regenProgress: 95, .soot: 25, .kmSinceRegen: 341, .temperatureBefore: 622]))
        var changes: [RegenTracker.Change] = []
        for second in 601...604 {
            changes += tracker.update(reading(Double(second), [.regenProgress: 0, .soot: 21, .kmSinceRegen: 0]))
        }
        guard case .finished(let record)? = changes.first else { Issue.record("brak końca"); return }
        #expect(changes.count == 1)
        #expect(record.outcome == .completed)
        #expect(record.sootBefore == 81)
        #expect(record.sootAfter == 21)
        #expect(record.kmBefore == 341)
        #expect(record.peakTemperature == 622)
        #expect(tracker.state == .none)
    }

    @Test func engineSwitchedOffDuringBurn() {
        var tracker = RegenTracker()
        for second in 0..<3 {
            _ = tracker.update(reading(Double(second), [.regenProgress: 20, .soot: 78, .kmSinceRegen: 300]))
        }
        let changes = tracker.engineGone(reading(60, [.soot: 66, .kmSinceRegen: 300]))
        guard case .finished(let record)? = changes.first else { Issue.record("brak końca"); return }
        #expect(record.outcome == .interrupted)
        #expect(tracker.state == .none)
    }

    @Test func newerEngineFlagWithColdExhaustIsOnlyRequest() {
        var tracker = RegenTracker()
        for second in 0..<4 {
            #expect(tracker.update(reading(Double(second), [.regenFlag: 1, .temperatureBefore: 180])).isEmpty)
        }
        #expect(tracker.state == .requested)
        for second in 4..<7 { _ = tracker.update(reading(Double(second), [.regenFlag: 1, .temperatureBefore: 480])) }
        #expect(tracker.state == .active)
    }

    @Test func hotExhaustWithoutSignalIsLikely() {
        var tracker = RegenTracker()
        for second in 0..<3 { _ = tracker.update(reading(Double(second), [.regenFlag: 0, .temperatureBefore: 590])) }
        #expect(tracker.state == .likely)
        _ = tracker.update(reading(4, [.regenFlag: 0, .temperatureBefore: 470])) // chwilowe ochłodzenie
        #expect(tracker.state == .likely)
    }

    @Test func hotExhaustIsIgnoredWhenEcuReportsProgressZero() {
        var tracker = RegenTracker()
        for second in 0..<5 { _ = tracker.update(reading(Double(second), [.regenProgress: 0, .temperatureBefore: 590])) }
        #expect(tracker.state == .none)
    }

    @Test func burnMissedWhileDisconnected() {
        var tracker = RegenTracker(lastKm: 320)
        let changes = tracker.update(reading(0, [.regenProgress: 0, .kmSinceRegen: 12, .soot: 30]))
        guard case .unseen(let record)? = changes.first else { Issue.record("nie zauważono"); return }
        #expect(record.kmBefore == 320)
        #expect(tracker.update(reading(1, [.regenProgress: 0, .kmSinceRegen: 12])).isEmpty)
    }

    @Test func forecast() {
        #expect(Forecast.kmLeft(Reading(values: [.kmSinceRegen: 100, .kmBetweenRegens: 341]), history: []) == 241)
        #expect(Forecast.kmLeft(Reading(values: [.kmSinceRegen: 400, .kmBetweenRegens: 341]), history: []) == 0)
        #expect(Forecast.kmLeft(Reading(values: [.kmSinceRegen: 100]), history: []) == nil)
        let past = [RegenRecord(start: start, outcome: .completed, kmBefore: 300), RegenRecord(start: start, outcome: .completed, kmBefore: 200)]
        #expect(Forecast.kmLeft(Reading(values: [.kmSinceRegen: 100]), history: past) == 150)
    }
}
