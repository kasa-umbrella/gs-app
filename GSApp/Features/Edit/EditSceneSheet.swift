import GSModel
import GSTraining
import GSViewer
import SwiftData
import SwiftUI

struct EditSceneSheet: View {
    let scene: GaussianScene
    let viewer: SplatViewerModel

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(TrainingService.self) private var training
    @Environment(AppRouter.self) private var router

    @State private var name = ""
    @State private var pendingPose: CameraPose?
    @State private var isConfirmingCaptureDeletion = false
    @State private var isEditingRange = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("名前", text: $name)
                }
                Section {
                    LabeledContent("初期の視点") {
                        Button(pendingPose == nil ? "今の視点にする" : "今の視点にしました") {
                            pendingPose = viewer.currentPose
                        }
                        .disabled(pendingPose != nil)
                    }
                    Button { isEditingRange = true } label: {
                        LabeledContent("範囲") {
                            Image(systemName: "chevron.forward")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .tint(.primary)
                    .disabled(training.activeSceneID == scene.id)
                }
                if scene.hasCaptureData {
                    Section {
                        Button("再学習") {
                            dismiss()
                            router.modal = .review(scene.id)
                        }
                        .disabled(training.isBusy)
                        Button("撮影データを削除", role: .destructive) { isConfirmingCaptureDeletion = true }
                            .disabled(training.activeSceneID == scene.id)
                    }
                }
            }
            .navigationTitle("編集")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("キャンセル", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存", systemImage: "checkmark", action: save)
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .confirmationDialog("撮影データを削除", isPresented: $isConfirmingCaptureDeletion, titleVisibility: .visible) {
                Button("撮影データを削除", role: .destructive) {
                    SceneActions(context: context, training: training, router: router).deleteCaptureData(scene)
                }
            } message: {
                Text("再学習できなくなります。GSはそのまま残ります。")
            }
        }
        .presentationDetents([.medium])
        .fullScreenCover(isPresented: $isEditingRange) {
            RangeView(scene: scene, camera: viewer.camera)
        }
        .onAppear { name = scene.name }
    }

    private func save() {
        scene.name = name.trimmingCharacters(in: .whitespaces)
        if let pendingPose { scene.initialPose = pendingPose }
        scene.touch()
        try? context.save()
        dismiss()
    }
}
