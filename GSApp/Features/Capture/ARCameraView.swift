import ARKit
import SceneKit
import SwiftUI

/// The live camera image of an ARSession.
struct ARCameraView: UIViewRepresentable {
    let session: ARSession

    func makeUIView(context: Context) -> ARSCNView {
        let view = ARSCNView(frame: .zero)
        view.session = session
        view.automaticallyUpdatesLighting = false
        view.rendersCameraGrain = false
        view.scene = SCNScene()
        return view
    }

    func updateUIView(_ view: ARSCNView, context: Context) {}
}
