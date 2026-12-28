import SwiftUI
import SwiftData

struct RootTabView: View {
    @Environment(\.modelContext) private var context

    var body: some View {
        TabView {
            ControlView()
                .tabItem { Label("Control", systemImage: "bed.double") }
            NightView()
                .tabItem { Label("Noche", systemImage: "moon.zzz") }
            MassageView()
                .tabItem { Label("Masaje", systemImage: "waveform") }
            ScheduleListView()
                .tabItem { Label("Horarios", systemImage: "clock") }
            SettingsView()
                .tabItem { Label("Ajustes", systemImage: "gear") }
        }
        .onAppear {
            ScheduleRunner.shared.attach(container: context.container)
            ScheduleRunner.shared.schedulesChanged()
        }
    }
}
