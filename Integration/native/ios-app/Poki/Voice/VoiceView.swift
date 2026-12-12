import AVFoundation
import SwiftUI

/// Settings for xiavis voice and dictation.
struct VoiceView: View {
    @Environment(AppModel.self) private var app
    /// Set when Voice is a sheet over Home: the Done button closes it.
    var close: (() -> Void)?
    /// Pushed in the Poki tab: no navigation stack or Done of its own.
    var embedded = false
    @State private var micDenied = false
    @AppStorage(FieldDictation.buttonKey) private var dictationButton = FieldDictation.buttonShown

    private var voice: VoiceModel { app.voice }

    var body: some View {
        if embedded { form } else { NavigationStack { form.toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { if let close { close() } else { dismiss() } } } } } }
    }

    private var form: some View {
        @Bindable var voice = voice
        return Form {
                // The home microphone works independently of a configured live model.
                Section {
                    LabeledContent {
                        if voice.usesChatGPTSubscription {
                            Text(CodexAccount.accessToken == nil ? AppLocalization.text("Sign In Again") : "ChatGPT")
                                .foregroundStyle(Color.secondary)
                        } else {
                            Text(voice.canTalkLive ? (VoiceDirect.account == .openai ? AppLocalization.text(LocalizedStringResource("OpenAI key")) : VoiceDirect.account?.name ?? AppLocalization.text(LocalizedStringResource("Realtime"))) : AppLocalization.text(LocalizedStringResource("Not Available")))
                                .foregroundStyle(voice.canTalkLive ? Color.secondary : Color.orange)
                        }
                    } label: {
                        SettingsLabel("Live Voice", systemImage: "waveform")
                    }
                    // Dictation runs on this iPhone with every model; its microphone sits beside Send.
                    Toggle(isOn: $dictationButton) { SettingsLabel("Show Dictation Button in Message Field", systemImage: "mic") }
                        .accessibilityIdentifier("voice.dictationButton")
                    Toggle(isOn: $voice.muted) { SettingsLabel("Mute xiavis voice", systemImage: "speaker.slash") }
                } footer: {
                    Group {
                        if micDenied { Text("请在系统设置中允许 xiavis 使用麦克风。").foregroundStyle(.orange) }
                        else if voice.canTalkLive {
                            Text("首页语音在本机记待办、查安排。实时对话使用已配置的模型。对话框里的麦克风只把语音转成草稿。")
                        } else {
                            Text("首页语音在本机记待办、查安排，不需要账号。对话框里的麦克风用于听写，需要实时对话时再配置模型。")
                        }
                    }
                    .settingsFooter()
                }
                ActionButtonSection()
            }
            .navigationTitle(AppLocalization.text("Dictation & Mute"))
            .navigationBarTitleDisplayMode(.inline)
    }

    @Environment(\.dismiss) private var dismiss

    private var symbol: String {
        switch voice.phase {
        case .off: "waveform.slash"
        case .connecting: "antenna.radiowaves.left.and.right"
        case .listening, .hearing: "waveform"
        case .thinking: "hand.tap.fill"
        case .speaking: "speaker.wave.2.fill"
        case .lost: "exclamationmark.triangle.fill"
        }
    }

    private static func icon(_ role: VoiceLine.Role) -> String {
        switch role {
        case .you: "person.wave.2"
        case .poki: "pawprint.fill"
        case .tool: "hand.tap"
        case .note: "info.circle"
        }
    }
}

struct VoiceAdvancedRows: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        if let ms = app.voice.lastTurnMS {
            LabeledContent { Text(verbatim: "\(ms) ms") } label: { SettingsLabel("Last Answer", systemImage: "timer") }
        }
    }
}

private extension View {
    /// Liquid Glass on iOS 26; the bordered prominent style before it.
    @ViewBuilder func prominentGlass() -> some View {
        if #available(iOS 26, *) { buttonStyle(.glassProminent) } else { buttonStyle(.borderedProminent) }
    }
}
