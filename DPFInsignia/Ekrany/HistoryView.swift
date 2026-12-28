import SwiftUI

struct HistoryView: View {
    @EnvironmentObject private var model: AppModel
    @State private var askToClear = false

    var body: some View {
        NavigationStack {
            List {
                if let since = model.burningSince {
                    Section {
                        Text("Trwa wypalanie, start o \(Format.time(since))")
                            .foregroundStyle(Theme.ember)
                    }
                }
                if model.history.isEmpty {
                    Text("Tu pojawi się każde wypalanie: kiedy było, ile trwało i czy się udało.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(model.history) { HistoryRow(record: $0) }
                }
            }
            .navigationTitle("Historia wypalań")
            .toolbar {
                if !model.history.isEmpty, !model.isDemo {
                    Button("Wyczyść") { askToClear = true }
                }
            }
            .confirmationDialog("Usunąć całą historię wypalań?", isPresented: $askToClear, titleVisibility: .visible) {
                Button("Usuń historię", role: .destructive) { model.clearHistory() }
                Button("Zostaw", role: .cancel) {}
            }
        }
    }
}

private struct HistoryRow: View {
    let record: RegenRecord

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(Format.dateAndTime(record.start)).font(.headline)
                Spacer()
                Text(outcome.text).font(.subheadline.weight(.semibold)).foregroundStyle(outcome.color)
            }
            Text(summary).font(.subheadline).foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private var outcome: (text: String, color: Color) {
        switch record.outcome {
        case .running: return ("w toku", Theme.ember)
        case .completed: return ("zakończone", Theme.ceramic)
        case .interrupted: return ("przerwane", Theme.amber)
        case .unseen: return ("bez podglądu", Theme.ash)
        }
    }

    private var summary: String {
        var parts: [String] = []
        if record.outcome == .unseen { parts.append("odbyło się, gdy aplikacja nie była połączona") }
        if let end = record.end, record.outcome != .unseen { parts.append(Format.minutes(end.timeIntervalSince(record.start))) }
        if let before = record.sootBefore, let after = record.sootAfter { parts.append("sadza \(Int(before))% → \(Int(after))%") }
        if let km = record.kmBefore { parts.append("po \(Format.whole(km, "km"))") }
        if let peak = record.peakTemperature { parts.append("do \(Format.whole(peak, "°C"))") }
        return parts.joined(separator: ", ")
    }
}
