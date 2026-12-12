import Foundation

typealias LoopbackShortcut = HistoryReconnect

extension HistoryReconnect {
    static let recoveryReturn = URL(string: "xiaminger://loopback-recovery")!

    static var recoveryRun: URL {
        var components = URLComponents(string: "shortcuts://x-callback-url/run-shortcut")!
        components.queryItems = [
            URLQueryItem(name: "name", value: shortcutName),
            URLQueryItem(name: "x-success", value: recoveryReturn.absoluteString),
            URLQueryItem(name: "x-cancel", value: recoveryReturn.absoluteString),
            URLQueryItem(name: "x-error", value: recoveryReturn.absoluteString),
        ]
        return components.url!
    }

}
