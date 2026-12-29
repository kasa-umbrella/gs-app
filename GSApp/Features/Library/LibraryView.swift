import GSModel
import GSTraining
import SwiftData
import SwiftUI

struct LibraryView: View {
    @Environment(\.modelContext) private var context
    @Environment(TrainingService.self) private var training
    @Environment(AppRouter.self) private var router
    @Query(sort: \GaussianScene.createdAt, order: .reverse) private var scenes: [GaussianScene]

    @State private var searchText = ""
    @State private var isSelecting = false
    @State private var selection: Set<UUID> = []
    @State private var pendingDeletion: [GaussianScene] = []

    private var actions: SceneActions { SceneActions(context: context, training: training, router: router) }

    private var visibleScenes: [GaussianScene] {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return scenes }
        return scenes.filter { $0.name.localizedStandardContains(query) }
    }

    private var selectedScenes: [GaussianScene] { scenes.filter { selection.contains($0.id) } }

    var body: some View {
        @Bindable var router = router
        NavigationStack(path: $router.path) {
            content
                .navigationTitle(isSelecting ? "\(selection.count)件を選択" : "ライブラリ")
                .toolbar { toolbar }
                .navigationDestination(for: UUID.self) { id in
                    SceneDetailView(sceneID: id)
                }
        }
        .fullScreenCover(item: $router.modal) { modal in
            switch modal {
            case .capture(let id): CaptureFlowView(sceneID: id)
            case .review(let id): NavigationStack { ReviewView(sceneID: id, origin: .library) }
            case .training(let id): TrainingView(sceneID: id)
            }
        }
        .confirmationDialog(deletionTitle, isPresented: isConfirmingDeletion, titleVisibility: .visible) {
            Button("削除", role: .destructive) {
                actions.delete(pendingDeletion)
                selection.subtract(pendingDeletion.map(\.id))
                pendingDeletion = []
                if isSelecting, selection.isEmpty { isSelecting = false }
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if scenes.isEmpty {
            ContentUnavailableView {
                Text("GSがありません")
            } description: {
                Text("撮影すると、ここに並びます。")
            } actions: {
                Button("撮影する", action: startCapture)
                    .buttonStyle(.glassProminent)
                    .disabled(training.isBusy)
            }
        } else {
            ScrollView {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 16), GridItem(.flexible(), spacing: 16)], spacing: 20) {
                    ForEach(visibleScenes) { scene in
                        SceneCard(scene: scene,
                                  isSelecting: isSelecting,
                                  isSelected: selection.contains(scene.id),
                                  livePreview: training.activeSceneID == scene.id ? training.preview : nil)
                            .onTapGesture { tap(scene) }
                            .contextMenu { menu(for: scene) }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .searchable(text: $searchText, prompt: "検索")
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if isSelecting {
            ToolbarItem(placement: .topBarTrailing) {
                Button("選択を終える", systemImage: "checkmark") {
                    isSelecting = false
                    selection = []
                }
            }
            ToolbarItemGroup(placement: .bottomBar) {
                ShareLink(items: selectedScenes.filter(\.hasScene).map { SceneStore.shared.sceneURL($0.id) }) {
                    Label("共有", systemImage: "square.and.arrow.up")
                }
                .disabled(!selectedScenes.contains(where: \.hasScene))
                Spacer()
                Button("削除", systemImage: "trash", role: .destructive) {
                    pendingDeletion = selectedScenes
                }
                .disabled(selection.isEmpty)
            }
        } else if !scenes.isEmpty {
            ToolbarItem(placement: .topBarTrailing) {
                Button("選択") { isSelecting = true }
            }
            ToolbarSpacer(.fixed, placement: .topBarTrailing)
            ToolbarItem(placement: .topBarTrailing) {
                Button("新しいGSを作成", systemImage: "plus", action: startCapture)
                    .disabled(training.isBusy)
            }
        }
    }

    @ViewBuilder
    private func menu(for scene: GaussianScene) -> some View {
        if scene.status == .interrupted, scene.hasCaptureData {
            Button("再開", systemImage: "play") { actions.resume(scene) }
                .disabled(training.isBusy)
            Button("最初からやり直す", systemImage: "arrow.counterclockwise") { actions.restart(scene) }
                .disabled(training.isBusy)
        }
        if scene.status == .failed, scene.hasCaptureData {
            Button("再学習", systemImage: "arrow.clockwise") { router.modal = .review(scene.id) }
                .disabled(training.isBusy)
        }
        Button("削除", systemImage: "trash", role: .destructive) { pendingDeletion = [scene] }
    }

    private func tap(_ scene: GaussianScene) {
        if isSelecting {
            if selection.contains(scene.id) { selection.remove(scene.id) } else { selection.insert(scene.id) }
        } else {
            actions.open(scene)
        }
    }

    private func startCapture() {
        guard !training.isBusy, let id = actions.createScene() else { return }
        router.modal = .capture(id)
    }

    private var deletionTitle: String {
        pendingDeletion.count == 1 ? "「\(pendingDeletion[0].name)」を削除" : "\(pendingDeletion.count)件のGSを削除"
    }

    private var isConfirmingDeletion: Binding<Bool> {
        Binding(get: { !pendingDeletion.isEmpty }, set: { if !$0 { pendingDeletion = [] } })
    }
}
