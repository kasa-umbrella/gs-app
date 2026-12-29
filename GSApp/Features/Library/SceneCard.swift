import CoreGraphics
import GSModel
import SwiftUI

struct SceneCard: View {
    let scene: GaussianScene
    let isSelecting: Bool
    let isSelected: Bool
    /// The newest training render, while this scene is training.
    let livePreview: CGImage?

    @State private var image: UIImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            SquareImage(image: livePreview.map { UIImage(cgImage: $0) } ?? image)
                .overlay(alignment: .bottomTrailing) {
                    if isSelecting {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .font(.title2)
                            .symbolRenderingMode(isSelected ? .multicolor : .monochrome)
                            .foregroundStyle(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.white))
                            .background(Circle().fill(isSelected ? .white : .clear).padding(3))
                            .shadow(radius: 2)
                            .padding(8)
                    }
                }
            Text(scene.name)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .padding(.top, 4)
            subtitle
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(height: 18, alignment: .leading)
        }
        .contentShape(.rect)
        .task(id: "\(scene.status.rawValue)-\(scene.updatedAt.timeIntervalSince1970)") {
            let id = scene.id
            image = await Task.detached(priority: .utility) { SceneImageLoader.cardImage(for: id) }.value
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    @ViewBuilder
    private var subtitle: some View {
        switch scene.status {
        case .ready:
            Text(scene.createdAt.formatted(.dateTime.month().day()))
        case .training:
            ProgressView(value: scene.progress)
        case .interrupted:
            Text(scene.hasScene ? "再学習を中断" : "中断")
        case .failed:
            Text(scene.hasScene ? "再学習に失敗" : "学習できませんでした")
        case .capturing:
            Text("未学習")
        }
    }
}
