import AppIntents

struct ReconnectPokiIntent: AppIntent {
    static let title = LocalizedStringResource("重新连接 xiavis", table: "Entry")
    static let description = IntentDescription(LocalizedStringResource("检查并尝试恢复 xiavis 的本地读屏连接。", table: "Entry"))
    static let openAppWhenRun = false
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Bool> {
        guard let app = AskPoki.app else {
            return .result(value: false)
        }
        return .result(value: await HistoryCollector.shared.reconnect(app, by: "重新连接 xiavis"))
    }
}
