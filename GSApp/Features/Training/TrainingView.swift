import GSModel
import GSTraining
import SwiftData
import SwiftUI

struct TrainingView: View {
    let sceneID: UUID

    @Environment(TrainingService.self) private var training
    @Environment(AppRouter.self) private var router
    @Environment(\.modelContext) private var context
    @State private var savedPreview: UIImage?

    private var isActive: Bool { training.activeSceneID == sceneID }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                preview
                    .frame(maxWidth: .infinity, maxHeight: 520)
                    .clipShape(.rect(cornerRadius: 16))
                    .padding(.horizontal, 16)
                    .padding(.top, 24)

                ProgressView(value: isActive ? Double(training.step) / Double(max(training.totalSteps, 1)) : 0)
                    .padding(.horizontal, 24)
                    .padding(.top, 24)
                Text(status)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 24)
                    .padding(.top, 10)
                Spacer()
            }
            .navigationTitle("学習中")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("閉じる。学習は続きます", systemImage: "chevron.down") { router.modal = nil }
                }
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            savedPreview = SceneImageLoader.upright(at: SceneStore.shared.previewURL(sceneID), maxPixelSize: 1024)
            leaveIfDone()
        }
        .onChange(of: training.finishedSceneID) { _, _ in leaveIfDone() }
        .onChange(of: training.activeSceneID) { _, _ in leaveIfDone() }
    }

    @ViewBuilder
    private var preview: some View {
        Color(white: 0.08)
            .overlay {
                if let image = (isActive ? training.preview.map { UIImage(cgImage: $0) } : nil) ?? savedPreview {
                    Image(uiImage: image).resizable().scaledToFill()
                }
            }
            .accessibilityLabel("学習途中のGS")
    }

    private var status: String {
        if !isActive || training.isPreparing { return "準備中" }
        guard let remaining = training.remainingSeconds else { return " " }
        if remaining < 60 { return "残り 約\(max(1, Int(remaining.rounded())))秒" }
        return "残り 約\(Int((remaining / 60).rounded()))分"
    }

    /// Opens the viewer when this scene finishes; closes when training stopped some other way.
    private func leaveIfDone() {
        if training.finishedSceneID == sceneID {
            training.clearFinished()
            router.showDetail(sceneID)
        } else if !isActive {
            let id = sceneID
            let scene = try? context.fetch(FetchDescriptor<GaussianScene>(predicate: #Predicate { $0.id == id })).first
            if scene?.status != .training { router.modal = nil }
        }
    }
}
