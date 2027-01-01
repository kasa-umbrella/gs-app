import GSCapture
import GSModel
import SwiftData
import SwiftUI

struct CaptureView: View {
    let sceneID: UUID
    @Binding var isReviewing: Bool

    @Environment(\.modelContext) private var context
    @Environment(AppRouter.self) private var router
    @State private var capture: CaptureSession?
    @State private var isFinishing = false
    @State private var isConfirmingCancel = false
    @State private var errorMessage: String?

    private var store: SceneStore { .shared }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let capture {
                ARCameraView(session: capture.session)
                    .ignoresSafeArea()
                overlay(capture)
            }
            if isFinishing {
                ProgressView()
                    .controlSize(.large)
                    .tint(.white)
                    .padding(24)
                    .glassEffect(.regular, in: .rect(cornerRadius: 16))
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .statusBarHidden()
        .onAppear(perform: begin)
        .onChange(of: isReviewing) { _, reviewing in
            // Back from review with "撮り直す": start over with no photos.
            if !reviewing { retake() }
        }
        .onChange(of: capture?.failure) { _, failure in
            if let failure { errorMessage = failure }
        }
        .confirmationDialog("撮影をやめる", isPresented: $isConfirmingCancel, titleVisibility: .hidden) {
            Button("撮影をやめる", role: .destructive, action: cancel)
        }
        .alert("保存できませんでした", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK") {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    @ViewBuilder
    private func overlay(_ capture: CaptureSession) -> some View {
        VStack(spacing: 0) {
            HStack {
                Button {
                    if capture.frameCount > 0 { isConfirmingCancel = true } else { cancel() }
                } label: {
                    Image(systemName: "xmark").font(.body.weight(.semibold)).frame(width: 44, height: 44)
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .accessibilityLabel("撮影をやめる")
                Spacer()
                // Prominent once there are enough photos.
                if capture.hasEnoughPhotos {
                    finishButton(capture).buttonStyle(.glassProminent)
                } else {
                    finishButton(capture).buttonStyle(.glass)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)

            if let hint = capture.hint {
                Text(hint.message)
                    .font(.headline)
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.8), radius: 4)
                    .padding(.top, 24)
                    .transition(.opacity)
            }
            Spacer()
            Button {
                capture.isPaused.toggle()
            } label: {
                ZStack {
                    Circle().stroke(.white.opacity(0.35), lineWidth: 4).frame(width: 72, height: 72)
                    Circle().trim(from: 0, to: capture.photoProgress)
                        .stroke(.white, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .frame(width: 72, height: 72)
                        .animation(.easeOut(duration: 0.2), value: capture.photoProgress)
                    if capture.isPaused {
                        Circle().fill(.red).frame(width: 60, height: 60)
                    } else {
                        RoundedRectangle(cornerRadius: 6).fill(.red).frame(width: 30, height: 30)
                    }
                }
            }
            .accessibilityLabel(capture.isPaused ? "撮影を再開" : "撮影を一時停止")
            .accessibilityValue("写真 \(capture.frameCount)枚")
            .disabled(capture.frameCount >= CaptureSession.maximumFrames)
            .padding(.bottom, 32)
        }
        .animation(.easeInOut(duration: 0.2), value: capture.hint)
    }

    private func finishButton(_ capture: CaptureSession) -> some View {
        Button(action: finish) {
            Image(systemName: "checkmark").font(.body.weight(.semibold)).frame(width: 44, height: 44)
        }
        .buttonBorderShape(.circle)
        .disabled(!capture.canFinish || isFinishing)
        .accessibilityLabel("撮影を終える")
    }

    private func scene() -> GaussianScene? {
        let id = sceneID
        return try? context.fetch(FetchDescriptor<GaussianScene>(predicate: #Predicate { $0.id == id })).first
    }

    private func begin() {
        guard capture == nil else { return }
        let session = CaptureSession(store: store, sceneID: sceneID)
        capture = session
        session.start()
    }

    private func retake() {
        guard let scene = scene() else { return }
        capture?.session.pause()
        try? store.resetCapture(sceneID)
        scene.frameCount = 0
        scene.orbitCenter = nil
        scene.subject = nil
        scene.rangeRadius = nil
        scene.touch()
        try? context.save()
        capture = nil
        begin()
    }

    private func finish() {
        guard let capture, !isFinishing else { return }
        isFinishing = true
        Task {
            do {
                let count = try await capture.finish(store: store)
                if let scene = scene() {
                    scene.frameCount = count
                    if let center = capture.orbitCenter { scene.orbitCenter = [center.x, center.y, center.z] }
                    scene.touch()
                    try? context.save()
                }
                isReviewing = true
            } catch {
                errorMessage = error.localizedDescription
            }
            isFinishing = false
        }
    }

    private func cancel() {
        let id = sceneID
        Task {
            await capture?.stop()
            if let scene = scene() {
                try? store.deleteScene(id)
                context.delete(scene)
                try? context.save()
            }
            router.modal = nil
        }
    }
}
