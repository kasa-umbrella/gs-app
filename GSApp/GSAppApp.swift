import GSModel
import GSTraining
import SwiftData
import SwiftUI

@main
struct GSAppApp: App {
    private let container: ModelContainer
    @State private var training: TrainingService
    @State private var router = AppRouter()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let store = SceneStore.shared
        try? store.prepare()
        let container: ModelContainer
        do {
            container = try ModelContainer(for: GaussianScene.self)
        } catch {
            fatalError("SwiftData のストアを開けません: \(error)")
        }
        self.container = container
        _training = State(initialValue: TrainingService(container: container, store: store))
        LibraryMaintenance.recoverAfterLaunch(context: container.mainContext, store: store)
    }

    var body: some Scene {
        WindowGroup {
            LibraryView()
                .environment(training)
                .environment(router)
                .onChange(of: scenePhase) { _, phase in
                    if phase == .background { training.interrupt() }
                }
                .onChange(of: training.isBusy) { _, busy in
                    UIApplication.shared.isIdleTimerDisabled = busy
                }
        }
        .modelContainer(container)
    }
}
