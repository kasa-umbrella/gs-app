import GSModel
import GSTraining
import GSViewer
import SwiftData
import SwiftUI
import UIKit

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
    private var shareURL: URL { scene.map(SceneStore.shared.shareURL) ?? sceneURL }
    private var pointsURL: URL { SceneStore.shared.pointsURL(sceneID) }
    private var hasPointCloud: Bool {
        scene?.hasCaptureData == true && FileManager.default.fileExists(atPath: pointsURL.path(percentEncoded: false))
    }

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
        .safeAreaInset(edge: .bottom) {
            if let viewer, hasPointCloud { ContentPicker(viewer: viewer) }
        }
        .onChange(of: hasPointCloud) { _, hasPointCloud in
            if !hasPointCloud { viewer?.content = .gaussians }
        }
        .onChange(of: scene?.range) { _, range in viewer?.range = range }
        .navigationTitle(scene?.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar {
            ToolbarItemGroup(placement: .bottomBar) {
                Button("編集", systemImage: "slider.horizontal.3") { isEditing = true }
                Spacer()
                ShareLink(item: shareURL) {
                    Label("共有", systemImage: "square.and.arrow.up")
                }
                Spacer()
                Button("削除", systemImage: "trash", role: .destructive) { isConfirmingDelete = true }
            }
        }
        .preferredColorScheme(.dark)
        .background(SwipeBackDisabler())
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
        viewer = SplatViewerModel(sceneURL: sceneURL, pointsURL: pointsURL,
                                  camera: scene.openingCamera, range: scene.range)
    }
}

private struct ContentPicker: View {
    @Bindable var viewer: SplatViewerModel

    var body: some View {
        Picker("表示", selection: $viewer.content) {
            Text("GS").tag(ViewerContent.gaussians)
            Text("点群").tag(ViewerContent.points)
        }
        .pickerStyle(.segmented)
        .frame(width: 180)
        .glassEffect(in: .capsule)
        .padding(.bottom, 12)
    }
}

/// Turns off swiping back while the enclosing screen is shown, because the swipe conflicts with orbiting the scene.
/// The back button keeps working.
private struct SwipeBackDisabler: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Controller { Controller() }

    func updateUIViewController(_ controller: Controller, context: Context) {}

    final class Controller: UIViewController {
        /// Kept because `navigationController` may already be nil when the screen is popped.
        private weak var navigation: UINavigationController?

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            navigation = navigationController
            setSwipeBack(enabled: false)
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            setSwipeBack(enabled: true)
        }

        private func setSwipeBack(enabled: Bool) {
            navigation?.interactivePopGestureRecognizer?.isEnabled = enabled
            navigation?.interactiveContentPopGestureRecognizer?.isEnabled = enabled
        }
    }
}
