import GSCapture
import GSModel
import GSTraining
import SwiftData
import SwiftUI

/// Shows the photos and starts training with the chosen quality.
struct ReviewView: View {
    enum Origin {
        /// Right after taking photos: going back means taking them again.
        case capture
        /// From the library or the edit sheet: going back closes the screen.
        case library
    }

    let sceneID: UUID
    let origin: Origin

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(TrainingService.self) private var training
    @Environment(AppRouter.self) private var router

    @State private var preset: TrainingPreset = .standard
    @State private var allowed: Set<TrainingPreset> = Set(TrainingPreset.allCases)
    @State private var photos: [URL] = []
    @State private var imageSize = (width: 1920, height: 1440)

    private var store: SceneStore { .shared }

    var body: some View {
        List {
            Section {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 4), spacing: 4) {
                    ForEach(photos, id: \.self) { url in
                        PhotoThumbnail(url: url)
                    }
                }
                .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
            } header: {
                Text("写真 \(photos.count)枚")
            }

            Section {
                Picker("品質", selection: $preset) {
                    ForEach(TrainingPreset.allCases) { p in
                        Text(p.title).tag(p).selectionDisabled(!allowed.contains(p))
                    }
                }
            } footer: {
                if allowed.isEmpty {
                    Text("メモリが足りません。ほかのアプリを終了してから、もう一度開いてください")
                }
            }
        }
        .navigationTitle("確認")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden()
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                if origin == .capture {
                    Button("撮り直す", systemImage: "chevron.backward") { dismiss() }
                } else {
                    Button("閉じる", systemImage: "xmark") { router.modal = nil }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("学習", action: startTraining)
                    .buttonStyle(.glassProminent)
                    .disabled(allowed.isEmpty || !allowed.contains(preset) || training.isBusy || photos.isEmpty)
            }
        }
        .onAppear(perform: load)
    }

    private func scene() -> GaussianScene? {
        let id = sceneID
        return try? context.fetch(FetchDescriptor<GaussianScene>(predicate: #Predicate { $0.id == id })).first
    }

    private func load() {
        let transforms = try? TransformsFile.read(from: store.transformsURL(sceneID))
        let count = transforms?.frames.count ?? 0
        photos = (1...max(count, 1)).prefix(count).map { store.imagesFolder(sceneID).appending(path: SceneStore.imageFileName(index: $0)) }
        if let transforms { imageSize = (transforms.w, transforms.h) }
        allowed = MemoryBudget.allowedPresets(frameCount: count, imageWidth: imageSize.width, imageHeight: imageSize.height)
        let current = scene()?.preset ?? .standard
        if allowed.contains(current) {
            preset = current
        } else if let best = TrainingPreset.allCases.last(where: allowed.contains) {
            preset = best
        }
    }

    private func startTraining() {
        guard let scene = scene(), !training.isBusy else { return }
        if !FileManager.default.fileExists(atPath: store.pointsURL(sceneID).path(percentEncoded: false)) {
            _ = try? CaptureWriter.buildPointCloud(store: store, sceneID: sceneID)
        }
        training.start(sceneID: scene.id, preset: preset, mode: .fresh)
        router.modal = .training(scene.id)
    }
}

private struct PhotoThumbnail: View {
    let url: URL
    @State private var image: UIImage?

    var body: some View {
        Color(.secondarySystemFill)
            .aspectRatio(3.0 / 4.0, contentMode: .fit)
            .overlay {
                if let image { Image(uiImage: image).resizable().scaledToFill() }
            }
            .clipShape(.rect(cornerRadius: 4))
            .task {
                let url = url
                image = await Task.detached(priority: .utility) { SceneImageLoader.photo(at: url, maxPixelSize: 240) }.value
            }
    }
}
