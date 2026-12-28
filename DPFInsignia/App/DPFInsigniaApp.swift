import SwiftUI
import UIKit

@main
struct DPFInsigniaApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel.shared

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .environmentObject(model.bluetooth)
                .preferredColorScheme(.dark)
                .tint(Theme.ember)
        }
    }
}

final class AppDelegate: UIResponder, UIApplicationDelegate {
    /// iOS może uruchomić aplikację w tle, gdy adapter pojawi się w zasięgu,
    /// więc Bluetooth startuje tutaj, a nie dopiero przy pokazaniu ekranu.
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        AppModel.shared.start()
        return true
    }
}
