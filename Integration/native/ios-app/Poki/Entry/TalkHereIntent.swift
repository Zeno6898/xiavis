import AppIntents
import AVFAudio
import UIKit

/// Starts a live conversation from the Action Button, Shortcuts, or Siri.
struct TalkHereIntent: AudioRecordingIntent, LiveActivityIntent, ForegroundContinuableIntent {
    static let title = LocalizedStringResource("xiavis Anytime", table: "Entry")
    static let description = IntentDescription(LocalizedStringResource("Start a voice conversation with xiavis. Run this shortcut again to end the conversation.", table: "Entry"))
    static let openAppWhenRun = false
    @available(iOS 26.0, *)
    static var supportedModes: IntentModes { [.background, .foreground(.dynamic)] }
    // The Action Button works while the iPhone is locked: the talk starts once it is unlocked.
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let app = AskPoki.app, let chat = AskPoki.chat else {
            return try await openPoki(LocalizedStringResource("xiavis 还在启动，请稍后再试。", table: "Entry"))
        }
        if app.voice.finishOpeningDictation() { return .result() }
        if app.voice.isOn {
            AppLog.shared.add("voice", "Poki Anytime ended the talk")
            app.stopFromOutside("Poki Anytime ended the talk")
            return .result()
        }
        if let why = Self.whyPokiOpens(app, chat) { return try await openPoki(why) }
        VoiceOpeningFeedback.vibrate()
        AppLog.shared.add("voice", "Talk Here: starting a talk with Poki in the background")
        let outcome = await app.talkHere(presentSpeechPermission: presentSpeechPermission)
        switch outcome {
        case .liveActivityUnavailable:
            return try await openPoki(LocalizedStringResource("无法在锁屏显示实时语音，正在打开 xiavis。", table: "Entry"))
        case .microphoneUnavailable:
            return try await handleBackgroundMicrophoneUnavailable()
        case .lost(let why):
            throw TalkHereError(why: why)
        case .superseded, .ended, .started:
            return .result()
        }
    }

    @MainActor
    private func handleBackgroundMicrophoneUnavailable() async throws -> IntentResultContainer<Never, Never, Never, Never> {
        let openWords = LocalizedStringResource("后台无法使用麦克风，正在打开 xiavis。", table: "Entry")
        let errorWords = LocalizedStringResource("后台无法使用麦克风，请打开 xiavis 继续。", table: "Entry")
        if #available(iOS 26.0, *), systemContext.currentMode.canContinueInForeground {
            do {
                return try await openPoki(openWords)
            } catch {
                AppLog.shared.add("voice", "Talk Here could not open Poki after background microphone failure: \(error.localizedDescription)")
                throw TalkHereError(why: AppLocalization.text(errorWords))
            }
        }
        throw TalkHereError(why: AppLocalization.text(errorWords))
    }

    @MainActor
    private func presentSpeechPermission(_ request: @MainActor () async -> Bool) async -> Bool {
        if UIApplication.shared.applicationState == .active { return await request() }
        let dialog = IntentDialog(LocalizedStringResource("打开 xiavis 允许本机听写。连接失败时可保留语音草稿。", table: "Entry"))
        do {
            if #available(iOS 26.0, *) {
                let mode = systemContext.currentMode
                if mode != .foreground {
                    guard mode.canContinueInForeground else { return false }
                    try await continueInForeground(dialog, alwaysConfirm: false)
                }
                return await request()
            }
            return try await requestToContinueInForeground(dialog, continuation: request)
        } catch {
            return false
        }
    }

    /// Why the talk has to start in Poki instead, in the words the shortcut shows; nil when it can start here.
    @MainActor
    private static func whyPokiOpens(_ app: AppModel, _ chat: ChatModel) -> LocalizedStringResource? {
        if app.pairingUnderWay { return LocalizedStringResource("请先完成当前的手机配对。", table: "Entry") }
        if !app.voice.canTalkLive { return LocalizedStringResource("正在打开本机语音，可直接记待办或设置实时对话。", table: "Entry") }
        if chat.running || ChatModel.delegatedBusy != nil { return LocalizedStringResource("xiavis 正在处理上一条消息。", table: "Entry") }
        if AVAudioApplication.shared.recordPermission != .granted { return LocalizedStringResource("请允许 xiavis 使用麦克风。", table: "Entry") }
        return nil
    }

    /// Opens Poki, where Talk to Poki takes over (PokiEntry): it starts the talk, or shows what stands in its way.
    @MainActor
    private func openPoki(_ words: LocalizedStringResource) async throws -> IntentResultContainer<Never, Never, Never, Never> {
        AppLog.shared.add("voice", "Talk Here opens Poki: \(String(localized: words))")
        PokiEntry.shared.ask(.talk)
        if #available(iOS 26.0, *) {
            try await continueInForeground(IntentDialog(words), alwaysConfirm: false)
        } else {
            throw needsToContinueInForegroundError(IntentDialog(words), continuation: nil)
        }
        return .result()
    }
}

/// The talk could not connect: the shortcut says why, in the talk's own words.
private struct TalkHereError: LocalizedError {
    let why: String
    var errorDescription: String? { why }
}

#if POKI_SIRI_TOOLS
// A tool for Siri AI. This is what @AppIntent(.tool) adds, written out: the macro needs iOS 27.3,
// and Poki runs from iOS 18, so only the conformance is limited to 27.3 and the intent stays
// available (with its App Shortcut and control) on earlier versions.
@available(iOS 27.3, *)
extension TalkHereIntent: ToolIntent {}
#endif
