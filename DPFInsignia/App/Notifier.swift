import Foundation
import UserNotifications

/// Powiadomienia, które docierają także przy zablokowanym ekranie.
@MainActor
final class Notifier: NSObject {

    private let center = UNUserNotificationCenter.current()
    private var lastConnected = Date.distantPast

    func activate() { center.delegate = self }

    func askPermission() {
        Task { _ = try? await center.requestAuthorization(options: [.alert, .sound]) }
    }

    func burningStarted(_ record: RegenRecord, certain: Bool) {
        var body = "Nie gaś silnika. Jedź dalej równym tempem, aż dostaniesz informację o końcu."
        if let soot = record.sootBefore { body = "Sadza w filtrze: \(Int(soot))%. " + body }
        show("regen", title: certain ? "Trwa wypalanie DPF" : "Prawdopodobnie trwa wypalanie DPF", body: body)
    }

    func burningFinished(_ record: RegenRecord) {
        if record.outcome == .completed {
            var body = "Możesz spokojnie wyłączyć silnik."
            if let soot = record.sootAfter { body = "Zostało \(Int(soot))% sadzy. " + body }
            show("regen", title: "Wypalanie DPF zakończone", body: body)
        } else {
            show("regen", title: "Wypalanie DPF przerwane",
                 body: "Auto spróbuje ponownie. Przy najbliższej okazji zrób dłuższą trasę bez postojów.")
        }
    }

    func connected(_ reading: Reading) {
        guard Date().timeIntervalSince(lastConnected) > 15 * 60 else { return }
        lastConnected = Date()
        var parts: [String] = []
        if let soot = reading[.soot] { parts.append("Sadza: \(Int(soot))%") }
        if let km = reading[.kmSinceRegen] { parts.append("\(Int(km)) km od wypalania") }
        guard !parts.isEmpty else { return }
        show("connected", title: "Połączono z autem", body: parts.joined(separator: ", ") + ". Dotknij, aby zobaczyć szczegóły.")
    }

    private func show(_ id: String, title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    }
}

extension Notifier: UNUserNotificationCenterDelegate {
    /// Przy otwartej aplikacji pokazujemy tylko informacje o wypalaniu.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler(notification.request.identifier == "regen" ? [.banner, .sound] : [])
    }
}
