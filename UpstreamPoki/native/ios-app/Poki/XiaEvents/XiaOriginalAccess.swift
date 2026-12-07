import SwiftUI
import UIKit

/// A one-app, in-memory authorization for switching from xiavis to an authorized reader.
@MainActor
final class XiaOriginalAccess: ObservableObject {
    static let shared = XiaOriginalAccess()

    struct Window {
        let app: String
        let expiresAt: Date
        fileprivate let deadline: ContinuousClock.Instant
    }

    @Published private(set) var window: Window?
    private let clock = ContinuousClock()
    private var expiration: Task<Void, Never>?

    var activeApp: String? {
        guard let window, clock.now < window.deadline, UIApplication.shared.isProtectedDataAvailable,
              XiaHistoryPolicy.allows(.original, app: window.app) else { return nil }
        return window.app
    }

    func authorize(app: String) {
        let app = app.lowercased()
        guard UIApplication.shared.applicationState == .active,
              UIApplication.shared.isProtectedDataAvailable, !HistoryCapture.shared.screenOff,
              XiaHistoryPolicy.allows(.original, app: app) else { return }

        expiration?.cancel()
        let deadline = clock.now.advanced(by: .seconds(600))
        window = Window(app: app, expiresAt: Date().addingTimeInterval(600), deadline: deadline)
        HistoryCapture.sharingChanged()
        expiration = Task { [weak self, clock] in
            try? await clock.sleep(until: deadline)
            guard !Task.isCancelled, self?.window?.deadline == deadline else { return }
            self?.revoke()
        }
    }

    func revoke(app: String? = nil) {
        let app = app?.lowercased()
        if let window, app == nil || window.app == app {
            expiration?.cancel()
            expiration = nil
            self.window = nil
            HistoryCapture.sharingChanged()
        }
    }
}
