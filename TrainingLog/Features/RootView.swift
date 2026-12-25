import SwiftUI
import SwiftData

enum AppTab: Hashable { case home, stats, physique, maxes }

private struct OpenTabKey: EnvironmentKey {
    static let defaultValue: @MainActor (AppTab) -> Void = { _ in }
}

extension EnvironmentValues {
    /// Moves to another tab, for an empty screen whose first step is somewhere else.
    var openTab: @MainActor (AppTab) -> Void {
        get { self[OpenTabKey.self] }
        set { self[OpenTabKey.self] = newValue }
    }
}

struct RootView: View {
    @AppStorage(SettingKey.appearance) private var appearance: AppAppearance = .system
    @AppStorage(SettingKey.accent) private var accent: AccentChoice = .original
    @AppStorage(TargetTextColour.preference) private var targetColour: TargetTextColour = .green
    @AppStorage(DayTileSize.preference) private var tileSize: DayTileSize = .standard
    @AppStorage(BodyMassIndex.heightPreference) private var height = 0.0
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.modelContext) private var context
    @State private var saveFailed = false
    @State private var tab = AppTab.home

    var body: some View {
        // Themes other than Original are always light or always dark.
        let theme = Appearance.shared.custom.theme
        TabView(selection: $tab) {
            HomeView().tabItem { Label("Home", systemImage: "house") }.tag(AppTab.home)
            AnalyticsView().tabItem { Label("Stats", systemImage: "chart.bar") }.tag(AppTab.stats)
            PhysiqueView().tabItem { Label("Physique", systemImage: "figure.stand") }.tag(AppTab.physique)
            OneRepMaxView().tabItem { Label("1RM", systemImage: "trophy") }.tag(AppTab.maxes)
        }
        .environment(\.openTab, { tab = $0 })
        .environment(\.appAccent, accent)
        .environment(\.locale, .australian)
        .preferredColorScheme(theme.scheme ?? appearance.scheme)
        .tint(accent.accent)
        .numbersEditFromTheEnd()
        .onChange(of: appearance) { persist() }
        .onChange(of: accent) { persist() }
        .onChange(of: targetColour) { persist() }
        .onChange(of: tileSize) { persist() }
        .onChange(of: height) { persist() }
        // Picks up the settings that have no change handler here, such as goals and day order.
        .onChange(of: scenePhase) { if scenePhase == .background { try? SavedCustomisation.save() } }
        // Weigh-ins that Apple Health couldn't take earlier.
        .task(id: scenePhase) {
            if scenePhase == .active { await HealthLink.shared.sendWaiting(in: context) }
        }
        // Backs up a few seconds after opening if one is due, then looks again every five minutes.
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            var wait = 4.0
            while (try? await Task.sleep(for: .seconds(wait))) != nil {
                await BackupService.shared.runIfDue(context.container)
                wait = 300
            }
        }
        .alert("Settings not saved", isPresented: $saveFailed) {
            Button("OK") {}
        } message: {
            Text("Your change is in use, but it couldn’t be stored for after reinstalling. Make a backup to keep it.")
        }
    }

    private func persist() {
        do { try SavedCustomisation.save() } catch { saveFailed = true }
    }
}
