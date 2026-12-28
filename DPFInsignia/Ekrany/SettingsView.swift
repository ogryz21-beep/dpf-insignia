import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var bluetooth: BluetoothLink

    var body: some View {
        NavigationStack {
            Form {
                Section("Automatyczne otwieranie") {
                    NavigationLink("Ustaw otwieranie po wejściu do auta") { AutoOpenGuide() }
                }

                Section {
                    LabeledContent("Adapter", value: bluetooth.currentName ?? "niepołączony")
                    ForEach(otherAdapters) { adapter in
                        Button {
                            bluetooth.connect(to: adapter)
                        } label: {
                            LabeledContent(adapter.name, value: "Połącz")
                        }
                    }
                    Button("Szukaj innego adaptera") { bluetooth.forgetAndSearch() }
                        .disabled(model.isDemo)
                } header: {
                    Text("Bluetooth")
                } footer: {
                    Text("Nie paruj adaptera w Ustawieniach iPhone'a. Aplikacja łączy się z nim sama.")
                }

                Section {
                    Picker("Kody silnika", selection: $model.chosenCodes) {
                        Text("Automatycznie").tag(EngineCodes?.none)
                        ForEach(EngineCodes.allCases) { codes in
                            Text(codes.title).tag(EngineCodes?.some(codes))
                        }
                    }
                    if model.chosenCodes == nil, let codes = model.codes {
                        LabeledContent("Rozpoznano", value: codes.title)
                    }
                } header: {
                    Text("Silnik")
                } footer: {
                    Text("Zmień tylko wtedy, gdy pokazywane wartości wyglądają na błędne.")
                }

                Section("Powiadomienia") {
                    Toggle("Początek i koniec wypalania", isOn: $model.notifyBurning)
                    Toggle("Stan filtra po połączeniu z autem", isOn: $model.notifyConnected)
                }

                Section("Pomoc") {
                    NavigationLink("Skan diagnostyczny") { ScanView() }
                    Toggle("Przykładowe dane", isOn: Binding(get: { model.isDemo }, set: { model.setDemo($0) }))
                }
            }
            .navigationTitle("Ustawienia")
        }
    }

    /// Najpierw urządzenia wyglądające na adapter OBD.
    private var otherAdapters: [BluetoothLink.Adapter] {
        guard bluetooth.currentName == nil else { return [] }
        return bluetooth.found.sorted { $0.looksLikeOBD && !$1.looksLikeOBD }
    }
}

/// Instrukcja ustawienia automatyzacji w Skrótach. iOS nie pozwala aplikacji zrobić tego samodzielnie.
struct AutoOpenGuide: View {
    private let steps = [
        "Otwórz aplikację Skróty i przejdź do zakładki Automatyzacja.",
        "Dotknij plusa i wybierz CarPlay. Jeśli w aucie nie masz CarPlay, wybierz Bluetooth i wskaż radio lub zestaw głośnomówiący auta.",
        "Zaznacz „Połączono” oraz „Uruchamiaj natychmiast”.",
        "Dotknij Dalej, wybierz czynność „Otwórz aplikację” i wskaż DPF Insignia.",
        "Zapisz. Od teraz aplikacja otworzy się, gdy iPhone połączy się z autem.",
    ]

    var body: some View {
        List {
            Section {
                ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .firstTextBaseline, spacing: 14) {
                        Text("\(index + 1)")
                            .font(.system(.title3, design: .rounded).weight(.bold))
                            .foregroundStyle(Theme.ember)
                            .frame(width: 22)
                        Text(step)
                    }
                    .padding(.vertical, 4)
                }
            }
            Section("Warto wiedzieć") {
                Text("Adaptera Vgate nie będzie na liście Bluetooth w Skrótach. Dlatego sygnałem jest radio auta albo CarPlay.")
                Text("Gdy iPhone jest zablokowany, iOS może poprosić o odblokowanie, zanim pokaże aplikację.")
                Text("Połączenie z adapterem działa też w tle. Nie wyrzucaj aplikacji z listy ostatnio używanych, bo wtedy iOS przestaje ją budzić.")
            }
        }
        .navigationTitle("Otwieranie w aucie")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Zbiera surowe odpowiedzi sterownika. Przydaje się, gdy silnik używa innych kodów.
struct ScanView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        List {
            Section {
                Text("Skan pyta silnik o wszystkie znane kody DPF i zapisuje odpowiedzi. Niczego nie zmienia w aucie. Włącz silnik i zaczekaj około 10 sekund.")
                Button(model.scanRunning ? "Skanuję…" : "Zacznij skan") { model.scan() }
                    .disabled(model.scanRunning || !ready)
                if !ready {
                    Text("Najpierw połącz się z adapterem.").foregroundStyle(.secondary)
                }
            }
            if let report = model.scanReport {
                Section("Wynik") {
                    ShareLink("Wyślij wynik", item: report)
                    Text(report)
                        .font(.system(.footnote, design: .monospaced))
                        .textSelection(.enabled)
                }
            }
        }
        .navigationTitle("Skan diagnostyczny")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var ready: Bool { model.status == .live || model.status == .waitingForIgnition }
}
