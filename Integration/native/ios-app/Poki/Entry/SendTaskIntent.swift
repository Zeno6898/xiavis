import AppIntents

struct SendTaskToPokiIntent: AppIntent {
    static let title = LocalizedStringResource("Ask xiavis", table: "Entry")
    static let description = IntentDescription(LocalizedStringResource("Open xiavis with your question in the message field.", table: "Entry"))
    static let openAppWhenRun = true
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: LocalizedStringResource("Question", table: "Entry"),
               requestValueDialog: IntentDialog(LocalizedStringResource("What would you like to ask xiavis?", table: "Entry")))
    var task: String

    static var parameterSummary: some ParameterSummary {
        Summary("Ask xiavis \(\.$task)", table: "Entry")
    }

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        MessageFieldAsk.shared.ask(prefill: task)
        PokiEntry.shared.ask(.show)
        return .result()
    }
}

struct PokiShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: TalkToPokiIntent(),
                    phrases: ["Talk to \(.applicationName)", "Start talking to \(.applicationName)"],
                    shortTitle: LocalizedStringResource("Talk to xiavis", table: "Entry"), systemImageName: "waveform.circle")
        AppShortcut(intent: TalkHereIntent(),
                    phrases: ["\(.applicationName) Anytime", "Talk to \(.applicationName) without leaving this app"],
                    shortTitle: LocalizedStringResource("xiavis Anytime", table: "Entry"), systemImageName: "waveform.badge.mic")
        AppShortcut(intent: SendTaskToPokiIntent(),
                    phrases: ["Ask \(.applicationName) a question"],
                    shortTitle: LocalizedStringResource("Ask xiavis", table: "Entry"), systemImageName: "text.bubble")
    }

    static let shortcutTileColor: ShortcutTileColor = .blue
}

#if POKI_SIRI_TOOLS
@available(iOS 27.3, *)
extension SendTaskToPokiIntent: ToolIntent {}
#endif
