import AVFoundation
import Combine
import SwiftUI
import UIKit

/// Settings for xiavis voice and dictation.
struct VoiceView: View {
    @Environment(AppModel.self) private var app
    /// Set when Voice is a sheet over Home: the Done button closes it.
    var close: (() -> Void)?
    /// Pushed in the Poki tab: no navigation stack or Done of its own.
    var embedded = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @State private var micDenied = AVAudioApplication.shared.recordPermission == .denied
    @State private var serviceName: String?
    @AppStorage(FieldDictation.buttonKey) private var dictationButton = FieldDictation.buttonShown

    private var voice: VoiceModel { app.voice }

    var body: some View {
        Group {
            if embedded { form } else { NavigationStack { form.toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { if let close { close() } else { dismiss() } } } } } }
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active {
                micDenied = AVAudioApplication.shared.recordPermission == .denied
                serviceName = voice.liveServiceName
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: ModelKeys.changed).receive(on: RunLoop.main)) { _ in
            serviceName = voice.liveServiceName
        }
    }

    private var form: some View {
        @Bindable var voice = voice
        return Form {
                // The home microphone works independently of a configured live model.
                Section {
                    NavigationLink {
                        ModelSettingsView()
                    } label: {
                        LabeledContent {
                            Text(verbatim: serviceName ?? "设置模型").foregroundStyle(.secondary)
                        } label: {
                            SettingsLabel("实时对话", systemImage: "waveform")
                        }
                    }
                    .accessibilityIdentifier("voice.models")
                    // Dictation runs on this iPhone with every model; its microphone sits beside Send.
                    Toggle(isOn: $dictationButton) { SettingsLabel("Show Dictation Button in Message Field", systemImage: "mic") }
                        .accessibilityIdentifier("voice.dictationButton")
                    Toggle(isOn: $voice.muted) { SettingsLabel("静音播报", systemImage: "speaker.slash") }
                    if micDenied, let settings = URL(string: UIApplication.openSettingsURLString) {
                        Button("打开系统设置") { openURL(settings) }.accessibilityIdentifier("voice.openSettings")
                    }
                } footer: {
                    Group {
                        if micDenied { Text("请在系统设置中允许 xiavis 使用麦克风。").foregroundStyle(.orange) }
                        else if serviceName != nil {
                            Text("点波形可在本机记待办、查安排，麦克风只填草稿。实时对话会发送语音给上面的服务，不能操作手机或记待办。")
                        } else {
                            Text("点波形可在本机记待办、查安排，麦克风只填草稿。需要实时对话时再登录 ChatGPT 或配置实时语音模型。")
                        }
                    }
                    .settingsFooter()
                }
                ActionButtonSection()
            }
            .navigationTitle("语音与听写")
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
