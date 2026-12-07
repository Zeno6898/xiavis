import AppIntents

struct ReconnectPokiIntent: AppIntent {
    static let title = LocalizedStringResource("重新连接xiavis", table: "Entry")
    static let description = IntentDescription(LocalizedStringResource("恢复xiavis的屏幕记录连接，并返回连接是否恢复。", table: "Entry"))
    static let openAppWhenRun = false
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Bool> {
        guard let app = AskPoki.app else {
            return .result(value: false)
        }
        return .result(value: await HistoryCollector.shared.reconnect(app, by: "重新连接xiavis"))
    }
}
