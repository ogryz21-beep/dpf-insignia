import SwiftUI

struct RootView: View {
    var body: some View {
        TabView {
            DashboardView()
                .tabItem { Label("Filtr", systemImage: "circle.grid.3x3.fill") }
            HistoryView()
                .tabItem { Label("Historia", systemImage: "flame") }
            SettingsView()
                .tabItem { Label("Ustawienia", systemImage: "gearshape") }
        }
    }
}
