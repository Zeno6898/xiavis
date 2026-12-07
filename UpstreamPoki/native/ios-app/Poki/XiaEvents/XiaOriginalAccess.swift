import SwiftUI
import UIKit

/// A one-app, in-memory authorization for switching from XiaMingEr to a paired reader.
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
    private var pending: (app: String, id: UUID)?
    private var expiration: Task<Void, Never>?

    var activeApp: String? {
        guard let window, clock.now < window.deadline, UIApplication.shared.isProtectedDataAvailable,
              XiaHistoryPolicy.allows(.original, app: window.app) else { return nil }
        return window.app
    }

    func authorize(app: String) async {
        let app = app.lowercased()
        guard pending == nil, UIApplication.shared.applicationState == .active,
              UIApplication.shared.isProtectedDataAvailable, !HistoryCapture.shared.screenOff,
              XiaHistoryPolicy.allows(.original, app: app) else { return }
        let request = UUID()
        pending = (app, request)
        let confirmed = await HistoryLock.shared.confirm("允许 Nora 在 10 分钟内读取此 App 已授权的原文")
        guard pending?.id == request else { return }
        pending = nil
        guard confirmed, UIApplication.shared.applicationState != .background, UIApplication.shared.isProtectedDataAvailable,
              !HistoryCapture.shared.screenOff, XiaHistoryPolicy.allows(.original, app: app) else { return }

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
        if app == nil || pending?.app == app { pending = nil }
        if let window, app == nil || window.app == app {
            expiration?.cancel()
            expiration = nil
            self.window = nil
            HistoryCapture.sharingChanged()
        }
    }
}
