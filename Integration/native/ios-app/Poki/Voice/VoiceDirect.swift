import AVFoundation
import Foundation
import Speech

/// An account live voice can run on: an OpenAI API key, or a custom provider whose service has the
/// Realtime API (at its first address).
enum VoiceAccount: Hashable, Sendable {
    case openai
    case custom(UUID)

    /// Where this account's voice settings are kept: OpenAI's under the original names.
    var storeSuffix: String {
        switch self {
        case .openai: ""
        case .custom(let id): ".custom.\(id.uuidString)"
        }
    }

    var name: String { name(in: .live) }

    func name(in storage: PokiStorage = .live) -> String {
        switch self {
        case .openai: "OpenAI"
        case .custom(let id): CustomProviders.provider(id, storage: storage)?.displayName ?? AppLocalization.text(LocalizedStringResource("Custom Endpoint"))
        }
    }

    /// The Realtime API's base address.
    var base: URL? { base(in: .live) }

    func base(in storage: PokiStorage = .live) -> URL? {
        switch self {
        case .openai: URL(string: "https://api.openai.com/v1")
        case .custom(let id): CustomProviders.provider(id, storage: storage)?.primary.flatMap { URL(string: $0.normalized) }
        }
    }
}

/// Voice without the Mac's voice bridge.
///
/// Live audio uses the selected provider directly. With a text-only model, on-device
/// dictation sends a reviewed transcript to the chat and reads the reply aloud.
enum VoiceDirect {
    /// The voice model the owner picked under their account's Live Voice settings.
    static var model: String { model(in: .live) }
    static func model(in storage: PokiStorage = .live) -> String { ModelCatalog.voiceModelID(for: settingsAccount(in: storage), storage: storage) }
    static let localTools: [String] = []
    private static let liveBackend = "gpt-6-luna"

    /// The account live voice runs on now: a custom provider with live voice on and an address, else
    /// the OpenAI key with live voice on, else none.
    static var account: VoiceAccount? { account(in: .live) }

    static func account(in storage: PokiStorage = .live) -> VoiceAccount? {
        if let custom = CustomProviders.all(in: storage).first(where: { $0.liveVoice && $0.primary != nil }) { return .custom(custom.id) }
        return isEnabled(in: storage) && ModelKeys.hasKey(.openai, storage: storage) ? .openai : nil
    }

    /// The account whose voice models the settings show and the session uses: the live one, else OpenAI.
    static var settingsAccount: VoiceAccount { settingsAccount(in: .live) }

    static func settingsAccount(in storage: PokiStorage = .live) -> VoiceAccount { account(in: storage) ?? .openai }

    /// The live voice account's key, when live voice can run: the OpenAI key, or the custom service's
    /// (empty when it needs none).
    static var apiKey: String? { apiKey(in: .live) }

    static func apiKey(in storage: PokiStorage = .live) -> String? { apiKey(for: account(in: storage), storage: storage) }

    static func apiKey(for account: VoiceAccount?, storage: PokiStorage = .live) -> String? {
        switch account {
        case .openai: ModelKeys.key(.openai, storage: storage)
        case .custom(let id): CustomProviders.key(id, storage: storage) ?? ""
        case nil: nil
        }
    }

    /// The owner's switch in Accounts › OpenAI › Live Voice (on unless turned off).
    static var enabled: Bool {
        get { isEnabled(in: .live) }
        set { setEnabled(newValue, in: .live) }
    }

    static func isEnabled(in storage: PokiStorage = .live) -> Bool {
        storage.defaults.object(forKey: "voice.openai.enabled") as? Bool ?? true
    }

    static func setEnabled(_ value: Bool, in storage: PokiStorage = .live) {
        storage.defaults.set(value, forKey: "voice.openai.enabled")
        ModelKeys.saved += 1
    }

    /// Live voice on one account. One account runs it at a time: switching one on switches the others off.
    static func isOn(_ account: VoiceAccount, storage: PokiStorage = .live) -> Bool {
        switch account {
        case .openai: isEnabled(in: storage) && !CustomProviders.all(in: storage).contains(where: { $0.liveVoice })
        case .custom(let id): CustomProviders.provider(id, storage: storage)?.liveVoice == true
        }
    }

    static func set(_ account: VoiceAccount, on: Bool, storage: PokiStorage = .live) {
        var providers = CustomProviders.all(in: storage)
        for index in providers.indices {
            if case .custom(let id) = account, providers[index].id == id { providers[index].liveVoice = on }
            else if on { providers[index].liveVoice = false }
        }
        CustomProviders.setAll(providers, in: storage)
        switch account {
        case .openai: setEnabled(on, in: storage)
        case .custom: if on { storage.defaults.set(false, forKey: "voice.openai.enabled") }
        }
        ModelKeys.saved += 1
    }

    /// Dictation into the chat works with any model the chat can use.
    static var canDictate: Bool { canDictate(in: .live) }

    static func canDictate(in storage: PokiStorage = .live) -> Bool { ModelKeys.hasUsableKey(in: storage) }

    /// Poki's interface language, named in English ("Chinese, Simplified"): the language Poki speaks
    /// from its first sentence. The owner picks it in Poki (it can differ from the iPhone's own).
    private static var interfaceLanguage: String {
        Locale(identifier: "en").localizedString(forIdentifier: AppLocalization.language) ?? "English"
    }

    static var realtimeInstructions: String { """
    You are xiavis, the conversational assistant. Speak \(interfaceLanguage) initially and switch to the language the user clearly uses. Give a short, direct spoken reply, with more detail when asked. Use the conversation as your source. Do not claim to see or control the phone, access records, or have saved a reminder.

    For requests about tasks or trips, explain that this live call cannot read or change them. Guide the user to end the call, tap the waveform and say “提醒我明天开会” or “今天有哪些待办” in local voice. For personal records, suggest asking in text chat where access can be reviewed. Never claim to have read messages from outside this call.
    """ }

    static var codexFrontendInstructions: String { realtimeInstructions }
    static var codexBackendInstructions: String { realtimeInstructions }
    static let codexTools: [[String: Any]] = []
    static let cancelCurrentTask = "cancel_current_task"

    /// The Realtime session Poki opens: model, instructions, voice, turn detection and tools.
    static var session: [String: Any] { session(in: .live) }

    static func session(in storage: PokiStorage = .live) -> [String: Any] {
        realtimeSession(for: settingsAccount(in: storage), storage: storage)
    }

    private static func realtimeSession(for account: VoiceAccount, storage: PokiStorage = .live) -> [String: Any] {
        let selected = ModelCatalog.voiceModelID(for: account, storage: storage)
        let voice = VoiceCatalog.voice(for: .realtimeAPI, in: storage)
        return [
            "type": "realtime", "model": account == .openai && selected.hasPrefix("gpt-live-") ? ModelCatalog.voiceRealtime : selected,
            "instructions": realtimeInstructions, "output_modalities": ["audio"],
            "audio": [
                "input": ["turn_detection": ["type": "server_vad", "silence_duration_ms": 450, "prefix_padding_ms": 300, "threshold": 0.5, "create_response": account != .openai, "interrupt_response": true],
                          "noise_reduction": ["type": "near_field"], "transcription": ["model": "gpt-4o-mini-transcribe", "language": "zh"]],
                "output": ["voice": voice.rawValue],
            ],
            "tools": [[String: Any]](), "tool_choice": "none", "parallel_tool_calls": false, "reasoning": ["effort": "low"],
        ]
    }

    static func exchangeLiveOffer(_ sdp: String, model: String, apiKey: String,
                                  storage: PokiStorage = .live) async throws -> String {
        let resolvedVoice = VoiceCatalog.voice(for: .realtimeAPI, in: storage)
        let live: [String: Any] = [
            "model": model,
            "instructions": realtimeInstructions,
            "audio": ["output": ["voice": resolvedVoice.rawValue]],
            "delegation": ["type": "responses", "acknowledgement_delay_ms": 800, "responses": [
                "model": liveBackend, "instructions": realtimeInstructions, "tool_choice": "none",
                "tools": [[String: Any]](), "parallel_tool_calls": false, "reasoning": ["effort": "low"],
            ]],
        ]
        var request = URLRequest(url: URL(string: "https://api.openai.com/v1/live/sessions")!, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["session": live, "transport": ["type": "webrtc", "sdp": sdp]])
        let (data, response) = try await URLSession.shared.data(for: request)
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status), let answer = (json?["transport"] as? [String: Any])?["sdp"] as? String, !answer.isEmpty else {
            throw VoiceError.realtime(status, openAIError(json, fallback: "Live session \(status)"))
        }
        return answer
    }

    /// A one-minute Realtime key from the voice account's service, using that account's key.
    static func token(apiKey: String, account: VoiceAccount? = nil, storage: PokiStorage = .live) async throws -> VoiceBridge.Token {
        let account = account ?? settingsAccount(in: storage)
        guard let base = account.base(in: storage) else { throw VoiceError.noBridge }
        let session = realtimeSession(for: account, storage: storage)
        var request = URLRequest(url: base.appending(path: "realtime/client_secrets"), timeoutInterval: 20)
        request.httpMethod = "POST"
        if !apiKey.isEmpty, apiKey != "none" { request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization") }
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["expires_after": ["anchor": "created_at", "seconds": 60], "session": session])
        let (data, response) = try await URLSession.shared.data(for: request)
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status), let value = json?["value"] as? String else {
            throw VoiceError.realtime(status, openAIError(json, fallback: "client_secrets \(status)"))
        }
        return VoiceBridge.Token(value: value, model: session["model"] as? String ?? ModelCatalog.voiceRealtime,
                                 local_tools: localTools, base: base.absoluteString)
    }

    static func scrubSecrets(_ text: String) -> String {
        text.replacingOccurrences(
            of: #"(?i)\b(?:Bearer\s+[A-Za-z0-9._~+/=-]{6,}|(?:sk|rk|pk)-[A-Za-z0-9._*-]{4,}|AIza[A-Za-z0-9_-]{10,}|xox[baprs]-[A-Za-z0-9-]{6,}|gh[pousr]_[A-Za-z0-9_]{6,})"#,
            with: "the API key",
            options: .regularExpression
        )
    }

    private static func openAIError(_ json: [String: Any]?, fallback: String) -> String {
        let message = (json?["error"] as? [String: Any])?["message"] as? String
        let trimmed = message?.trimmingCharacters(in: .whitespacesAndNewlines)
        return scrubSecrets(trimmed?.isEmpty == false ? trimmed! : fallback)
    }
}

typealias SpeechPermissionPresenter = @MainActor (@MainActor () async -> Bool) async -> Bool

/// The iOS permission, recognition and text-task boundaries for a captured opening.
struct OpeningSpeech {
    let authorizationStatus: @MainActor () -> SFSpeechRecognizerAuthorizationStatus
    let requestAuthorization: @MainActor () async -> SFSpeechRecognizerAuthorizationStatus
    let transcribe: @MainActor (AVAudioPCMBuffer) async throws -> String
    let sendText: @MainActor (String) -> Bool
    let announce: @MainActor (String) async -> Void

    @MainActor func authorize(present: SpeechPermissionPresenter) async -> Bool {
        switch authorizationStatus() {
        case .authorized: return true
        case .notDetermined:
            return await present {
                let status = authorizationStatus()
                if status != .notDetermined { return status == .authorized }
                return await requestAuthorization() == .authorized
            }
        default: return false
        }
    }

    static let system = OpeningSpeech(
        authorizationStatus: { SFSpeechRecognizer.authorizationStatus() },
        requestAuthorization: {
            await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
            }
        },
        transcribe: { try await Dictation.transcribeLocally($0) },
        sendText: { text in
            AskPoki.chat?.offerUnsentVoice(text) ?? false
        },
        announce: { await Dictation().speakAndWait($0) }
    )
}

/// Hold to dictate, let go to send to Poki's chat, hear the answer: voice for models without Realtime.
@MainActor
final class Dictation: NSObject, AVSpeechSynthesizerDelegate {
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var recognition: SFSpeechRecognitionTask?
    private let speaker = AVSpeechSynthesizer()
    private(set) var heard = ""
    var onHeard: ((String) -> Void)?
    // A partial transcript is for the display only. nil means no final result arrived.
    var onRecognitionEnded: ((String?) -> Void)?
    private var recognitionID = UUID()
    private var confirmed: (stream: AsyncStream<String>, continuation: AsyncStream<String>.Continuation)?
    var onSpoken: (() -> Void)?

    override init() {
        super.init()
        speaker.usesApplicationAudioSession = false
        speaker.delegate = self
    }

    static func allowed() async -> Bool {
        let speech = await withCheckedContinuation { c in SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) } }
        guard speech, !Task.isCancelled else { return false }
        return await AVAudioApplication.requestRecordPermission()
    }

    /// A failed network connection's recording stays on this iPhone.
    static func transcribeLocally(_ audio: AVAudioPCMBuffer) async throws -> String {
        guard SFSpeechRecognizer.authorizationStatus() == .authorized,
              let recognizer = SFSpeechRecognizer(), recognizer.isAvailable,
              recognizer.supportsOnDeviceRecognition else { return "" }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        let (results, continuation) = AsyncThrowingStream<String, Error>.makeStream()
        let recognition = recognizer.recognitionTask(with: request) { result, error in
            if let result, result.isFinal {
                continuation.yield(result.bestTranscription.formattedString)
                continuation.finish()
            } else if let error {
                continuation.finish(throwing: error)
            }
        }
        request.append(audio)
        request.endAudio()
        let timeout = Task {
            try? await Task.sleep(for: .seconds(10))
            if !Task.isCancelled { continuation.finish() }
        }
        defer {
            timeout.cancel()
            recognition.cancel()
        }
        for try await text in results { return text.trimmingCharacters(in: .whitespacesAndNewlines) }
        return ""
    }

    func listen() throws {
        try startListening(localOnly: false)
    }

    func listenOnDevice() throws {
        try startListening(localOnly: true)
    }

    private func startListening(localOnly: Bool) throws {
        speaker.stopSpeaking(at: .immediate)
        heard = ""
        guard let recognizer = SFSpeechRecognizer(), recognizer.isAvailable,
              !localOnly || recognizer.supportsOnDeviceRecognition else {
            throw VoiceError.realtime(0, AppLocalization.text(LocalizedStringResource("Speech recognition is not available right now.")))
        }
        let audio = AVAudioSession.sharedInstance()
        try audio.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .duckOthers])
        try audio.setActive(true)
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        if localOnly || recognizer.supportsOnDeviceRecognition { request.requiresOnDeviceRecognition = true }
        self.request = request
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            self.request = nil
            try? audio.setActive(false, options: .notifyOthersOnDeactivation)
            throw VoiceError.realtime(0, "麦克风暂时不可用。")
        }
        input.removeTap(onBus: 0)
        Self.tap(input, into: request)
        engine.prepare()
        do {
            try engine.start()
        } catch {
            stopListening()
            throw error
        }
        let id = UUID()
        recognitionID = id
        confirmed = AsyncStream<String>.makeStream(bufferingPolicy: .bufferingNewest(1))
        recognition = Self.recognize(recognizer, request) { [weak self] text, ended in
            guard let self, recognitionID == id else { return }
            if ended {
                recognitionID = UUID()
                if let text { confirmed?.continuation.yield(text) }
                confirmed?.continuation.finish()
            }
            if let text {
                heard = text
                onHeard?(text)
            }
            if ended { onRecognitionEnded?(text) }
        }
    }

    /// End the input without cancelling the recognizer's final transcription.
    func endInput() { stopListening() }

    // The audio tap and the recognizer call back on their own threads, so their blocks are made outside
    // the main actor.
    nonisolated private static func tap(_ input: AVAudioInputNode, into request: SFSpeechAudioBufferRecognitionRequest) {
        input.installTap(onBus: 0, bufferSize: 1024, format: input.outputFormat(forBus: 0)) { buffer, _ in request.append(buffer) }
    }

    nonisolated private static func recognize(_ recognizer: SFSpeechRecognizer, _ request: SFSpeechAudioBufferRecognitionRequest,
                                              heard: @escaping @MainActor (String?, Bool) -> Void) -> SFSpeechRecognitionTask {
        recognizer.recognitionTask(with: request) { result, error in
            let final = result?.isFinal == true
            let ended = final || error != nil
            let text = error != nil && !final ? nil : result?.bestTranscription.formattedString
            Task { @MainActor in heard(text, ended) }
        }
    }

    /// Releasing a push-to-talk button must not send an unfinished command to the chat.
    func finish() async -> String {
        stopListening()
        guard let result = confirmed else { return "" }
        let recognition = self.recognition
        let timeout = Task {
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { result.continuation.finish() }
        }
        defer {
            timeout.cancel()
            recognition?.cancel()
            if self.recognition === recognition {
                recognitionID = UUID()
                self.recognition = nil
                confirmed = nil
            }
        }
        for await final in result.stream {
            guard !Task.isCancelled, self.recognition === recognition else { return "" }
            return final.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return ""
    }

    func cancel() {
        recognitionID = UUID()
        confirmed?.continuation.finish()
        confirmed = nil
        stopSpeaking()
        stopListening()
        recognition?.cancel()
        recognition = nil
    }

    private func stopListening() {
        guard let request else { return }
        self.request = nil
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        request.endAudio()
        do {
            try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        } catch {
            AppLog.shared.add("voice", "could not deactivate the dictation audio session: \(error.localizedDescription)")
        }
    }

    func speak(_ text: String) {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: AVSpeechSynthesisVoice.currentLanguageCode())
        speaker.speak(utterance)
    }

    func speakAndWait(_ text: String) async {
        let (finished, continuation) = AsyncStream<Void>.makeStream()
        onSpoken = { continuation.finish() }
        speak(text)
        let timeout = Task {
            try? await Task.sleep(for: .seconds(8))
            if !Task.isCancelled { continuation.finish() }
        }
        for await _ in finished {}
        timeout.cancel()
        stopSpeaking()
    }

    func stopSpeaking() { speaker.stopSpeaking(at: .immediate) }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.onSpoken?() }
    }
}
