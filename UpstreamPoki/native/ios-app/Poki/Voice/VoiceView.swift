import AVFoundation
import SwiftUI

/// Settings for speaking with Nora and dictating into the composer.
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
                // Voice runs in the chat (the waveform button for a live conversation, the microphone
                // beside it for dictation). This page only says how it runs and keeps its options.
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
                        if micDenied { Text("Poki can't use the microphone. Allow it in Settings, Privacy, Microphone.").foregroundStyle(.orange) }
                        else if voice.canTalkLive {
                            Text("The waveform starts a live conversation with xiavis. The microphone next to the message field dictates text that you can review before sending.")
                        } else {
                            Text("Set up live voice in Models. Dictation in the message field works with every model.")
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
