import SwiftUI
import SwiftData

@main
struct TrainingLogApp: App {
    private enum OpeningState {
        case idle, opening, ready(ModelContainer), failed
    }

    @State private var state = OpeningState.idle
    @State private var confirmingRecovery = false
    @State private var recoveryFailed = false

    init() {
        #if DEBUG && targetEnvironment(simulator)
        // Each interface test starts with its own settings as well as its own database.
        if let id = ProcessInfo.processInfo.environment["TRAINING_LOG_UI_TEST_ID"], let bundle = Bundle.main.bundleIdentifier,
           UserDefaults.standard.string(forKey: "uiTestID") != id {
            UserDefaults.standard.removePersistentDomain(forName: bundle)
            try? FileManager.default.removeItem(at: SavedCustomisation.file)
            UserDefaults.standard.set(id, forKey: "uiTestID")
        }
        #endif
        try? SavedCustomisation.recover()
    }

    var body: some Scene {
        WindowGroup {
            switch state {
            case .idle, .opening:
                VStack(spacing: 12) {
                    ProgressView("Opening your training log…")
                    if StoreCheckpoint.isFirstOpen(TrainingStore.applicationURL) {
                        Text("After an update, the first launch can take a minute while your history is prepared.")
                            .font(.footnote).foregroundStyle(DashboardStyle.secondary).multilineTextAlignment(.center)
                    }
                }
                .padding()
                .task { if case .idle = state { await open() } }
            case .ready(let store):
                RootView().modelContainer(store)
            case .failed:
                ContentUnavailableView {
                    Label("Couldn’t open your training log", systemImage: "externaldrive.badge.exclamationmark")
                } description: {
                    Text(recoveryFailed ? "The copy from before the update couldn’t be opened either. It’s still saved on this iPhone."
                                        : "Nothing was deleted. Try again, or restart your iPhone and open Next Set again.")
                        .foregroundStyle(DashboardStyle.secondary)
                } actions: {
                    Button("Try again") { Task { await open() } }.buttonStyle(DashboardAction())
                    if FileManager.default.fileExists(atPath: StoreCheckpoint.directory(for: TrainingStore.applicationURL).appendingPathComponent("original").path) {
                        Button("Use the copy from before the update") { confirmingRecovery = true }.buttonStyle(DashboardAction(primary: false))
                    }
                }
                .confirmationDialog("Use the copy from before the update?", isPresented: $confirmingRecovery, titleVisibility: .visible) {
                    Button("Use that copy", role: .destructive) { Task { await open(recovering: true) } }
                } message: { Text("Next Set keeps a copy of the files it has now, then tries the update again from the older copy. Sets logged since the update won’t show.") }
            }
        }
    }

    @MainActor private func open(recovering: Bool = false) async {
        switch state {
        case .idle, .failed: state = .opening
        case .opening, .ready: return
        }
        // The app may have been started before the phone was unlocked, when settings can't be read.
        // It is on screen now, so read them again before anything uses them.
        try? SavedCustomisation.recover()
        Appearance.shared.reload()
        AppIconChoice.record()
        await TrainingReminder.moveOldRequest()
        do {
            let container = try await Task.detached(priority: .userInitiated) {
                if recovering { try StoreCheckpoint.restore(TrainingStore.applicationURL) }
                return try TrainingStore.openApplicationStore()
            }.value
            state = .ready(container)
        } catch {
            recoveryFailed = recovering
            state = .failed
        }
    }
}
