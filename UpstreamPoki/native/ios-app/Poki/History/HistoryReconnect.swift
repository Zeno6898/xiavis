import Foundation
import SwiftUI

/// The owner's Shortcut targets this app's reconnect intent through Shortcuts.
@MainActor
final class HistoryReconnect: ObservableObject {
    static let shared = HistoryReconnect()
    static var shortcutName: String { shared.configuredShortcutName }
    private let configuredShortcutName: String = {
        let defaults = UserDefaults.standard
        let key = "xia.history.reconnect.shortcutName"
        if let saved = defaults.string(forKey: key) { return saved }
        // Existing personal automations keep calling the Shortcut that was already installed.
        let hasExistingShortcut = defaults.object(forKey: "history.reconnect.at") != nil || defaults.bool(forKey: "loopback.cellularAsked")
        let name = hasExistingShortcut ? "xiavis回环" : "xiavis 回环"
        defaults.set(name, forKey: key)
        return name
    }()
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

    var canRun: Bool { asked || lastAt != nil }
    var isSetUp: Bool { lastAt != nil && lastWorked }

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
