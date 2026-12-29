import GSModel
import GSTraining
import GSViewer
import SwiftData
import SwiftUI

struct SceneDetailView: View {
    let sceneID: UUID

    @Environment(\.modelContext) private var context
    @Environment(TrainingService.self) private var training
    @Environment(AppRouter.self) private var router
    @Query private var matches: [GaussianScene]
    @State private var viewer: SplatViewerModel?
    @State private var isEditing = false
    @State private var isConfirmingDelete = false

    init(sceneID: UUID) {
        self.sceneID = sceneID
        _matches = Query(filter: #Predicate<GaussianScene> { $0.id == sceneID })
    }

    private var scene: GaussianScene? { matches.first }
    private var sceneURL: URL { SceneStore.shared.sceneURL(sceneID) }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let viewer {
                SplatViewer(model: viewer)
                    .ignoresSafeArea()
                if let error = viewer.loadError {
                    ContentUnavailableView("表示できません", systemImage: "exclamationmark.triangle", description: Text(error))
                } else if !viewer.isLoaded {
                    ProgressView().controlSize(.large)
                }
            }
        }
        .navigationTitle(scene?.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar {
            ToolbarItemGroup(placement: .bottomBar) {
                Button("編集", systemImage: "slider.horizontal.3") { isEditing = true }
                Spacer()
                ShareLink(item: sceneURL) {
                    Label("共有", systemImage: "square.and.arrow.up")
                }
                Spacer()
                Button("削除", systemImage: "trash", role: .destructive) { isConfirmingDelete = true }
            }
        }
        .preferredColorScheme(.dark)
        .onAppear(perform: makeViewer)
        .sheet(isPresented: $isEditing) {
            if let scene, let viewer {
                EditSceneSheet(scene: scene, viewer: viewer)
            }
        }
        .confirmationDialog("「\(scene?.name ?? "")」を削除", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
            Button("削除", role: .destructive) {
                if let scene {
                    router.path.removeAll()
                    SceneActions(context: context, training: training, router: router).delete([scene])
                }
            }
        }
    }

    private func makeViewer() {
        guard viewer == nil, let scene else { return }
        viewer = SplatViewerModel(sceneURL: sceneURL, initialPose: scene.initialPose, orbitCenter: scene.orbitCenterVector)
    }
}
