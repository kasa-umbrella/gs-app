import Foundation
import Observation

/// Where the app is: the library's navigation stack and the full-screen flow on top of it.
@MainActor
@Observable
final class AppRouter {
    enum Modal: Identifiable, Hashable {
        /// Taking photos for a new scene, then reviewing them.
        case capture(UUID)
        /// Choosing the quality and starting training again from saved photos.
        case review(UUID)
        case training(UUID)

        var id: Self { self }
    }

    var path: [UUID] = []
    var modal: Modal?

    func showDetail(_ id: UUID) {
        modal = nil
        path = [id]
    }
}
