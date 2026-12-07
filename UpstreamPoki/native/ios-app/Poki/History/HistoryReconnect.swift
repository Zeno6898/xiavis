import Foundation
import SwiftUI

/// The owner's Shortcut targets this app's reconnect intent through Shortcuts.
@MainActor
final class HistoryReconnect: ObservableObject {
    static let shared = HistoryReconnect()
    static let shortcutName = "xiavis回环"
    static let shortcut = URL(string: "shortcuts://")!
    static var run: URL {
        var url = URLComponents(string: "shortcuts://run-shortcut")!
        url.queryItems = [URLQueryItem(name: "name", value: shortcutName)]
        return url.url!
    }

    @Published private(set) var lastAt: Date? = UserDefaults.standard.object(forKey: "history.reconnect.at") as? Date
    @Published private(set) var lastWorked = UserDefaults.standard.bool(forKey: "history.reconnect.ok")

    @Published var asked = UserDefaults.standard.bool(forKey: "loopback.cellularAsked") {
        didSet { UserDefaults.standard.set(asked, forKey: "loopback.cellularAsked") }
    }

    var canRun: Bool { asked || isSetUp }
    var isSetUp: Bool { lastAt != nil }

    func take() -> URL {
        asked = true
        return Self.shortcut
    }

    static func gated(_ enabled: Binding<Bool>, refused: Binding<Bool>) -> Binding<Bool> {
        Binding(
            get: { enabled.wrappedValue },
            set: { on in
                if on, !shared.isSetUp {
                    refused.wrappedValue = true
                } else {
                    enabled.wrappedValue = on
                }
            }
        )
    }

    func note(worked: Bool) {
        lastAt = Date()
        lastWorked = worked
        UserDefaults.standard.set(lastAt, forKey: "history.reconnect.at")
        UserDefaults.standard.set(worked, forKey: "history.reconnect.ok")
    }
}
