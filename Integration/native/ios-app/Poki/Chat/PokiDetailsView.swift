import PokiCore
import SwiftUI

// Settings (ESP-469; before it Poki's profile, ESP-326 board "09 Poki") opens from the bottom of the
// conversations. It replaced the earlier details screen and its "More Settings" layer. Every part of Poki a
// person looks for by name is a row of its own on this page (Connection, Models, Dictation & Mute,
// Approvals, Screen History, Activity Log, Face ID & Passcode, Agents, Senses, Memory, Archived Conversations, Signing & Updates, Notifications, Appearance, Language), and
// what only a few need is on one page, Advanced, by where it came from. Nothing has two ways in: the
// approval method is changed on Poki's card in the chat only. The rows are PokiSettingsKit's.

/// Settings: Poki on top, as a group of rows like the groups under it (the owner, 2026-11-13: not a
/// card of its own): the bear and its name, where Poki stands, Senses and Memory. Then any problem
/// that keeps Poki from working, and the parts of Poki in three groups of rows.
struct PokiDetailsView: View {
    @Environment(AppModel.self) private var model
    @Environment(ChatModel.self) private var chat
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var capture = HistoryCapture.shared
    var openSetup: () -> Void
    /// Opens a run in the chat (from the Activity Log).
    var openSession: (String, UUID?) -> Void = { _, _ in }
    var searchJump: ConversationSearchJump? = nil
    var onSearchJumpApplied: (UUID) -> Void = { _ in }
    var revealedSearchEntryID: (String) -> UUID? = { _ in nil }
    var sessionStore: SessionStore = .shared
    @Binding var path: NavigationPath
    /// Bumped when the chosen model changes, so the Models row's value redraws (ModelKeys is not observable).
    @State private var modelVersion = 0

    private var isSample: Bool { UserDefaults.standard.bool(forKey: "pokiDetailsSample") }
    private static let lastRow = "details.lastRow"

    var body: some View {
        NavigationStack(path: $path) {
            ScrollViewReader { scroll in
            List {
                Section {
                    NavigationLink(value: DetailsRoute.connection) {
                        SettingsRow(title: "本地连接", symbol: "point.3.connected.trianglepath.dotted", value: connectionValue)
                    }
                    .accessibilityIdentifier("details.connection")
                    NavigationLink(value: DetailsRoute.agents) {
                        SettingsRow(title: "外部智能体", symbol: "link", value: agentsValue)
                    }
                    .accessibilityIdentifier("details.agents")
                    NavigationLink {
                        XiaHistoryPermissionsPage().settingsPage()
                    } label: {
                        SettingsRow(title: "选择 App", symbol: "slider.horizontal.3", value: screenHistoryValue)
                    }
                    .accessibilityIdentifier("details.appPermissions")
                    NavigationLink(value: DetailsRoute.screenHistorySettings) {
                        SettingsRow(title: "读屏设置", symbol: "rectangle.stack")
                    }
                    .accessibilityIdentifier("security.screenHistory")
                } header: {
                    Group { SettingsHeader("连接和权限") }.settingsHeader()
                }

                // What Poki works with.
                Section {
                    NavigationLink(value: DetailsRoute.model) {
                        SettingsRow(title: "Models", symbol: "sparkles", value: brainValue, valueIsAction: !hasModel)
                            .id(modelVersion)
                    }
                    .accessibilityIdentifier("details.accountsAndModels")
                    // Services the chat's model reaches directly (remote MCP servers), each with its accounts.
                    // Named for what is on it: the dictation button and Poki's voice. Live voice starts in the chat.
                    NavigationLink(value: DetailsRoute.voice) {
                        SettingsRow(title: "语音与听写", symbol: "mic")
                    }
                    .accessibilityIdentifier("details.voice")
                } header: {
                    Group {
                        SettingsHeader("本机助手")
                    }
                    .settingsHeader()
                }

                // The app itself.
                Section {
                    NavigationLink(value: DetailsRoute.conversations) {
                        SettingsRow(title: "Archived Conversations", symbol: "archivebox", value: isSample ? "3" : archivedValue)
                    }
                    .accessibilityIdentifier("details.searchConversations")
                    SettingsNotificationsRow()
                        .accessibilityIdentifier("moreSettings.notifications")
                    NavigationLink(value: DetailsRoute.appearance) {
                        SettingsRow(title: "Appearance", symbol: "circle.lefthalf.filled", value: AppLocalization.text(appearance.title))
                    }
                    .accessibilityIdentifier("details.appearance")
                    NavigationLink(value: DetailsRoute.interfaceSize) {
                        SettingsRow(title: "Interface Size", symbol: "textformat.size")
                    }
                    .accessibilityIdentifier("general.interfaceSize")
                    NavigationLink(value: DetailsRoute.composer) {
                        SettingsRow(title: "Input Field", symbol: "text.cursor")
                    }
                    .accessibilityIdentifier("general.composer")
                    NavigationLink(value: DetailsRoute.language) {
                        SettingsRow(title: "Language", symbol: "globe", value: LanguageSettingsView.selectionTitle)
                    }
                    .accessibilityIdentifier("details.language")
                    NavigationLink(value: DetailsRoute.advanced) {
                        SettingsRow(title: "高级与诊断", symbol: "stethoscope")
                    }
                    NavigationLink(value: DetailsRoute.history) {
                        SettingsRow(title: "Activity Log", symbol: "list.bullet.rectangle")
                    }
                    .accessibilityIdentifier("details.activity")
                    NavigationLink(value: DetailsRoute.about) {
                        SettingsRow(title: "About", symbol: "info.circle")
                    }
                    .accessibilityIdentifier("details.about")
                    .id(Self.lastRow)
                } header: {
                    Group {
                        SettingsHeader("This App")
                    }
                    .settingsHeader()
                } footer: {
                    Group {
                        Text(verbatim: "xiavis \(model.signer.installedVersion) (\(model.signer.installedBuild))")
                            .monospacedDigit()
                            .frame(maxWidth: .infinity)
                            .padding(.top, 12)
                    }
                    .settingsFooter()
                }
            }
            .settingsPage()
            // `-pokiSettingsEnd YES` opens the page at its end, for the build's screenshot of the rows
            // below the first screen.
            .task {
                guard UserDefaults.standard.bool(forKey: "pokiSettingsEnd") else { return }
                try? await Task.sleep(for: .seconds(0.6))
                scroll.scrollTo(Self.lastRow, anchor: .center)
            }
            }
            .navigationTitle(AppLocalization.text("Settings"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                        .accessibilityIdentifier("details.done")
                }
            }
            // Every page under Settings takes the same ground and the same round icons.
            .navigationDestination(for: DetailsRoute.self) { route in
                Group { switch route {
                case .model:
                    ModelSettingsView()
                case .voiceKey:
                    ModelSettingsView(opensVoiceKey: true)
                case .connectors:
                    ConnectorsView()
                case .history:
                    ActionLogView(openSession: { id in openSession(id, nil) })
                case .conversations:
                    ConversationsSettingsView(openSession: { id, entryID in openSession(id, entryID) })
                case .screenHistory:
                    // Senses opens on the history itself; its settings are a button on it.
                    HistoryPage(asSenses: true)
                case .voice:
                    VoiceView(embedded: true)
                case .connection:
                    SetupSettingsPage(path: $path)
                case .advanced:
                    AdvancedSettingsView()
                case .agents:
                    AgentsAndRelayView(path: $path)
                case .updates:
                    SigningUpdatesPage()
                case .approvals:
                    ApprovalsSettingsView()
                case .screenHistorySettings:
                    ScreenHistorySettingsView()
                case .lockSettings:
                    HistoryLockSettings()
                case .appearance:
                    AppearanceView()
                case .sessionPreview(let id):
                    SessionView(id: id,
                                back: { if !path.isEmpty { path.removeLast() } },
                                searchJump: searchJump?.sessionID == id ? searchJump : nil,
                                onSearchJumpApplied: onSearchJumpApplied,
                                sessionStore: sessionStore,
                                readOnly: true,
                                revealedSearchEntryID: revealedSearchEntryID(id))
                case .interfaceSize:
                    InterfaceSizeSettingsView()
                case .composer:
                    ComposerSettingsView()
                case .language:
                    LanguageSettingsView()
                case .about:
                    AboutSettingsView()
                } }
                .settingsPage()
            }
            .navigationDestination(for: SetupStep.self) { SetupStepPage(step: $0).settingsPage() }
            .navigationDestination(for: SettingsRoute.self) { route in
                SettingsDestination(route: route, push: { path.append($0) }, pop: { if !path.isEmpty { path.removeLast() } })
                    .settingsPage()
            }
            .onReceive(NotificationCenter.default.publisher(for: ModelKeys.changed)) { _ in modelVersion += 1 }
            .sheet(isPresented: Bindable(model.signer).needsCodeSheet) { VerificationCodeSheet() }
        }
    }

    private var hasModel: Bool { isSample || ModelKeys.hasUsableKey(in: model.storage) }
    private var brainValue: String {
        if isSample { return "GPT-6.1 Terra" }
        return hasModel ? ModelKeys.selectedModelName(in: model.storage) : AppLocalization.text(LocalizedStringResource("Add Model"))
    }

    private var connectorsValue: String? {
        let count = isSample ? 2 : MCPConnectors.shared.connected.count
        return count == 0 ? nil : "\(count)"
    }

    private var connectionValue: String {
        XiaConnectionStatus.current(model).summary(
            reading: capture.enabled && capture.hasScreenSelection ? capture.nativeReadState : nil,
            held: capture.held
        )
    }

    private var agentsValue: String {
        XiaConnectionStatus.relay(configured: model.relayAddress != nil, enabled: model.relayEnabled,
                                  status: model.relayStatus)
    }

    private var archivedValue: String? {
        let count = SessionStore.shared.archivedSessions.count
        return count == 0 ? nil : "\(count)"
    }

    private var screenHistoryValue: String {
        guard !isSample, capture.hasScreenSelection else { return "未选择" }
        if !capture.enabled { return "已暂停" }
        return capture.listMode == .exclude ? "沿用排除名单" : "已选 \(capture.selectedScreenIDs.count) 个"
    }

    private var updateWaits: Bool { !isSample && (model.signer.sessionExpired || model.signer.updateNotReady || model.signer.next?.kind == "update") }
    /// The version is the page's last line, so the row only speaks up when an update waits, or when
    /// Apple's sign-in ran out and nothing renews until the owner signs in again.
    private var updatesValue: String? {
        if !isSample, model.signer.sessionExpired { return AppLocalization.text(LocalizedStringResource("Sign In Again")) }
        return updateWaits ? AppLocalization.text(LocalizedStringResource("Update Available")) : nil
    }

    @AppStorage(Appearance.key) private var appearanceChoice = Appearance.automatic.rawValue
    private var appearance: Appearance { Appearance(rawValue: appearanceChoice) ?? .automatic }
}

enum DetailsRoute: Hashable {
    case model, connectors, history, conversations, screenHistory, voice, connection, advanced, agents, updates, approvals, appearance, language, interfaceSize, composer, about
    case sessionPreview(String)
    /// Screen History's settings (the page the Senses gear opens too) and Face ID & Passcode.
    case screenHistorySettings, lockSettings
    /// Models, with the OpenAI key's form open (or Live Voice, when the key is there but turned off):
    /// where Talk with Poki without a key leads.
    case voiceKey
}

/// Settings > Archived Conversations: the archived conversations, each one line as in the drawer, to open, bring
/// back or delete; and a search through every conversation, archived or not.
/// Results are computed only from saved local session records. No message leaves the device.
struct ConversationSearchHit: Identifiable {
    let session: SavedSession
    let entryID: UUID?
    let detail: String
    enum Author: Equatable, Sendable {
        case you, task, poki, browser, agent(String)
    }
    let author: Author?
    let at: Date?
    var id: String { session.id + ":" + (entryID?.uuidString ?? "title") }
}

/// Search every saved message body, not just each conversation's name and last line.
/// The cap bounds the list shown while still searching from the newest conversations first.
enum ConversationSearchIndex {
    static let displayLimit = 150

    /// Immutable, Sendable search data: sessions and SwiftUI view state never cross actor boundaries.
    struct IndexedMessage: Sendable {
        let id: UUID
        let text: String
        let author: ConversationSearchHit.Author?
        let at: Date
    }

    struct IndexedSession: Sendable {
        let sessionID: String
        let metadata: [String]
        let lastLine: String
        let messages: [IndexedMessage]
    }

    struct Match: Sendable {
        let sessionID: String
        let entryID: UUID?
        let detail: String
        let author: ConversationSearchHit.Author?
        let at: Date?
    }

    /// Build only when session data changes, not on each character or body evaluation.
    static func snapshot(in sessions: [SavedSession]) -> [IndexedSession] {
        sessions.map { session in
            IndexedSession(
                sessionID: session.id,
                metadata: [session.name, session.title, session.client ?? "",
                           session.customName ?? "", session.autoName ?? ""],
                lastLine: session.lastLine,
                messages: session.entries.reversed().compactMap { entry in
                    guard let text = searchableText(entry) else { return nil }
                    return IndexedMessage(id: entry.id, text: text, author: author(entry), at: entry.at)
                }
            )
        }
    }

    /// The actual full-text filtering runs from a cancellable detached task in the UI.
    static func search(_ snapshot: [IndexedSession], query: String,
                       limit: Int = displayLimit) -> [Match] {
        guard limit > 0 else { return [] }
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if needle.isEmpty {
            return Array(snapshot.prefix(limit)).map { session in
                Match(sessionID: session.sessionID, entryID: nil,
                      detail: session.lastLine, author: nil, at: nil)
            }
        }

        var found: [Match] = []
        for session in snapshot {
            if Task.isCancelled { return [] }
            let metadataMatches = session.metadata.contains { $0.localizedStandardContains(needle) }
            if metadataMatches {
                found.append(Match(sessionID: session.sessionID, entryID: nil,
                                   detail: session.lastLine, author: nil, at: nil))
                if found.count == limit { break }
            }

            var messageMatches = false
            for entry in session.messages {
                if Task.isCancelled { return [] }
                guard entry.text.localizedStandardContains(needle) else { continue }
                messageMatches = true
                found.append(Match(sessionID: session.sessionID, entryID: entry.id,
                                   detail: excerpt(entry.text, around: needle),
                                   author: entry.author, at: entry.at))
                if found.count == limit { break }
            }
            if found.count == limit { break }

            // A metadata result already uses the same sessionID:title identity.
            if !metadataMatches && !messageMatches && session.lastLine.localizedStandardContains(needle) {
                found.append(Match(sessionID: session.sessionID, entryID: nil,
                                   detail: session.lastLine, author: nil, at: nil))
                if found.count == limit { break }
            }
        }
        return found
    }

    /// Reattach result IDs to current saved records after background search completes.
    /// Both the live search view and tests use this resolver, so deleted sessions never appear.
    static func resolve(_ matches: [Match], in sessions: [SavedSession]) -> [ConversationSearchHit] {
        let saved = Dictionary(sessions.map { ($0.id, $0) }, uniquingKeysWith: { current, _ in current })
        return matches.compactMap { match in
            guard let session = saved[match.sessionID] else { return nil }
            return ConversationSearchHit(session: session, entryID: match.entryID,
                                         detail: match.detail, author: match.author, at: match.at)
        }
    }

    static func searchableText(_ entry: ChatEntry) -> String? {
        switch entry.kind {
        case .you(let text, _), .poki(let text), .answer(let text), .step(let text, _), .request(let text, _):
            return text
        case .question(let question):
            return question.text
        case .plan(let steps):
            return ([entry.title ?? ""] + steps.map(\.text)).joined(separator: " ")
        case .note(.problem(let text)), .note(.modelApproved(let text)), .note(.modelDeclined(let text)):
            return text
        case .note(.approval(let approval)):
            return [approval.summary, approval.app, approval.why, approval.reason]
                .filter { !$0.isEmpty }.joined(separator: " ")
        case .browser(let visit):
            return [visit.title, visit.host].filter { !$0.isEmpty }.joined(separator: " ")
        case .card(let card):
            // Index the user-visible app and item titles, not action templates or opaque fields.
            return ([card.app] + card.items.map(\.title)).joined(separator: " ")
        case .time, .note:
            return nil
        }
    }

    private static func author(_ entry: ChatEntry) -> ConversationSearchHit.Author? {
        switch entry.kind {
        case .you, .answer: return .you
        case .request(_, let from): return .agent(from)
        case .poki, .question: return .poki
        case .plan, .step, .note, .card: return .task
        case .browser: return .browser
        case .time: return nil
        }
    }

    static func excerpt(_ raw: String, around needle: String) -> String {
        let text = raw.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        guard let match = text.localizedStandardRange(of: needle) else { return String(text.prefix(130)) }
        let start = text.index(match.lowerBound, offsetBy: -46, limitedBy: text.startIndex) ?? text.startIndex
        let end = text.index(match.upperBound, offsetBy: 75, limitedBy: text.endIndex) ?? text.endIndex
        return (start == text.startIndex ? "" : "…") + String(text[start..<end])
            + (end == text.endIndex ? "" : "…")
    }
}

private struct ConversationsSettingsView: View {
    var openSession: (String, UUID?) -> Void
    @State private var query = ""
    @Environment(\.locale) private var viewLocale
    private var store: SessionStore { SessionStore.shared }

    @State private var matches: [ConversationSearchHit] = []
    @State private var cachedSnapshot: [ConversationSearchIndex.IndexedSession] = []
    @State private var cachedRevision: Int?
    @State private var cachedLocale: String?
    @State private var searching = false

    private struct SearchKey: Equatable {
        let query: String
        let revision: Int
        let locale: String
    }

    /// Observing just a cheap fingerprint also notices archive/rename/new-message changes.
    /// Do not read all message bodies every time SwiftUI evaluates the list.
    private var historyRevision: Int {
        var hasher = Hasher()
        for session in store.sessions {
            hasher.combine(session.id)
            hasher.combine(session.updated)
            hasher.combine(session.entries.count)
            hasher.combine(session.entries.last?.id)
            hasher.combine(session.name)
            hasher.combine(session.archived)
            hasher.combine(session.unarchived)
        }
        return hasher.finalize()
    }

    @MainActor private func refreshMatches() async {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            matches = []
            searching = false
            return
        }
        searching = true
        matches = []
        let revision = historyRevision
        if cachedRevision != revision || cachedLocale != viewLocale.identifier {
            // Chunk the one-time main-actor snapshot across run-loop turns.
            var updated: [ConversationSearchIndex.IndexedSession] = []
            for (index, session) in store.ordered.enumerated() {
                if Task.isCancelled { return }
                updated.append(contentsOf: ConversationSearchIndex.snapshot(in: [session]))
                if index % 8 == 7 { await Task.yield() }
            }
            guard !Task.isCancelled else { return }
            cachedSnapshot = updated
            cachedRevision = revision
            cachedLocale = viewLocale.identifier
        }
        let source = cachedSnapshot
        do { try await Task.sleep(for: .milliseconds(180)) }
        catch { return }
        guard !Task.isCancelled else { return }

        let work = Task.detached(priority: .userInitiated) {
            ConversationSearchIndex.search(source, query: text)
        }
        let hits = await withTaskCancellationHandler {
            await work.value
        } onCancel: {
            work.cancel()
        }
        guard !Task.isCancelled else { return }
        matches = ConversationSearchIndex.resolve(hits, in: store.ordered)
        searching = false
    }

    /// A static resource key lets SwiftUI resolve the current environment locale at render time.
    /// Do not translate an external agent's arbitrary name or resolve speakers at search time.
    private func authorText(_ author: ConversationSearchHit.Author) -> Text {
        switch author {
        case .you: return Text("You", tableName: "ConversationSearch")
        case .task: return Text("Task", tableName: "ConversationSearch")
        case .poki: return Text(verbatim: "xiavis")
        case .browser: return Text("Browser", tableName: "ConversationSearch")
        case .agent(let name): return Text(verbatim: name)
        }
    }

    var body: some View {
        List {
            if query.trimmingCharacters(in: .whitespaces).isEmpty {
                let archived = store.archivedSessions
                Section {
                    ForEach(archived) { session in
                        Button { openSession(session.id, nil) } label: {
                            ConversationTitle(session: session)
                                .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button("Delete", systemImage: "trash", role: .destructive) { store.delete(session.id) }
                            Button("Unarchive", systemImage: "tray.and.arrow.up") { store.unarchive(session.id) }.tint(Tint.blue)
                        }
                        .contextMenu {
                            Button("Unarchive", systemImage: "tray.and.arrow.up") { store.unarchive(session.id) }
                            Button("Delete", systemImage: "trash", role: .destructive) { store.delete(session.id) }
                        }
                        .accessibilityIdentifier("archived.row")
                    }
                }
                if archived.isEmpty {
                    ContentUnavailableView("No Archived Conversations", systemImage: "archivebox",
                                           description: Text("Conversations you archive appear here."))
                        .listRowBackground(Color.clear)
                }
            } else {
                ForEach(matches) { hit in
                    Button { openSession(hit.session.id, hit.entryID) } label: {
                        HStack(alignment: .top, spacing: 12) {
                            SessionAvatar(session: hit.session, size: 36)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(verbatim: hit.session.name).foregroundStyle(Color(.label))
                                if let author = hit.author, let at = hit.at {
                                    HStack(spacing: 6) {
                                        authorText(author)
                                        Text(at, style: .date)
                                    }
                                    .font(.allo(.caption2)).foregroundStyle(Color(.secondaryLabel))
                                }
                                if !hit.detail.isEmpty {
                                    Text(verbatim: hit.detail).font(.allo(.subheadline))
                                        .foregroundStyle(Color(.secondaryLabel)).lineLimit(3)
                                }
                            }
                            Spacer(minLength: 0)
                            if hit.entryID != nil {
                                Image(systemName: "arrow.turn.down.right").foregroundStyle(.tertiary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier(hit.entryID == nil ? "search.session" : "search.message")
                }
                if searching {
                    ProgressView {
                        Text("Searching messages…", tableName: "ConversationSearch")
                    }
                    .frame(maxWidth: .infinity, minHeight: 64)
                } else if matches.isEmpty {
                    ContentUnavailableView.search(text: query)
                }
                if !searching && matches.count == ConversationSearchIndex.displayLimit {
                    Text("Showing the first 150 results. Refine the search to see more.",
                         tableName: "ConversationSearch")
                        .font(.allo(.footnote)).foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle(AppLocalization.text("Archived Conversations"))
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: Text("Search all messages", tableName: "ConversationSearch"))
        .task(id: SearchKey(query: query, revision: historyRevision, locale: viewLocale.identifier)) {
            await refreshMatches()
        }
    }
}

/// The first row of Settings: the bear's face where the rows under it have their icon, and Poki's name.
private struct PokiNameRow: View {
    var mood: PokiMood
    /// Where Poki stands, beside its name: the dot and its word.
    var status: String
    @ScaledMetric(relativeTo: .body) private var face = SettingsRowMetrics.iconSize
    @ScaledMetric(relativeTo: .body) private var iconSpacing = SettingsRowMetrics.iconSpacing

    var body: some View {
        HStack(spacing: min(18, iconSpacing)) {
            Group {
                if let image = PokiMood.cutout(mood, small: true) {
                    Image(uiImage: image).resizable().interpolation(.high).scaledToFit()
                }
            }
            .frame(width: min(SettingsRowMetrics.maximumIconSize, face), height: min(SettingsRowMetrics.maximumIconSize, face))
            .background(mood == .paused ? Tint.night : Tint.portrait, in: .circle)
            .clipShape(.circle)
            .overlay(Circle().strokeBorder(Tint.ring, lineWidth: 1))
            .padding(.vertical, SettingsRowMetrics.iconLineInset)
            .accessibilityHidden(true)
            Text(verbatim: "xiavis").font(.allo(.body, .semibold)).foregroundStyle(Color(.label))
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: 6) {
                Circle().fill(mood.dot).frame(width: 7, height: 7).accessibilityHidden(true)
                Text(verbatim: status).font(.allo(.subheadline)).foregroundStyle(Color(.secondaryLabel)).lineLimit(1)
            }
            .padding(.leading, 2)
            Spacer(minLength: 8)
        }
        .animation(.easeInOut(duration: 0.3), value: mood)
    }
}

/// A plain button that dims while pressed, for tiles that draw their own surface.
struct PressedDimStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.6 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

// MARK: Setup

/// A saved pairing, a working loopback and an active screen reader are independent observations.
@MainActor
struct XiaConnectionStatus {
    let loopback: LoopbackMonitor.State
    let saved: Bool
    let rejected: Bool
    let silent: Bool
    let verified: Bool

    static func current(_ model: AppModel) -> Self {
        Self(loopback: model.loopback.state, saved: model.pairingPath != nil,
             rejected: model.pairingTrouble != nil, silent: model.servicesSilent,
             verified: model.pairingVerifiedAt != nil)
    }

    static func relay(configured: Bool, enabled: Bool, status: RelayStatus) -> String {
        guard configured else { return "未设置中继" }
        guard enabled else { return "中继已关闭" }
        switch status {
        case .off: return "中继未连接"
        case .connecting: return "中继连接中"
        case .offline: return "中继离线"
        case .ready: return "中继在线"
        }
    }

    var loopbackText: String {
        switch loopback {
        case .checking: return "检测中"
        case .working: return "已连接"
        case .noAnswer: return "未响应"
        case .off: return "未连接"
        }
    }

    var pairingText: String {
        if rejected { return "需要重新配对" }
        if !saved { return "未配对" }
        if loopback.isWorking && silent { return "配对服务未响应" }
        if !loopback.isWorking { return "已保存" }
        return verified ? "已验证过" : "待验证"
    }

    func pairingReport(since started: Date, acceptedAt: Date?) -> String {
        guard loopback.isWorking else { return "检测中回环已断开。" }
        if rejected { return "这台 iPhone 已拒绝配对，请重新配对。" }
        if !saved { return "请先配对这台 iPhone。" }
        if silent { return "本次回环检测通过，配对服务未响应。" }
        // verifyPairing can return true for an inconclusive transport failure.
        // Only a new acceptance timestamp verifies this particular attempt.
        guard let acceptedAt, acceptedAt >= started else { return "本次回环检测通过，配对未能验证。" }
        return "本次回环和配对检测通过。"
    }

    func summary(reading: HistoryCapture.NativeReadState?, held: HistoryCapture.Status?) -> String {
        if let reading {
            switch held {
            case .locked?: return "等待解锁"
            case .task?: return "读屏暂缓"
            case .notPaired?: return "待配对"
            case nil:
                if reading == .connected { return "读屏已连接" }
                if reading == .findingForeground { return "识别前台 App" }
            default: break
            }
        }
        if rejected || !saved { return pairingText }
        if !loopback.isWorking { return "回环" + loopbackText }
        if silent { return pairingText }
        if reading != nil { return "读屏等待连接" }
        return verified ? "回环已连接" : "配对待验证"
    }
}

struct SetupSettingsPage: View {
    @Environment(AppModel.self) private var model
    @ObservedObject private var capture = HistoryCapture.shared
    @Binding var path: NavigationPath
    @State private var checkStarted: Date?
    @State private var report: String?

    var body: some View {
        let status = XiaConnectionStatus.current(model)
        List {
            Section {
                SettingsRow(title: "页面感知", symbol: "viewfinder", value: XiaCaptureStatus.text(capture))
                    .accessibilityIdentifier("connection.screenReading")
                NavigationLink(value: SetupStep.loopback) {
                    SettingsRow(title: "回环连接", symbol: "point.3.connected.trianglepath.dotted",
                                value: status.loopbackText)
                }
                .accessibilityIdentifier("connection.loopback")
                NavigationLink(value: SetupStep.pairing) {
                    SettingsRow(title: "配对这台 iPhone", symbol: "link", value: status.pairingText)
                }
                .accessibilityIdentifier("connection.pairing")
                NavigationLink(value: SetupStep.developerMode) {
                    SettingsRow(title: "开发者模式", symbol: "hammer")
                }
                Button {
                    report = nil
                    checkStarted = Date()
                } label: {
                    if checkStarted == nil { Label("重新检测", systemImage: "arrow.clockwise") }
                    else { HStack { ProgressView(); Text("正在检测回环和配对") } }
                }
                .disabled(checkStarted != nil)
                .accessibilityIdentifier("connection.recheck")
                if let report {
                    Text(verbatim: report).font(.footnote).foregroundStyle(.secondary)
                        .accessibilityIdentifier("connection.checkResult")
                }
            } footer: {
                Text("刷新 App 名单需要回环和有效配对。已有的读屏连接可能仍在工作，实际保存内容请看「今天 → 本地摘要」。")
            }
            Section {
                NavigationLink(value: SetupStep.background) {
                    SettingsRow(title: "后台运行", symbol: "moon", value: "可选")
                }
                .accessibilityIdentifier("connection.background")
                NavigationLink {
                    LoopbackShortcutPage().settingsPage()
                } label: {
                    SettingsRow(title: "断线恢复", symbol: "arrow.clockwise", value: "可选")
                }
                .accessibilityIdentifier("connection.recovery")
            } footer: {
                Text("正常读屏无需创建快捷指令。离开 Wi-Fi 后经常断线时，再按需设置自动重连。")
            }
        }
        .navigationTitle("本地连接")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { model.loopback.resume(); model.diskImage.notice() }
        .task(id: checkStarted) {
            guard let started = checkStarted else { return }
            defer { checkStarted = nil }
            let working = await model.loopbackRecovery.checkFreshConnection(within: .seconds(8))
            guard !Task.isCancelled else { return }
            guard working, model.loopback.isWorking else {
                report = "本次未确认回环可用，未验证配对。"
                return
            }
            guard model.pairingPath != nil else {
                report = "本次回环检测通过，请先配对这台 iPhone。"
                return
            }
            if (model.pairingVerifiedAt ?? .distantPast) < started {
                _ = await model.verifyPairing(force: true)
            }
            guard !Task.isCancelled else { return }
            report = XiaConnectionStatus.current(model).pairingReport(since: started, acceptedAt: model.pairingVerifiedAt)
        }
    }
}

// MARK: Advanced

/// Advanced, the one page of it: what only a few need, by the page it came from. Connection's automation
/// banner or runner, Voice's bridge on a Mac, Memory's run log for the maintainers, and the tools under
/// the hood (diagnostics, the log, testing options).
struct AdvancedSettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        let voice = model.voice
        List {
            // Main's Runner section. The in-process path has no Poki Runner to start or stop (ESP-152).
            if model.automationPath == .runner {
                Section {
                    LabeledContent("Runner", value: Health.runner(model).word)
                    Picker("Stop When Idle For", selection: $model.idleStopSeconds) {
                        ForEach(SettingsHome.idleChoices, id: \.0) { Text($0.1).tag($0.0) }
                    }
                    if model.runnerPaused {
                        Button("Start Now") { model.wakeRunner() }
                    } else {
                        Button("Stop Runner", role: .destructive) { model.pauseRunner() }.disabled(!model.approvals.isEmpty)
                    }
                } header: {
                    Group {
                        SettingsHeader("Connection")
                    }
                    .settingsHeader()
                } footer: {
                    Group {
                        Text("iOS shows the automation banner only while the runner is active. Poki starts it when needed and stops it when idle. Don’t close Poki Runner while an agent is working.")
                    }
                    .settingsFooter()
                }
            }

            // Shown as Voice's own Advanced was: with a bridge set, an answer timed, or no OpenAI key.
            if voice.lastTurnMS != nil || voice.bridge != nil || VoiceDirect.apiKey == nil {
                Section {
                    VoiceAdvancedRows()
                } header: {
                    Group {
                        SettingsHeader("Voice")
                    }
                    .settingsHeader()
                }
            }

            Section {
                DebugBundleRow()
                NavigationLink(value: SettingsRoute.diagnostics) {
                    SettingsRow(title: "Diagnostics", symbol: "stethoscope")
                }
                .accessibilityIdentifier("moreSettings.diagnostics")

                NavigationLink(value: SettingsRoute.log) {
                    SettingsRow(title: "Log", symbol: "doc.text")
                }
                .accessibilityIdentifier("moreSettings.log")

                NavigationLink { TestingOptionsView().settingsPage() } label: {
                    SettingsRow(title: "Testing Options", symbol: "testtube.2")
                }
                .accessibilityIdentifier("moreSettings.testingOptions")
            } header: {
                Group {
                    SettingsHeader("Debugging")
                }
                .settingsHeader()
            } footer: {
                Group {
                    Text("The debug bundle holds logs and settings for Poki’s maintainers. It leaves out keys, passwords, chats, memory and screen text.")
                }
                .settingsFooter()
            }
        }
        .navigationTitle(AppLocalization.text("Advanced"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: Appearance

/// The app's light or dark look, or the iPhone's own (`PokiApp` applies it to every window).
enum Appearance: String, CaseIterable, Identifiable {
    case automatic = "", light, dark
    static let key = "appearance"

    var id: String { rawValue }
    var title: LocalizedStringResource {
        switch self {
        case .automatic: "Automatic"
        case .light: "Light"
        case .dark: "Dark"
        }
    }
    var style: UIUserInterfaceStyle {
        switch self {
        case .automatic: .unspecified
        case .light: .light
        case .dark: .dark
        }
    }

    @MainActor
    func select(reduceMotion: Bool, updatePreference: () -> Void) {
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .filter { $0.activationState == .foregroundActive }
            .flatMap(\.windows)
            .filter { $0.isKeyWindow && !$0.isHidden }
        let transitions = reduceMotion ? [] : windows.compactMap { AppearanceFade(window: $0) }
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction, updatePreference)
        UIView.performWithoutAnimation {
            for window in windows {
                window.overrideUserInterfaceStyle = style
                window.layoutIfNeeded()
            }
        }
        transitions.forEach { $0.start() }
    }
}

@MainActor
private final class AppearanceFade: UIView {
    // Keep the outgoing frame opaque until SwiftUI has rendered the new list selection and UIKit
    // has presented the new traits. Layout alone does not commit a frame to the display.
    private var framesUntilReveal = 3

    init?(window: UIWindow) {
        guard let snapshot = window.snapshotView(afterScreenUpdates: false) else { return nil }
        super.init(frame: window.bounds)
        for case let previous as AppearanceFade in window.subviews { previous.removeFromSuperview() }
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        snapshot.frame = bounds
        snapshot.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(snapshot)
        window.addSubview(self)
    }

    required init?(coder: NSCoder) { nil }

    func start() {
        CADisplayLink(target: self, selector: #selector(reveal(_:))).add(to: .main, forMode: .common)
    }

    @objc private func reveal(_ link: CADisplayLink) {
        guard superview != nil else { link.invalidate(); return }
        framesUntilReveal -= 1
        guard framesUntilReveal == 0 else { return }
        link.invalidate()
        UIView.animate(withDuration: 0.24, delay: 0, options: [.curveEaseInOut, .allowUserInteraction]) {
            self.alpha = 0
        } completion: { _ in
            self.removeFromSuperview()
        }
    }
}

/// Settings › Appearance: Automatic, Light or Dark.
struct AppearanceView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(Appearance.key) private var choice = Appearance.automatic.rawValue

    var body: some View {
        List {
            Section {
                ForEach(Appearance.allCases) { option in
                    Button {
                        guard choice != option.rawValue else { return }
                        option.select(reduceMotion: reduceMotion) { choice = option.rawValue }
                    } label: {
                        HStack {
                            Text(verbatim: AppLocalization.text(option.title)).foregroundStyle(Color(.label))
                            Spacer()
                            // Keep the same view and layout when the selection moves. A list row
                            // can animate an inserted symbol independently of the window's fade.
                            Image(systemName: "checkmark")
                                .font(.allo(.body, .semibold))
                                .foregroundStyle(option.rawValue == choice ? Tint.blueText : Color.clear)
                                .transaction {
                                    $0.animation = nil
                                    $0.disablesAnimations = true
                                }
                                .accessibilityHidden(true)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(option.rawValue == choice ? .isSelected : [])
                    .accessibilityIdentifier("appearance.\(option == .automatic ? "automatic" : option.rawValue)")
                }
            } footer: {
                Group {
                    Text("Automatic follows the iPhone’s appearance setting.")
                }
                .settingsFooter()
            }
        }
        .navigationTitle(AppLocalization.text("Appearance"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Settings › Language: the effective iOS app language or one of Poki’s bundled translations.
private struct LanguageSettingsView: View {
    @Bindable private var localization = AppLocalization.shared

    static var selectionTitle: String { title(for: AppLocalization.shared.preference) }

    private static func title(for language: String) -> String {
        if language == AppLocalization.system { return AppLocalization.text("Follow System") }
        return Locale(identifier: language).localizedString(forIdentifier: language) ?? language
    }

    var body: some View {
        List {
            Section {
                ForEach([AppLocalization.system] + AppLocalization.languages, id: \.self) { language in
                    let selected = localization.preference == language
                    Button { localization.preference = language } label: {
                        HStack {
                            Text(verbatim: Self.title(for: language)).foregroundStyle(Color(.label))
                            Spacer()
                            if selected {
                                Image(systemName: "checkmark").font(.allo(.body, .semibold)).foregroundStyle(Tint.blueText)
                            }
                        }
                        .contentShape(.rect)
                    }
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityIdentifier("language.\(language)")
                }
            }
        }
        .navigationTitle(AppLocalization.text("Language"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Settings › About: the installed version and the single re-entry point to What's New.
struct AboutSettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var showsWhatsNew = false
    @ScaledMetric(relativeTo: .body) private var iconSize = SettingsRowMetrics.iconSize
    @ScaledMetric(relativeTo: .body) private var iconSpacing = SettingsRowMetrics.iconSpacing

    private var compact: Bool { sizeClass != .regular }
    private var matchingRelease: WhatsNewRelease? {
        WhatsNewCatalog.release(for: model.signer.installedVersion)
    }

    var body: some View {
        List {
            Section {
                HStack(spacing: min(18, iconSpacing)) {
                    Group {
                        if let image = PokiMood.cutout(.ready, small: true) {
                            Image(uiImage: image).resizable().interpolation(.high).scaledToFit().scaleEffect(1.08)
                        }
                    }
                    .frame(
                        width: min(SettingsRowMetrics.maximumIconSize, iconSize),
                        height: min(SettingsRowMetrics.maximumIconSize, iconSize)
                    )
                    .background(Tint.portrait, in: .circle)
                    .clipShape(.circle)
                    .padding(.vertical, SettingsRowMetrics.iconLineInset)
                    .accessibilityHidden(true)

                    Text("Current Version")
                        .font(.allo(.body))
                        .foregroundStyle(Color(.label))
                    Spacer(minLength: 8)
                    Text(verbatim: model.signer.installedVersion)
                        .font(.allo(.subheadline))
                        .monospacedDigit()
                        .foregroundStyle(Color(.secondaryLabel))
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("about.currentVersion")

                if matchingRelease != nil {
                    Button { showsWhatsNew = true } label: {
                        HStack(spacing: 8) {
                            SettingsRow(title: "What’s New", symbol: "sparkles")
                            Image(systemName: "chevron.right")
                                .font(.allo(.footnote, .semibold))
                                .foregroundStyle(Color(.tertiaryLabel))
                                .accessibilityHidden(true)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("about.whatsNew")
                }
            } footer: {
                if matchingRelease != nil {
                    Text("Review what’s new in this version anytime.")
                }
            }
        }
        .navigationTitle(AppLocalization.text("About"))
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(isPresented: Binding(get: { showsWhatsNew && compact && matchingRelease != nil }, set: { showsWhatsNew = $0 })) {
            if let release = matchingRelease {
                WhatsNewView(release: release) { showsWhatsNew = false }
            }
        }
        .sheet(isPresented: Binding(get: { showsWhatsNew && !compact && matchingRelease != nil }, set: { showsWhatsNew = $0 })) {
            if let release = matchingRelease {
                WhatsNewView(release: release) { showsWhatsNew = false }
                    .presentationSizing(.page)
                    .presentationDragIndicator(.visible)
            }
        }
    }
}

/// Approvals (ESP-469 board "03 审批"): what always needs you, how Poki asks before a sensitive step, and
/// how much your chat model may approve by itself. The way of asking is chosen here and on Poki's card (the
/// same setting); the chat's Approvals are off line links here to turn them back on. The sensitivity's
/// four levels are the stops of a slider, least asking on the left.
struct SecurityApprovalSections: View {
    @Environment(AppModel.self) private var model
    /// The way of asking says itself in one line; Learn More opens the whole of it.
    @State private var more = false

    var body: some View {
        @Bindable var model = model
        Group {
            Section {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: "lock.fill").foregroundStyle(Tint.amberInk).accessibilityHidden(true)
                    Text(ApprovalCopy.alwaysConfirm)
                        .font(.allo(.subheadline, .medium)).foregroundStyle(Tint.amberInk)
                }
                .padding(.vertical, 4)
                .listRowBackground(Tint.amberSoft)
            }

            Section {
                Picker("Approval Method", selection: $model.approvalMode) {
                    ForEach(ApprovalClassifier.Mode.allCases) { Text($0.title).tag($0) }
                }
                .accessibilityIdentifier("approvals.mode.picker")
            } footer: {
                Group {
                    VStack(alignment: .leading, spacing: 6) {
                        switch model.approvalMode {
                        case .reply: Text("Poki asks in the chat and proceeds after you reply.")
                        case .confirm: Text("Tap Allow or Don’t Allow in the Live Activity, a notification, or Poki.")
                        case .off: Text("Optional steps run automatically without asking.")
                        }
                        if more {
                            // Only what the line above and the banner do not already say.
                            if model.approvalMode == .reply {
                                Text("Away from Poki you can answer from the notification. Outside agents have no chat, so their steps ask with Allow and Don’t Allow.")
                            }
                            Text(ApprovalCopy.sensitiveSteps)
                        } else {
                            Button("Learn More") { withAnimation(.snappy) { more = true } }
                                .font(.allo(.footnote, .semibold))
                                .foregroundStyle(Tint.blueText)
                                .buttonStyle(.borderless)
                                .padding(.top, 2)
                                .accessibilityIdentifier("approvals.learnMore")
                        }
                    }
                }
                .settingsFooter()
            }
            .accessibilityIdentifier("approvals.mode")

            if model.approvalMode != .off {
                Section {
                    SensitivitySlider(level: $model.classifierLevel)
                } header: {
                    Group {
                        Text("Sensitivity").textCase(nil)
                    }
                    .settingsHeader()
                } footer: {
                    Group {
                        switch model.classifierLevel {
                        case .permissive: Text("Your chat model approves a step in Poki’s own chat unless it clearly has nothing to do with what you asked, or you said no.")
                        case .balanced: Text("Your chat model approves a step in Poki’s own chat when it directly serves what you asked for. You are asked about the rest.")
                        case .strict: Text("Your chat model approves a step in Poki’s own chat only when you asked for that exact action. You are asked about the rest.")
                        case .everything: Text("Nothing is approved automatically. Each request needs your answer.")
                        }
                    }
                    .settingsFooter()
                }
            }
        }
    }
}

/// Settings › Approvals: what Poki and agents may do without asking, and Automatic Unlock with it
/// (what Poki may do by itself, the owner, Nov 21 2026).
struct ApprovalsSettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var showsAutoUnlockPasscode = false

    var body: some View {
        List {
            SecurityApprovalSections()
            if model.supportsAutoUnlock || model.autoUnlock.enabled {
                AutoUnlockSection(setting: model.autoUnlock, canEnable: model.supportsAutoUnlock,
                                  showsPasscode: $showsAutoUnlockPasscode)
            }
        }
        .navigationTitle(AppLocalization.text("Approvals"))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showsAutoUnlockPasscode) {
            AutoUnlockPasscodeForm(setting: model.autoUnlock)
        }
    }
}

/// The sensitivity as a slider with one stop per level, least asking on the left (the owner's ask, Nov 20
/// 2026, in place of four segments). Each level's name sits under its stop, and tapping a name moves there.
struct SensitivitySlider: View {
    @Binding var level: ApprovalClassifier.Level

    private var levels: [ApprovalClassifier.Level] { ApprovalClassifier.Level.allCases }

    var body: some View {
        let stop = Binding<Double>(
            get: { Double(levels.firstIndex(of: level) ?? 1) },
            set: { level = levels[min(levels.count - 1, max(0, Int($0.rounded())))] })
        VStack(spacing: 6) {
            Slider(value: stop, in: 0...Double(levels.count - 1), step: 1) {
                Text("Sensitivity")
            }
            .sensoryFeedback(.selection, trigger: level)
            .accessibilityValue(Text(level.title))
            .accessibilityIdentifier("approvals.sensitivity")

            // The names under the stops: the first and last flush with the track's ends, the middle
            // ones centred on their stop.
            GeometryReader { geo in
                let inset: CGFloat = 14
                let track = max(0, geo.size.width - inset * 2)
                let last = levels.count - 1
                ZStack(alignment: .leading) {
                    ForEach(Array(levels.enumerated()), id: \.element) { index, choice in
                        let x = inset + track * CGFloat(index) / CGFloat(max(1, last))
                        Button {
                            withAnimation(.snappy) { level = choice }
                        } label: {
                            Text(choice.title)
                                .font(choice == level ? Font.footnote.weight(.semibold) : Font.footnote)
                                .foregroundStyle(choice == level ? Color.primary : Color.secondary)
                                .lineLimit(1)
                                .fixedSize()
                        }
                        .buttonStyle(.borderless)
                        .alignmentGuide(.leading) { d -> CGFloat in
                            if index == 0 { return 0 }
                            if index == last { return d.width - geo.size.width }
                            return d[HorizontalAlignment.center] - x
                        }
                        .accessibilityHidden(true)
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .leading)
            }
            .frame(height: 20)
        }
        .padding(.vertical, 6)
    }
}

/// Agents: the MCP relay outside agents come through (its switch and address), then the agents that control
/// this iPhone through Poki (list, add, revoke, each one's QR code and address).
struct AgentsAndRelayView: View {
    @Environment(AppModel.self) private var model
    @Binding var path: NavigationPath
    @AppStorage(XiaRemoteTodos.readPermissionKey, store: PokiStorage.live.defaults) private var allowTodoReading = false
    @AppStorage(XiaRemoteTodos.permissionKey, store: PokiStorage.live.defaults) private var allowTodoCreation = false

    private var relayLine: String {
        if model.activeRelay != nil, model.relayStatus.isOffline { return Health.relaySummary(model) }
        return XiaConnectionStatus.relay(configured: model.relayAddress != nil, enabled: model.relayEnabled,
                                          status: model.relayStatus)
    }

    var body: some View {
        List {
            Section {
                Toggle(isOn: Binding(get: { model.relayEnabled && model.relayAddress != nil }, set: { model.setRelayEnabled($0) })) {
                    SettingsLabel {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("MCP Relay")
                            Text(relayLine)
                                .font(.allo(.footnote, .regular)).foregroundStyle(Color(.secondaryLabel))
                        }
                    } icon: {
                        Image(systemName: "antenna.radiowaves.left.and.right")
                    }
                }
                .disabled(model.relayAddress == nil)

                NavigationLink(value: SettingsRoute.relay) {
                    LabeledContent {
                        Text(model.relayAddress.map { $0.origin.host() ?? $0.origin.absoluteString } ?? AppLocalization.text(LocalizedStringResource("Not Set")))
                            .foregroundStyle(model.relayAddress == nil ? Color.orange : Color.secondary)
                    } label: {
                        SettingsLabel("Address", systemImage: "network")
                    }
                }
            // No "MCP Relay" header: the switch under it already says it (the owner, Nov 20 2026).
            } footer: {
                Group {
                    Text("中继仅用于外部智能体。新连接需要在这台 iPhone 上点「允许」。本机语音和实时对话都不需要中继。")
                }
                .settingsFooter()
            }

            Section {
                Toggle("允许外部智能体读取今日待办", isOn: $allowTodoReading)
                Toggle("允许外部智能体新增待办", isOn: $allowTodoCreation)
            } header: {
                SettingsHeader("待办权限")
            } footer: {
                Text("两项权限默认关闭。开启后适用于所有已授权地址。摘要和原文权限在「选择 App」中分别设置。")
                    .settingsFooter()
            }

            Section {
                ForEach(model.identity.secrets) { secret in
                    let last = SessionStore.shared.sessions(for: secret, among: model.identity.secrets).first
                    NavigationLink(value: SettingsRoute.connector(secret)) {
                        LabeledContent {
                            Text(last.map { ChatTime.row($0.updated) } ?? AppLocalization.text(LocalizedStringResource("Not Used Yet")))
                        } label: {
                            // An agent's own badge is its picture; only the generic symbol takes the round ground.
                            if let client = secret.agent ?? last?.client {
                                HStack(spacing: 12) {
                                    AgentBadge(name: client, size: 30)
                                    Text(verbatim: secret.name)
                                }
                            } else {
                                SettingsLabel { Text(verbatim: secret.name) } icon: { Image(systemName: "point.3.connected.trianglepath.dotted") }
                            }
                        }
                    }
                    .swipeActions { Button("Revoke", role: .destructive) { model.revoke(secret) } }
                    // 752's Agents and Relay had it too: a long press revokes.
                    .contextMenu { Button("Revoke Access", systemImage: "xmark.circle", role: .destructive) { model.revoke(secret) } }
                }
                Button(action: add) {
                    SettingsLabel { Text("Add Agent") } icon: { Image(systemName: "plus") }
                }
                .disabled(model.relayAddress == nil)
            } header: {
                Group {
                    SettingsHeader("已授权的 MCP 地址")
                }
                .settingsHeader()
            } footer: {
                Group {
                    if model.relayAddress == nil {
                        Text("先设置专用中继，再为每个智能体生成独立的 MCP 地址。")
                    } else {
                        Text("已授权 \(model.identity.secrets.count) 个地址。中继在线表示手机已接入中继。左滑地址可撤销授权。")
                    }
                }
                .settingsFooter()
            }
        }
        .navigationTitle(AppLocalization.text("External Connections"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func add() {
        guard model.relayAddress != nil else { return }
        let secret = model.addConnector(name: "")
        path.append(SettingsRoute.connector(secret))
    }
}

extension SetupStep {
    /// Short row title on the Setup page's list of what this iPhone needs.
    var rowTitle: LocalizedStringKey {
        switch self {
        case .developerMode: "Developer Mode"
        case .loopback: "Local Connection"
        case .pairing: "Pair This iPhone"
        case .automation: "UI Automation"
        case .background: "后台运行"
        case .runner: "Poki Runner"
        }
    }
}

// MARK: Rows

/// A white group with 12 pt corners on the grouped grey (the boards' rows).
struct GroupCard: ViewModifier {
    func body(content: Content) -> some View {
        content.frame(maxWidth: .infinity).background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 12, style: .continuous))
    }
}

extension View {
    func groupCard() -> some View { modifier(GroupCard()) }
    /// The 0.5 pt separator under a row, from the leading edge of the text.
    func rowDivider(_ show: Bool = true, leading: CGFloat = 16) -> some View {
        overlay(alignment: .bottom) {
            if show { ChatColor.separator.frame(height: 0.5).padding(.leading, leading) }
        }
    }
}

struct GroupedSection<Content: View>: View {
    var title: LocalizedStringKey
    var footer: LocalizedStringKey?
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.allo(.footnote)).foregroundStyle(Color(.secondaryLabel)).padding(.horizontal, 16)
            VStack(spacing: 0) { content }.groupCard()
            if let footer {
                Text(footer).font(.allo(.footnote)).foregroundStyle(Color(.secondaryLabel)).padding(.horizontal, 16)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct Chevron: View {
    var body: some View { Text(verbatim: "›").font(.allo(.body, .semibold)).foregroundStyle(Color(.tertiaryLabel)) }
}

private struct DetailsIssueRow: View {
    @Environment(AppModel.self) private var model
    var issue: Issue
    var openSetup: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(issue.title, systemImage: "exclamationmark.triangle.fill")
                .font(.allo(.subheadline, .semibold))
                .symbolRenderingMode(.multicolor)
            Text(issue.text)
                .font(.allo(.subheadline))
                .foregroundStyle(Color(.secondaryLabel))
            if let button = issue.button {
                Button(button) { issue.act(model, openSetup: openSetup) }
                    .font(.allo(.subheadline, .semibold))
                    .foregroundStyle(Site.blue)
                    .buttonStyle(.borderless)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The first tile on Poki's details: main's Pause and Resume pair, and Turn On while Poki is off.
/// Standing by (right after Turn On, or after the idle minute) is Resume, as on main.
enum PowerTile: Equatable {
    case pause, resume, turnOn

    @MainActor init(model: AppModel, running: Bool) {
        if model.sessionOn && !model.runnerPaused || running { self = .pause }
        else if model.sessionOn { self = .resume }
        else { self = .turnOn }
    }
}

/// The provider's letter on its coloured tile.
struct ProviderTile: View {
    var provider: ModelProvider
    @ScaledMetric(relativeTo: .body) private var scaledSize: CGFloat = 29
    private let baseSize: CGFloat

    init(provider: ModelProvider, size: CGFloat = 29) {
        self.provider = provider
        baseSize = size
        _scaledSize = ScaledMetric(wrappedValue: size, relativeTo: .body)
    }

    private var size: CGFloat { min(baseSize * 1.5, max(baseSize * 0.9, scaledSize)) }

    var body: some View {
        Group {
            if let logo = provider.logo {
                Image(logo).renderingMode(.template).resizable().scaledToFit().padding(size * 0.2)
            } else {
                Image(systemName: "server.rack").font(.system(size: size * 0.45, weight: .semibold))
            }
        }
        .foregroundStyle(.white)
        .frame(width: size, height: size)
        .background(Color(hex: provider.tile), in: .circle)
        .accessibilityHidden(true)
    }
}

extension ModelProvider {
    /// The provider's own logo in the asset catalog (Poki/ProviderIcons).
    var logo: String? {
        switch self {
        case .anthropic: "Provider-anthropic"
        case .openai, .chatgpt: "Provider-openai"
        case .gemini: "Provider-googlegemini"
        case .deepseek: "Provider-deepseek"
        case .openrouter: "Provider-openrouter"
        case .custom: nil
        }
    }
}

struct ComposerSettingsView: View {
    static let modelKey = "composer.showModelShortcut"

    @AppStorage(Self.modelKey) private var showsModel = true

    var body: some View {
        List {
            Section("Quick Access") {
                Toggle("Model", isOn: $showsModel)
                    .accessibilityIdentifier("composer.preference.model")
            }

            Section("Preview") {
                ComposerInputView(input: .constant(""), focused: .constant(false), adding: .constant(false),
                                  settingsPresented: .constant(false), running: false, isSettingsPreview: true,
                                  send: { _, _ in }, stop: {}, openVoice: {})
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
            }
        }
        .navigationTitle(AppLocalization.text("Input Field"))
        .navigationBarTitleDisplayMode(.inline)
    }
}
