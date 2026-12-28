import SwiftUI

/// Główny ekran: ma być czytelny jednym rzutem oka.
struct DashboardView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        GeometryReader { screen in
            let wide = screen.size.width > screen.size.height
            ScrollView {
                VStack(spacing: 0) {
                    if model.isDemo { DemoBanner() }
                    if wide {
                        HStack(alignment: .top, spacing: 28) {
                            gauge.frame(width: min(screen.size.height * 0.80, screen.size.width * 0.38))
                            VStack(spacing: 18) { message; details }
                        }
                        .padding(.horizontal, 24)
                        .padding(.vertical, 12)
                    } else {
                        VStack(spacing: 24) {
                            gauge.frame(maxWidth: 340)
                            message
                            details
                        }
                        .padding(.horizontal, 20)
                        .padding(.top, 20)
                        .padding(.bottom, 32)
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
        .background(backdrop)
    }

    private var fresh: Bool { model.isLive }

    private var backdrop: some View {
        ZStack {
            Theme.night
            if model.regen.isBurning {
                RadialGradient(colors: [Theme.ember.opacity(0.22), .clear], center: .top, startRadius: 40, endRadius: 520)
            }
        }
        .ignoresSafeArea()
    }

    // MARK: - Filtr

    private var gauge: some View {
        ZStack {
            FilterGauge(fill: model.reading[.soot].map { $0 / 100 }, burning: model.regen.isBurning, dimmed: !fresh)
            GeometryReader { area in
                VStack(spacing: 0) {
                    Text(model.reading[.soot].map { "\(Int($0.rounded()))%" } ?? "––")
                        .font(.system(size: area.size.width * 0.18, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(fresh ? Theme.ceramic : Theme.ash)
                    Text("sadzy w filtrze")
                        .font(.system(size: area.size.width * 0.045))
                        .foregroundStyle(Theme.ash)
                }
                .frame(width: area.size.width, height: area.size.height)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Sadza w filtrze")
        .accessibilityValue(model.reading[.soot].map { "\(Int($0.rounded())) procent" } ?? "brak odczytu")
    }

    // MARK: - Komunikat

    private var message: some View {
        let text = StatusText(model: model)
        return VStack(spacing: 8) {
            Text(text.title)
                .font(.title2.weight(.bold))
                .foregroundStyle(text.important ? Theme.ember : Theme.ceramic)
                .multilineTextAlignment(.center)
            Text(text.detail)
                .font(.body)
                .foregroundStyle(Theme.ash)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            if model.regen.isBurning, let since = model.burningSince {
                BurnProgress(progress: model.reading[.regenProgress], since: since)
                    .padding(.top, 6)
            }
            if model.status == .noPermission {
                Button("Otwórz Ustawienia") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
                .buttonStyle(.borderedProminent)
                .padding(.top, 6)
            }
            if !fresh, !model.isDemo, model.reading.isEmpty {
                Button("Pokaż na przykładowych danych") { model.setDemo(true) }
                    .buttonStyle(.bordered)
                    .padding(.top, 6)
            }
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Odczyty

    private var details: some View {
        VStack(spacing: 0) {
            if fresh || model.reading[.kmSinceRegen] != nil {
                row("Od ostatniego wypalania", Format.whole(model.reading[.kmSinceRegen], "km"), strong: true)
            }
            if let next = model.kmToNext, !model.regen.isBurning {
                row("Do następnego (szacunek)", next < 10 ? "wkrótce" : "ok. " + Format.whole((next / 10).rounded() * 10, "km"), strong: true)
            }
            if fresh {
                row("Spaliny przed filtrem", Format.whole(model.reading[.temperatureBefore], "°C"))
                if model.reading[.temperatureAfter] != nil {
                    row("Spaliny za filtrem", Format.whole(model.reading[.temperatureAfter], "°C"))
                }
                row("Różnica ciśnień na filtrze", Format.decimal(model.reading[.pressure], "kPa", digits: 2))
                row("Płyn chłodzący", Format.whole(model.reading[.coolant], "°C"))
                row("Napięcie", Format.decimal(model.reading[.voltage], "V", digits: 1))
            }
            if model.reading[.kmBetweenRegens] != nil {
                row("Średnio między wypalaniami", Format.whole(model.reading[.kmBetweenRegens], "km"))
            }
            if let duration = model.reading[.regenDuration] {
                row("Średni czas wypalania", Format.minutes(duration))
            }
            if let count = model.reading[.interruptedRegens] {
                row("Przerwane wypalania", "\(Int(count))")
            }
            if !fresh, !model.reading.isEmpty {
                Text("Ostatni odczyt: \(Format.dateAndTime(model.reading.date))")
                    .font(.footnote)
                    .foregroundStyle(Theme.ash)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 12)
            }
        }
    }

    private func row(_ label: String, _ value: String, strong: Bool = false) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(label)
                    .font(strong ? .body : .subheadline)
                    .foregroundStyle(Theme.ash)
                Spacer(minLength: 12)
                Text(value)
                    .font(.system(strong ? .title2 : .body, design: .rounded).weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(Theme.ceramic)
            }
            .padding(.vertical, strong ? 12 : 10)
            Rectangle().fill(Theme.line).frame(height: 1)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Pasek postępu i czas trwania wypalania.
private struct BurnProgress: View {
    let progress: Double?
    let since: Date

    var body: some View {
        VStack(spacing: 8) {
            if let progress, progress > 0 {
                GeometryReader { area in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.10))
                        Capsule().fill(Theme.ember).frame(width: area.size.width * min(1, progress / 100))
                    }
                }
                .frame(height: 10)
            }
            TimelineView(.periodic(from: since, by: 1)) { timeline in
                Text(caption(at: timeline.date))
                    .font(.system(.headline, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Theme.ceramic)
            }
        }
    }

    private func caption(at now: Date) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(since)))
        let time = "\(seconds / 60):" + (seconds % 60 < 10 ? "0" : "") + "\(seconds % 60)"
        guard let progress, progress > 0 else { return "Trwa \(time)" }
        return "Postęp \(Int(progress))%, trwa \(time)"
    }
}

struct DemoBanner: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        HStack {
            Text("Dane przykładowe, nie z auta")
                .font(.subheadline.weight(.semibold))
            Spacer()
            Button("Zakończ") { model.setDemo(false) }
                .font(.subheadline.weight(.semibold))
        }
        .foregroundStyle(Color.black)
        .tint(Color.black)
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(Theme.amber)
    }
}

/// Główny komunikat pod wskaźnikiem.
@MainActor
struct StatusText {
    let title: String
    let detail: String
    var important = false

    init(model: AppModel) {
        switch model.status {
        case .bluetoothOff:
            title = "Bluetooth jest wyłączony"
            detail = "Włącz go w Centrum sterowania. Resztę zrobię sam."
        case .noPermission:
            title = "Brak zgody na Bluetooth"
            detail = "Bez niej nie połączę się z adapterem. Włącz Bluetooth w ustawieniach tej aplikacji."
        case .unsupported:
            title = "To urządzenie nie obsługuje Bluetooth LE"
            detail = "Uruchom aplikację na iPhonie."
        case .searching:
            title = "Szukam adaptera"
            detail = "Wepnij Vgate w gniazdo diagnostyczne i włącz zapłon."
        case .connecting:
            title = "Czekam na adapter w aucie"
            detail = "Połączę się sam, gdy będziesz blisko auta."
        case .preparing:
            title = "Uruchamiam adapter"
            detail = "To potrwa kilka sekund."
        case .adapterSilent:
            title = "Adapter nie odpowiada"
            detail = "Zamknij inne aplikacje OBD, wyjmij adapter i wepnij go ponownie. Próbuję dalej."
        case .waitingForIgnition:
            title = "Włącz zapłon"
            detail = "Adapter jest połączony, ale silnik jeszcze nie odpowiada."
        case .resting:
            title = "Auto stoi"
            detail = "Przestałem pytać, żeby oszczędzać akumulator. Włącz zapłon, a odczyt wróci."
        case .detecting:
            title = "Rozpoznaję silnik"
            detail = "Sprawdzam, jakie dane o filtrze udostępnia."
        case .live:
            switch model.regen {
            case .active:
                title = "Trwa wypalanie"
                detail = "Nie gaś silnika. Jedź dalej równym tempem."
                important = true
            case .likely:
                title = "Prawdopodobnie trwa wypalanie"
                detail = "Tak wskazuje temperatura spalin. Jeśli możesz, nie gaś silnika."
                important = true
            case .requested:
                title = "Auto chce wypalić filtr"
                detail = "Wypalanie ruszy, gdy spaliny się rozgrzeją. Najlepiej pomoże dłuższa trasa."
                important = true
            case .none:
                let soot = model.reading[.soot]
                if soot == nil {
                    title = "Brak danych o sadzy"
                    detail = "Ten silnik nie zna używanych tu kodów. Zrób skan w zakładce Ustawienia."
                } else if let soot, soot >= 100 {
                    title = "Filtr jest mocno zapełniony"
                    detail = "Jeśli wypalanie nie zacznie się na trasie, pokaż auto mechanikowi."
                    important = true
                } else {
                    title = "Filtr zbiera sadzę"
                    detail = "Wypalanie teraz nie trwa. Możesz spokojnie wyłączyć silnik."
                }
            }
        }
    }
}
