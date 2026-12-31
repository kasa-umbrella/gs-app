import GSCapture
import GSModel
import GSViewer
import SwiftData
import SwiftUI

/// Chooses how much around the subject is shown and shared.
struct RangeView: View {
    let scene: GaussianScene
    /// The viewpoint to start from.
    let camera: OrbitCamera

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @State private var subject: SceneSubject?
    @State private var viewer: SplatViewerModel?
    @State private var isSaving = false
    @State private var errorMessage: String?

    private var scale: RangeScale? {
        guard let subject, let reach = viewer?.reach else { return nil }
        return RangeScale(subject: subject, reach: reach)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                if let viewer {
                    SplatViewer(model: viewer)
                        .ignoresSafeArea()
                    if let error = viewer.loadError {
                        ContentUnavailableView("表示できません", systemImage: "exclamationmark.triangle", description: Text(error))
                    }
                }
                if isSaving || (viewer?.isLoaded != true && viewer?.loadError == nil) {
                    ProgressView().controlSize(.large)
                }
            }
            .safeAreaInset(edge: .bottom) {
                Slider(value: position) { Text("範囲") }
                    .disabled(scale == nil || isSaving)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                    .glassEffect(in: .capsule)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 12)
            }
            .navigationTitle("範囲")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("キャンセル", systemImage: "xmark") { dismiss() }
                        .disabled(isSaving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("決定", systemImage: "checkmark", action: save)
                        .disabled(scale == nil || isSaving)
                }
            }
        }
        .preferredColorScheme(.dark)
        .task(prepare)
        .alert("保存できませんでした", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK") {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var position: Binding<Double> {
        Binding {
            scale?.position(of: viewer?.range?.radius) ?? 1
        } set: { position in
            guard let scale, let subject else { return }
            viewer?.range = scale.radius(at: position).map { SceneRange(center: subject.center, radius: $0) }
        }
    }

    @Sendable
    private func prepare() async {
        guard viewer == nil else { return }
        let id = scene.id
        var found = scene.subject
        if found == nil {
            found = await Task.detached { CaptureWriter.findSubject(store: .shared, sceneID: id) }.value
        }
        let subject = found ?? scene.assumedSubject
        self.subject = subject
        viewer = SplatViewerModel(sceneURL: SceneStore.shared.sceneURL(id), pointsURL: SceneStore.shared.pointsURL(id),
                                  camera: camera, range: scene.range, reachCenter: subject.center)
    }

    private func save() {
        guard let viewer, let subject else { return }
        guard viewer.range != scene.range else { return dismiss() }
        isSaving = true
        Task {
            do {
                try await SceneActions.setRange(viewer.range?.radius, around: subject, of: scene, context: context)
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
            isSaving = false
        }
    }
}
