import GSModel
import SwiftUI

/// Taking photos, then reviewing them, in one full-screen flow.
struct CaptureFlowView: View {
    let sceneID: UUID
    @State private var isReviewing = false

    var body: some View {
        NavigationStack {
            CaptureView(sceneID: sceneID, isReviewing: $isReviewing)
                .navigationDestination(isPresented: $isReviewing) {
                    ReviewView(sceneID: sceneID, origin: .capture)
                }
        }
    }
}
