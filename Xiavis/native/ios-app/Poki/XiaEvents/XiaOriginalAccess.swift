import SwiftUI
import UIKit

/// A one-app, in-memory authorization for switching from xiavis to an authorized reader.
@MainActor
final class XiaOriginalAccess: ObservableObject {
    struct Boundary {
        let state: @MainActor () -> UIApplication.State
        let permits: @MainActor (String) -> Bool
        let revision: @MainActor () -> UInt64?
        let confirm: @MainActor (String) async -> Bool
        let changed: @MainActor () -> Void
    }

    static let shared = XiaOriginalAccess(boundary: Boundary(
        state: { UIApplication.shared.applicationState },
        permits: { app in
            UIApplication.shared.isProtectedDataAvailable && !HistoryCapture.shared.screenOff &&
                XiaHistoryPolicy.allows(.original, app: app)
        },
        revision: { HistoryCapture.summaryAccessRevision },
        confirm: { app in
            await HistoryLock.shared.confirm("允许已连接的外部智能体在 10 分钟内读取 \(app) 的原文")
        },
        changed: { HistoryCapture.sharingChanged() }
    ))

    struct Window {
        let app: String
        let expiresAt: Date
        fileprivate let deadline: ContinuousClock.Instant
    }

    private struct Request: Equatable {
        let app: String
        let id = UUID()
    }

    @Published private(set) var window: Window?
    @Published private var pending: Request?
    var isAuthorizing: Bool { pending != nil }
    private let boundary: Boundary
    private let clock = ContinuousClock()
    private var expiration: Task<Void, Never>?

    init(boundary: Boundary) {
        self.boundary = boundary
    }

    var activeApp: String? {
        guard let window, clock.now < window.deadline, boundary.permits(window.app) else { return nil }
        return window.app
    }

    /// The system prompt authenticates just this request. It never unlocks history for other agents.
    @discardableResult
    func authorize(app: String) async -> Bool {
        let app = app.lowercased()
        guard pending == nil, !Task.isCancelled, boundary.state() == .active,
              boundary.permits(app), let revision = boundary.revision() else { return false }
        let request = Request(app: app)
        pending = request
        // Switching apps is expected after approval, but invalidates an unfinished prompt.
        let observer = NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                if self?.pending == request { self?.pending = nil }
            }
        }
        defer {
            NotificationCenter.default.removeObserver(observer)
            if pending == request { pending = nil }
        }
        guard await boundary.confirm(app) else { return false }
        // LocalAuthentication can finish just before iOS dismisses the system sheet.
        for _ in 0..<20 {
            guard pending == request, !Task.isCancelled else { return false }
            if boundary.state() != .inactive { break }
            do { try await Task.sleep(for: .milliseconds(50)) } catch { return false }
        }
        guard !Task.isCancelled, boundary.state() == .active, boundary.permits(app),
              boundary.revision() == revision, pending == request else { return false }

        expiration?.cancel()
        let deadline = clock.now.advanced(by: .seconds(600))
        window = Window(app: app, expiresAt: Date().addingTimeInterval(600), deadline: deadline)
        boundary.changed()
        expiration = Task { [weak self, clock] in
            try? await clock.sleep(until: deadline)
            guard !Task.isCancelled, self?.window?.deadline == deadline else { return }
            self?.revoke()
        }
        return true
    }

    func revoke(app: String? = nil) {
        let app = app?.lowercased()
        if let pending, app == nil || pending.app == app { self.pending = nil }
        if let window, app == nil || window.app == app {
            expiration?.cancel()
            expiration = nil
            self.window = nil
            boundary.changed()
        }
    }
}
