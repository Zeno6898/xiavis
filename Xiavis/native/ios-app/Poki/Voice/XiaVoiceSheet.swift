import AVFoundation
import Combine
import SwiftUI
import UIKit

enum XiaVoiceExit {
    case close, chat(String), live, today
}

/// Each request owns a single final result. A recognizer can call back after cancellation,
/// after a retry, or several times while the transcript is still changing.
struct XiaVoiceInput {
    enum Phase { case idle, asking, listening, finishing, draft }
    private(set) var phase = Phase.idle
    private(set) var key: UUID?
    var text = ""
    private var retryDraft: String?

    mutating func request(keepingDraft: Bool = true) -> UUID {
        // A permission denial or failed microphone start must not erase a typed draft.
        // Never restore a previously completed command into the composer.
        retryDraft = keepingDraft && (phase == .draft || phase == .idle) ? text : nil
        let id = UUID()
        key = id
        text = ""
        phase = .asking
        return id
    }

    mutating func begin(_ id: UUID) -> Bool {
        guard key == id, phase == .asking else { return false }
        phase = .listening
        return true
    }

    mutating func partial(_ value: String, key id: UUID) -> Bool {
        guard key == id, phase == .listening, !value.isEmpty, value != text else { return false }
        text = value
        return true
    }

    mutating func finish(_ id: UUID) -> Bool {
        guard key == id, phase == .listening else { return false }
        phase = .finishing
        return true
    }

    mutating func takeFinal(_ value: String?, key id: UUID) -> String? {
        guard key == id, phase == .listening || phase == .finishing else { return nil }
        cancel()
        guard let final = value?.trimmingCharacters(in: .whitespacesAndNewlines), !final.isEmpty else { return nil }
        text = final
        return final
    }

    mutating func cancel() {
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let retryDraft {
            text = retryDraft
        }
        retryDraft = nil
        key = nil
        phase = .draft
    }
}

/// A single, foreground-only utterance. The live model is a separate, explicit choice.
@MainActor
struct XiaVoiceSheet: View {
    let startAutomatically: Bool
    let exit: (XiaVoiceExit) -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var verticalSize
    @ScaledMetric(relativeTo: .title) private var waveSize: CGFloat = 38
    @State private var input = XiaVoiceInput()
    @State private var reply: XiaTodayCommand.Reply?
    @State private var issue: String?
    @State private var denied = false
    @State private var permission: Task<Void, Never>?
    @State private var silence: Task<Void, Never>?
    @State private var timeout: Task<Void, Never>?
    @State private var pendingStart: UUID?
    @State private var active = false
    @State private var engine: Dictation?
    @State private var speaker = Dictation()
    @FocusState private var editing: Bool
    @State private var focusDraftOnAppear = false
    @State private var configuringVoice = false
    @State private var liveService: String?

    private var text: String { input.text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    if let reply, !reply.isError {
                        result(reply)
                    } else {
                        capture
                    }
                    if input.phase != .asking, input.phase != .finishing, !model.voice.isOn {
                        liveConversation
                    }
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: 510)
                .padding(.horizontal, typeSize.isAccessibilitySize ? 16 : 22)
                .padding(.vertical, verticalSize == .compact ? 14 : 28)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollBounceBehavior(.basedOnSize)
            .background(XiaStyle.canvas.ignoresSafeArea())
            .tint(XiaStyle.accent)
            .navigationDestination(isPresented: $configuringVoice) {
                ModelSettingsView()
            }
            .navigationTitle("本机语音")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if editing {
                    ToolbarItem(placement: .keyboard) {
                        Button("收起键盘") { editing = false }
                    }
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { leave(.close) }.accessibilityIdentifier("voice.close")
                }
            }
        }
        .interactiveDismissDisabled(input.key != nil)
        .sensoryFeedback(.impact(weight: .light), trigger: reply) { _, current in
            current?.isError == false
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            active = phase == .active
            if phase == .active {
                liveService = model.voice.liveServiceName
                if let id = pendingStart { begin(id) }
                else if startAutomatically, input.phase == .idle, !configuringVoice { request() }
            } else if phase == .background || (input.phase != .asking && input.phase != .idle) {
                interrupt()
            }
        }
        .onChange(of: configuringVoice) { _, showing in
            if !showing { liveService = model.voice.liveServiceName }
        }
        .onReceive(NotificationCenter.default.publisher(for: ModelKeys.changed).receive(on: RunLoop.main)) { _ in
            liveService = model.voice.liveServiceName
        }
        .onChange(of: model.voice.isOn) { _, isOn in
            if isOn { leave(.close) }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { note in
            if let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
               type == AVAudioSession.InterruptionType.began.rawValue { interrupt() }
        }
        .onDisappear { stop() }
    }

    private var liveConversation: some View {
        let service = liveService
        return VStack(alignment: .leading, spacing: 4) {
            Button {
                if let service, model.voice.liveServiceName == service {
                    leave(.live)
                } else {
                    // Stop local capture before opening any login sheet. The current draft is retained.
                    editing = false
                    stop()
                    configuringVoice = true
                }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "waveform")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(XiaStyle.accent)
                        .frame(width: 36, height: 36)
                        .background(XiaStyle.mist, in: .rect(cornerRadius: 12))
                        .accessibilityHidden(true)
                    Text(service == nil ? "设置实时对话" : "开始实时对话")
                        .font(.body.weight(.semibold)).foregroundStyle(XiaStyle.ink)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold)).foregroundStyle(XiaStyle.secondary)
                        .accessibilityHidden(true)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier(service == nil ? "voice.setup" : "voice.live")
            Text(service.map { "接下来的语音会发给 \($0)，转写会保存在对话中。通话不操作手机或读取本机记录。结束后，明确的安排可一键记为待办。" }
                 ?? "本机记待办、查安排无需账号。想连续聊天，可登录并选用 ChatGPT，或配置支持实时语音的模型。")
                .font(.footnote).foregroundStyle(XiaStyle.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, typeSize.isAccessibilitySize ? 0 : 48)
        }
        .multilineTextAlignment(.leading)
        .padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 16)
        .xiaSurface(radius: 20)
    }

    private var listeningMark: some View {
        let compact = verticalSize == .compact
        let diameter: CGFloat = compact ? 82 : 136
        return ZStack {
            Circle().fill(RadialGradient(colors: [XiaStyle.accent.opacity(0.18), XiaStyle.accent.opacity(0.03)],
                                         center: .center, startRadius: 0, endRadius: diameter / 2))
            Circle().strokeBorder(XiaStyle.accent.opacity(0.10), lineWidth: 0.75)
            Circle()
                .fill(XiaStyle.paper)
                .overlay { Circle().strokeBorder(XiaStyle.hairline, lineWidth: 0.7) }
                .padding(diameter * 0.135)
            Image(systemName: "waveform")
                .font(.system(size: min(waveSize, diameter * 0.32), weight: .medium))
                .foregroundStyle(XiaStyle.accent)
                .symbolEffect(.variableColor, options: .repeating,
                              isActive: input.phase == .listening && !reduceMotion)
        }
        .frame(width: diameter, height: diameter)
        .accessibilityHidden(true)
    }

    private func voiceButton(_ title: LocalizedStringKey, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.body.weight(.semibold))
                .padding(.horizontal, 16).padding(.vertical, 12)
                .frame(minHeight: 50)
                .foregroundStyle(.white)
                .background(XiaStyle.navy, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private var typeInstead: some View {
        Button("改用文字", systemImage: "keyboard") {
            stop()
            issue = nil
            focusDraftOnAppear = true
        }
        .font(.subheadline.weight(.medium))
        .frame(minHeight: 44)
        .accessibilityIdentifier("voice.type")
    }

    @ViewBuilder private var capture: some View {
        switch input.phase {
        case .asking:
            ProgressView("正在获取语音权限…").padding(.vertical, 30)
            typeInstead
        case .listening, .finishing:
            listeningMark
            VStack(spacing: 10) {
                Text(text.isEmpty ? "正在听" : text)
                    .font(.title2.weight(.medium))
                    .foregroundStyle(XiaStyle.ink)
                    .fixedSize(horizontal: false, vertical: true)
                if input.phase == .listening {
                    Text(text.isEmpty ? "试试「今天先做什么」或「我在等谁回复」" : "说完稍等一下，我会自动处理。")
                        .font(.subheadline)
                        .foregroundStyle(XiaStyle.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if input.phase == .listening {
                VStack(spacing: 6) {
                    voiceButton("说完了", icon: "stop.fill") {
                        if let id = input.key { finish(id) }
                    }
                    .accessibilityIdentifier("voice.finish")
                    typeInstead
                }
            } else {
                ProgressView("正在确认最后几个字…").font(.subheadline)
                typeInstead
            }
        case .idle, .draft:
            if let issue {
                VStack(spacing: 6) {
                    Label(issue, systemImage: "info.circle")
                        .font(.callout)
                        .multilineTextAlignment(.leading)
                        .foregroundStyle(XiaStyle.secondary)
                    if denied, let settings = URL(string: UIApplication.openSettingsURLString) {
                        Button("打开系统设置") { openURL(settings) }
                            .font(.callout.weight(.medium)).frame(minHeight: 44)
                    }
                }
            }
            TextField("也可以输入或修改文字", text: $input.text, axis: .vertical)
                .textFieldStyle(.plain).lineLimit(1...6).focused($editing)
                .multilineTextAlignment(.leading)
                .foregroundStyle(XiaStyle.ink)
                .padding(.horizontal, 16).padding(.vertical, 13)
                .frame(minHeight: 52)
                .xiaSurface(radius: 16)
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(XiaStyle.accent.opacity(editing ? 0.55 : 0), lineWidth: 1)
                        .allowsHitTesting(false)
                }
                .accessibilityIdentifier("voice.draft")
                .onAppear {
                    // The text field only exists in the draft state.
                    if focusDraftOnAppear { editing = true; focusDraftOnAppear = false }
                }
                .onChange(of: input.text) { _, _ in
                    if editing {
                        speaker.stopSpeaking()
                        if !denied { issue = nil }
                    }
                }
            if !text.isEmpty {
                VStack(spacing: 6) {
                    Button(XiaTodayCommand.voiceIntent(text) != nil ? "按文字处理" : "记为待办", systemImage: "checkmark.circle") {
                        process(text, saveDraft: true)
                    }
                    .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).controlSize(.large)
                    .tint(XiaStyle.navy)
                    .accessibilityIdentifier("voice.save")
                    Button("带到对话草稿", systemImage: "bubble.left") { leave(.chat(text)) }
                        .font(.subheadline.weight(.medium)).frame(minHeight: 44)
                        .accessibilityIdentifier("voice.chat")
                }
            }
            if text.isEmpty && !denied {
                voiceButton("开始说话", icon: "mic", action: request)
                    .accessibilityIdentifier("voice.listen")
            } else {
                Button(denied ? "重试语音" : "重新说", systemImage: "mic", action: request)
                    .font(.subheadline.weight(.medium)).frame(minHeight: 44)
                    .accessibilityIdentifier("voice.listen")
            }
        }
    }

    @ViewBuilder private func result(_ reply: XiaTodayCommand.Reply) -> some View {
        XiaChatTodayCard(reply: reply, correct: {
            self.reply = nil
            editing = true
        }, dismissLocal: {
            speaker.stopSpeaking()
            self.reply = nil
            input.text = ""
        })
        .environment(\.openXiaToday, { leave(.today) })
        .multilineTextAlignment(.leading)
        .accessibilityIdentifier("voice.result")
        voiceButton("再说一句", icon: "mic", action: request)
    }

    private func request() {
        guard active, input.key == nil, !model.voice.isOn else { return }
        editing = false
        focusDraftOnAppear = false
        speaker.stopSpeaking()
        let id = input.request(keepingDraft: reply == nil || reply?.isError == true)
        reply = nil
        issue = nil
        denied = false
        permission = Task {
            let allowed = await Dictation.allowed()
            guard !Task.isCancelled, input.key == id else { return }
            guard allowed else {
                denied = true
                stop()
                issue = "语音需要麦克风和语音识别权限，也可以直接打字。"
                return
            }
            // System permission sheets briefly move the scene to inactive.
            if active { begin(id) }
            else { pendingStart = id }
        }
    }

    private func begin(_ id: UUID) {
        guard input.begin(id) else { return }
        pendingStart = nil
        guard !model.voice.isOn, UIApplication.shared.isProtectedDataAvailable else { interrupt(); return }
        let recorder = Dictation()
        engine = recorder
        model.background.pauseAudio()
        recorder.onHeard = { value in
            guard input.partial(value, key: id) else { return }
            silence?.cancel()
            silence = Task {
                try? await Task.sleep(for: .milliseconds(1800))
                guard !Task.isCancelled else { return }
                finish(id)
            }
        }
        recorder.onRecognitionEnded = { value in
            guard input.key == id else { return }
            let final = input.takeFinal(value, key: id)
            stop()
            guard let final, active, UIApplication.shared.isProtectedDataAvailable else {
                issue = text.isEmpty ? "没听清，请再说一次或打字。" : "没听完整，已保留文字，请核对后再处理。"
                return
            }
            process(final)
        }
        do {
            try recorder.listenOnDevice()
            timeout = Task {
                try? await Task.sleep(for: .seconds(30))
                guard !Task.isCancelled else { return }
                finish(id)
            }
        } catch {
            stop()
            issue = "本机语音识别暂时不可用，可以直接打字。"
        }
    }

    private func finish(_ id: UUID) {
        guard input.finish(id) else { return }
        silence?.cancel()
        timeout?.cancel()
        engine?.endInput()
        timeout = Task {
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled, input.key == id else { return }
            interrupt()
        }
    }

    private func process(_ command: String, saveDraft: Bool = false) {
        editing = false
        guard active, UIApplication.shared.isProtectedDataAvailable, input.key == nil,
              reply == nil || reply?.isError == true else { return }
        let handled = XiaTodayCommand.handleVoice(command)
        guard let answer = handled ?? (saveDraft ? XiaTodayCommand.saveDraft(command) : nil) else {
            issue = "这句话还没保存。可以修改文字、记为待办，或带到对话。"
            return
        }
        speaker.stopSpeaking()
        reply = answer
        issue = answer.isError ? answer.message : nil
        if !model.voice.muted { speaker.speak(answer.spoken) }
    }

    private func interrupt() {
        if input.key != nil { issue = "语音已中断，没有自动保存。可以重新说或用文字继续。" }
        stop()
    }

    private func stop() {
        input.cancel()
        permission?.cancel()
        permission = nil
        pendingStart = nil
        silence?.cancel()
        silence = nil
        timeout?.cancel()
        timeout = nil
        speaker.stopSpeaking()
        if let recorder = engine {
            recorder.onHeard = nil
            recorder.onRecognitionEnded = nil
            recorder.cancel()
            engine = nil
            if !model.voice.isOn { model.background.resumeAudio() }
        }
    }

    private func leave(_ destination: XiaVoiceExit) {
        stop()
        exit(destination)
    }
}
