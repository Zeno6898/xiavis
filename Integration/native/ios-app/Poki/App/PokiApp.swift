import PokiCore
import SwiftUI

@main
struct PokiApp: App {
    @State private var model: AppModel
    @State private var chat: ChatModel
    @State private var inDuoSplitView = false
    @Environment(\.scenePhase) private var scenePhase
    private let startupLog: StartupLog?

    @discardableResult
    static func scheduleStartupWork(routines: RoutineStore = .shared) -> Task<String?, Never> {
        Task.detached(priority: .utility) { routines.importRestoredBackup() }
    }

    init() {
        startupLog = StartupLog.begin()
        // PokiLauncher (Rust) and the relay write to sockets the other side may have closed. In an app,
        // unlike a Rust executable, nothing ignores SIGPIPE, and it would end the whole app.
        signal(SIGPIPE, SIG_IGN)
        // Settings an update, a reinstall or a re-sign lost come back from the Keychain, before anything
        // reads them; from here on every change is mirrored there.
        SettingsVault.restore()
        AppLocalization.publish()
        SettingsVault.watch()
        // Install history lock observers before any local or external agent can query the store.
        _ = HistoryLock.shared
        HistoryCapture.shared.watchLock()
        // Someone updating from an earlier version keeps the dictation microphone it always showed; this
        // reads what that version left behind, so it runs before the conversations and the model load.
        FieldDictation.keepButtonForUpgrade()
        #if DEBUG
        // Only a dedicated UI-test launch flag installs the disposable Memory
        // source records; production launches never write synthetic conversations.
        MemorySourceUITestFixture.installIfRequested()
        #endif
        // Page titles in Allo Rounded, the face for prominent text (Shared/Typeface.swift).
        if let large = Prominent.uiFont(.largeTitle, .bold), let inline = Prominent.uiFont(.headline, .semibold) {
            UINavigationBar.appearance().largeTitleTextAttributes = [.font: large]
            UINavigationBar.appearance().titleTextAttributes = [.font: inline]
        }
        #if DEBUG && targetEnvironment(simulator)
        TestCredential.importIfGiven()
        #endif
        #if DEBUG
        LaunchBackdropRender.writeIfAsked()
        #endif
        let model = AppModel()
        // Started by iOS in the background (a change of place, a shortcut) with Screen History on:
        // reading starts without waiting for Poki to be opened.
        HistoryCapture.shared.monitor(model: model)
        BackgroundRefresh.register { model.background.woke("background refresh") }
        _model = State(initialValue: model)
        let chat = ChatModel(app: model)
        _chat = State(initialValue: chat)
        AskPoki.install(app: model, chat: chat)
        XiaTodayLifecycle.shared.start()
    }

    var body: some Scene {
        WindowGroup {
            RootView().environment(model).environment(chat)
                // Body text in Allo wherever a view does not choose a font of its own.
                .font(.allo(.body))
                #if DEBUG
                .overlay { if UserDefaults.standard.string(forKey: "pokiScreen") == "fonts" { FontCompare().background(Color(.systemBackground)) } }
                #endif
                .environment(\.startupLog, startupLog)
                .environment(\.inDuoSplitView, inDuoSplitView)
                .environment(\.locale, AppLocalization.locale)
                .environment(\.layoutDirection, AppLocalization.locale.language.characterDirection == .rightToLeft ? .rightToLeft : .leftToRight)
                .background(LanguageNavigationFonts())
                .onChange(of: AppLocalization.shared.preference) { _, _ in
                    model.languageChanged()
                    chat.languageChanged()
                }
                .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { _ in
                    updateDuoSplitView()
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { updateDuoSplitView() }
                }
        }
    }

    private func updateDuoSplitView() {
        let placement = PKInProcess.shared().duoPlacement()
        inDuoSplitView = placement != nil && placement != "fullscreen"
    }
}

extension EnvironmentValues {
    @Entry var inDuoSplitView = false
    @Entry var openXiaToday: (() -> Void)? = nil
}

enum XiaAppIdentity {
    static let name = "xiavis"
    static let urlScheme = "xiaminger"
}

struct XiaTodayBackButton: View {
    @Environment(\.openXiaToday) private var openToday

    var body: some View {
        if let openToday {
            Button(action: openToday) {
                Image(systemName: "checklist")
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .glassSurface(in: Circle(), interactive: true)
            .accessibilityLabel("今天")
            .accessibilityIdentifier("xia.openToday")
        }
    }
}

/// Keep unsent text in memory, including quotes from voice. Binding a session ID
/// rather than the current selection keeps a delayed edit in its original thread.
struct XiaSessionDrafts {
    private var bySession: [String: String] = [:]
    subscript(_ id: String) -> String {
        get { bySession[id] ?? "" }
        set { bySession[id] = newValue.isEmpty ? nil : newValue }
    }
}

/// Today is the entry point. Conversations keep their upstream drawer and wide-column layout.
struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(ChatModel.self) private var chat
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.startupLog) private var startupLog
    var sessionStore: SessionStore = .shared
    var shortcutStore: HomeShortcutStore = .shared
    @State private var sidebarWidth: CGFloat?
    private var showsSidebar: Bool { sidebarWidth != nil && wide != .today }
    // Both navigation layouts share the composer while the window changes size.
    @State private var drafts = XiaSessionDrafts()

    private var activeDraft: Binding<String> {
        let id = chat.sessionID
        return Binding(get: { drafts[id] }, set: { drafts[id] = $0 })
    }

    private static let regularSidebarWidth: CGFloat = 375
    private static let minimumDuoSidebarWidth: CGFloat = 280
    private static let minimumChatWidth: CGFloat = 375

    /// What is pushed over the chat in a narrow window.
    @State private var home = NavigationPath()
    @State private var todayPath = NavigationPath()
    @State private var linkedFeature: FeatureRoute?
    @State private var linkedPath = NavigationPath()
    /// The right-hand column when both columns fit.
    @State private var wide: HomeRoute = .today
    @State private var threadsOpen = false
    @State private var detailsOpen = false
    @State private var signingInForVoice = false
    @State private var resumeVoiceAfterSignIn = false
    private struct LocalVoiceRequest: Identifiable {
        let id = UUID()
        let start: Bool
    }
    @State private var localVoice: LocalVoiceRequest?
    @State private var voiceExit: XiaVoiceExit?
    @State private var liveVoiceStart: Task<Void, Never>?
    @State private var detailsPath = NavigationPath()
    @State private var searchNavigation = ConversationSearchNavigation()
    private var searchJump: ConversationSearchJump? { searchNavigation.pending }
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage(AppInterfaceSize.defaultsKey) private var interfaceSize = AppInterfaceSize.system
    @AppStorage(Appearance.key) private var appearance = Appearance.automatic.rawValue
    /// The launch screen is still over the first frame, letting go (`LaunchCurtain`).
    @State private var curtain = true
    @State private var firstFrameDisplayed = false
    @State private var sceneHasBeenActive = false
    private var glassDeferred: Bool { !firstFrameDisplayed || !sceneHasBeenActive }

    enum HomeRoute: Hashable { case today, chat, session(String), voice, setup }

    private enum FeatureRoute: Hashable, Identifiable {
        case senses, memory, places, connection, sessionPreview(String), travelPlan(UUID), todo(UUID)
        var id: Self { self }
    }

    private func show(_ route: HomeRoute) {
        if route == .today {
            liveVoiceStart?.cancel()
            liveVoiceStart = nil
            if model.voice.isOn { model.voice.stop() }
        }
        if localVoice != nil {
            voiceExit = nil
            localVoice = nil
        }
        // Ordinary navigation must not replay a previously selected search result.
        searchNavigation = ConversationSearchNavigation()
        if threadsOpen { withAnimation(ThreadsDrawerMotion.settle) { threadsOpen = false } }
        wide = route
        todayPath = NavigationPath()
        linkedFeature = nil
        home = route == .chat || route == .today ? NavigationPath() : NavigationPath([route])
    }

    private func consumeSearchJump(_ requestID: UUID) {
        searchNavigation.consume(requestID)
    }

    private func openDetails(_ items: [any Hashable] = []) {
        var next = NavigationPath()
        for item in items { next.append(item) }
        detailsPath = next
        detailsOpen = true
    }

    private func openFeature(_ feature: FeatureRoute, memoryPage: MemoryPage? = nil) {
        if detailsOpen {
            // Keep legacy links used within an already open settings stack.
            if feature == .memory {
                detailsPath.append(SettingsRoute.memory)
                if let memoryPage { detailsPath.append(SettingsRoute.memoryPage(memoryPage)) }
            } else if feature == .senses {
                detailsPath.append(DetailsRoute.screenHistory)
            } else if feature == .connection {
                detailsPath.append(DetailsRoute.connection)
            }
        } else if linkedFeature != nil {
            linkedPath.append(feature)
            if let memoryPage { linkedPath.append(SettingsRoute.memoryPage(memoryPage)) }
        } else if wide == .today {
            todayPath.append(feature)
            if let memoryPage { todayPath.append(SettingsRoute.memoryPage(memoryPage)) }
        } else {
            linkedPath = NavigationPath()
            if let memoryPage { linkedPath.append(SettingsRoute.memoryPage(memoryPage)) }
            linkedFeature = feature
        }
    }

    private var todayPage: some View {
        XiaTodayView(
            openChat: { show(.chat) },
            openVoice: { openLocalVoice(start: true) },
            openSenses: { openFeature(.senses) },
            openMemory: { openFeature(.memory) },
            openPlaces: { openFeature(.places) },
            openSettings: { openDetails() }
        )
    }

    private func featureStack<Content: View>(
        path: Binding<NavigationPath>, @ViewBuilder root: () -> Content
    ) -> some View {
        NavigationStack(path: path) {
            root()
                .navigationDestination(for: FeatureRoute.self) { feature in
                    featurePage(feature, path: path)
                }
                .navigationDestination(for: SettingsRoute.self) { route in
                    SettingsDestination(route: route, push: { path.wrappedValue.append($0) },
                                        pop: { if !path.wrappedValue.isEmpty { path.wrappedValue.removeLast() } })
                        .settingsPage()
                }
                .navigationDestination(for: SetupStep.self) { step in
                    SetupStepPage(step: step).settingsPage()
                }
        }
    }

    @ViewBuilder private func featurePage(_ feature: FeatureRoute, path: Binding<NavigationPath>) -> some View {
        switch feature {
        case .senses:
            HistoryPage(asSenses: true).settingsPage()
        case .memory:
            MemoryView(back: {
                if path.wrappedValue.isEmpty { linkedFeature = nil }
                else { path.wrappedValue.removeLast() }
            }).settingsPage()
        case .places:
            XiaTodayPlacesView(embedded: true)
        case .connection:
            SetupSettingsPage(path: path).settingsPage()
        case .travelPlan(let id):
            XiaTravelPlanDetail(id: id)
        case .todo(let id):
            XiaTodayDetail(itemID: id, embedded: true)
        case .sessionPreview(let id):
            SessionView(id: id,
                        back: { if !path.wrappedValue.isEmpty { path.wrappedValue.removeLast() } },
                        searchJump: searchJump?.sessionID == id ? searchJump : nil,
                        onSearchJumpApplied: consumeSearchJump,
                        sessionStore: sessionStore,
                        readOnly: true,
                        revealedSearchEntryID: searchNavigation.revealedEntry(in: id))
        }
    }

    private var sessions: some View {
        SessionsView(
            openChat: { show(.chat) },
            openSession: { show(.session($0)) },
            sessionStore: sessionStore
        )
    }

    /// Opens where a setup hint's problem is fixed. A setup step pushes over the chat on iPhone (the
    /// drawer closes to show it); beside the list (iPad) the chat has no stack of its own to push on,
    /// so the step opens in the profile. Everything else opens in the profile.
    private func fix(_ target: SetupIssueHint.Target, split: Bool) {
        switch target {
        case .step(let step):
            if split {
                openDetails([DetailsRoute.connection, step])
            } else {
                if threadsOpen { withAnimation(ThreadsDrawerMotion.settle) { threadsOpen = false } }
                home.append(step)
            }
        case .setup: openDetails([DetailsRoute.connection])
        case .model: openDetails([DetailsRoute.model])
        case .agents: openDetails([DetailsRoute.agents])
        case .updates: openDetails([DetailsRoute.updates])
        }
    }

    private func chatPage(split: Bool) -> some View {
        ChatView(
            sharedDraft: activeDraft,
            openVoice: openLiveVoice,
            openLocalVoice: { openLocalVoice(start: true) },
            openChatGPTSignIn: { signingInForVoice = true },
            openSetup: { fix(.setup, split: split) },
            openSetupStep: { fix(.step($0), split: split) },
            openModel: { fix(.model, split: split) },
            searchJump: searchJump?.sessionID == chat.sessionID ? searchJump : nil,
            revealedSearchEntryID: searchNavigation.revealedEntry(in: chat.sessionID),
            onSearchJumpApplied: consumeSearchJump,
            openVoiceKey: { openDetails([DetailsRoute.voiceKey]) },
            openThreads: split ? nil : { withAnimation(ThreadsDrawerMotion.settle) { threadsOpen = true } },
            openAgents: { fix(.agents, split: split) },
            openUpdates: { fix(.updates, split: split) },
            sessionStore: sessionStore,
            shortcutStore: shortcutStore
        )
        // The bear stops drawing where it is out of sight: behind the open drawer or the profile over the
        // chat.
        .environment(\.bearCovered, threadsOpen || (detailsOpen && !showsSidebar))
    }

    @ViewBuilder private func destination(_ route: HomeRoute, split: Bool) -> some View {
        switch route {
        case .today:
            todayPage
        case .chat:
            chatPage(split: split)
        case .voice:
            // The voice page keeps its own header and blue ground (not redrawn in ESP-340's first batch).
            VoicePage(
                back: split ? nil : { show(.chat) },
                openModel: { openDetails([DetailsRoute.model]) },
                select: { target in if target == .chat { show(.chat) } }
            )
            .background(Site.blue.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
        case .session(let id):
            SessionView(id: id, back: { show(.chat) },
                        searchJump: searchJump?.sessionID == id ? searchJump : nil,
                        onSearchJumpApplied: consumeSearchJump,
                        sessionStore: sessionStore)
        case .setup:
            SetupChecklist().toolbar(.visible, for: .navigationBar)
        }
    }

    @ViewBuilder private var mainNavigation: some View {
        if wide == .today {
            featureStack(path: $todayPath) { todayPage }
        } else if let sidebarWidth {
            // Two plain stacks side by side, not a NavigationSplitView: its sidebar is a floating panel
            // on iOS 26, set in from the top edge. The left stack is the iPhone's drawer as it is.
            HStack(spacing: 0) {
                NavigationStack { sessions }
                    .frame(width: sidebarWidth)
                Divider().ignoresSafeArea()
                NavigationStack {
                    destination(wide, split: true).id(wide)
                        .navigationDestination(for: SetupStep.self) { SetupStepPage(step: $0).toolbar(.visible, for: .navigationBar) }
                }
            }
        } else {
            NavigationStack(path: $home) {
                chatPage(split: false)
                    .navigationDestination(for: HomeRoute.self) { destination($0, split: false) }
                    .navigationDestination(for: SetupStep.self) { SetupStepPage(step: $0).toolbar(.visible, for: .navigationBar) }
            }
            .threadsDrawer(isOpen: $threadsOpen, enabled: home.isEmpty) { sessions }
        }
    }

    /// The navigation and Poki's profile, apart from `body`: together with its alerts and handlers the one
    /// expression was more than the compiler would type-check in its time limit (main #145).
    private var navigation: some View {
        mainNavigation
            // Every page's top scroll edge is the system's soft one: the chat, the conversations, and
            // the pages pushed over them under the system's bar.
            .softTopEdge()
            // Settings opens from the bottom of the conversations.
            .environment(\.openPokiSettings, { openDetails() })
            .environment(\.openXiaToday, { show(.today) })
            .environment(\.openURL, internalLinks)
            .environment(\.pokiDetailsOpen, detailsOpen)
            // Settings covers the whole screen on iPhone (ESP-469: nothing of the chat shows around it), with
            // its Close button; beside the list on iPad it stays a sheet at a page's width (ESP-376).
            .fullScreenCover(isPresented: Binding(get: { detailsOpen && !showsSidebar }, set: { detailsOpen = $0 })) {
                profilePage
            }
            .sheet(isPresented: Binding(get: { detailsOpen && showsSidebar }, set: { detailsOpen = $0 })) {
                profilePage.presentationSizing(.page).presentationDragIndicator(.visible)
            }
            .sheet(item: $linkedFeature) { feature in
                featureStack(path: $linkedPath) {
                    featurePage(feature, path: $linkedPath)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("关闭", systemImage: "xmark") { linkedFeature = nil }
                                    .accessibilityIdentifier("details.done")
                            }
                        }
                }
                .environment(\.openURL, internalLinks)
            }
            .sheet(item: $localVoice, onDismiss: finishLocalVoice) { request in
                XiaVoiceSheet(startAutomatically: request.start) { destination in
                    voiceExit = destination
                    localVoice = nil
                }
            }
            .sheet(isPresented: $signingInForVoice, onDismiss: {
                if resumeVoiceAfterSignIn {
                    resumeVoiceAfterSignIn = false
                    openLiveVoice()
                }
            }) {
                ChatGPTSignIn { resumeVoiceAfterSignIn = true }
            }
            .onChange(of: PokiEntry.shared.pending, initial: true) { takeEntry() }
            .onChange(of: XiavisNoticeEntry.shared.pending, initial: true) { takeNoticeEntry() }
            .onChange(of: scenePhase) {
                takeEntry()
                takeNoticeEntry()
            }
    }

    private var profilePage: some View {
        PokiDetailsView(
            openSetup: {
                var next = NavigationPath()
                next.append(DetailsRoute.connection)
                detailsPath = next
            },
            openSession: { id, entryID in openRun(id, entryID: entryID) },
            searchJump: searchJump,
            onSearchJumpApplied: consumeSearchJump,
            revealedSearchEntryID: { id in searchNavigation.revealedEntry(in: id) },
            sessionStore: sessionStore,
            path: $detailsPath
        )
        // Presented on its own, so it says the edge's style itself rather than counting on the
        // presenting page's.
        .softTopEdge()
        .environment(\.openURL, internalLinks)
    }

    private var internalLinks: OpenURLAction {
        OpenURLAction { url in
            guard url.scheme == "poki" || url.scheme == XiaAppIdentity.urlScheme else { return .systemAction }
            return route(link: url) ? .handled : .discarded
        }
    }

    var body: some View {
        navigation
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Tint.page.ignoresSafeArea())
        .overlay {
            if curtain {
                LaunchCurtain(firstFrame: { timestamp in
                    startupLog?.frameDisplayed(at: timestamp, glassDeferred: glassDeferred)
                    firstFrameDisplayed = true
                }, done: {
                    curtain = false
                    startupLog?.finish()
                })
                .ignoresSafeArea()
                .allowsHitTesting(false)
            }
        }
        .onGeometryChange(for: CGFloat?.self) { geometry in
            let width = geometry.size.width
            guard width >= Self.regularSidebarWidth + 1 + Self.minimumChatWidth else { return nil }
            guard PKInProcess.canUseDuoSplitView() else { return Self.regularSidebarWidth }
            let windowWidth = width + geometry.safeAreaInsets.leading + geometry.safeAreaInsets.trailing
            return min(Self.regularSidebarWidth, max(Self.minimumDuoSidebarWidth, windowWidth / 3))
        } action: { sidebarWidth = $0 }
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active {
                sceneHasBeenActive = true
                model.becameActive()
                HistoryCapture.shared.appDidBecomeActive()
                XiaTodayLifecycle.shared.start()
                AskPoki.refresh()
                Task { await ModelCatalog.refreshStale() }
            } else if phase == .background {
                model.wentToBackground()
                if model.background.isOn { BackgroundRefresh.schedule() } else { BackgroundRefresh.cancel() }
            }
        }
        .onOpenURL { openExternal(link: $0) }
        // On the window, not the view: sheets and full-screen covers take it too, and Automatic hands back to iOS.
        .onChange(of: appearance, initial: true) { _, value in
            let style = (Appearance(rawValue: value) ?? .automatic).style
            for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
                for window in scene.windows where window.overrideUserInterfaceStyle != style {
                    window.overrideUserInterfaceStyle = style
                }
            }
        }
        .task(id: interfaceSize) {
            // Apply outside the current layout pass. Coalesce events within roughly one frame,
            // while the preview and the rest of the window inherit the same native category.
            try? await Task.sleep(for: .milliseconds(16))
            guard !Task.isCancelled else { return }
            for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
                for window in scene.windows { AppInterfaceSize.apply(interfaceSize, to: window) }
            }
        }
        .task(id: typeSize) {
            await Task.yield()
            guard !Task.isCancelled else { return }
            for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
                for window in scene.windows { AppInterfaceSize.updateNavigationFonts(in: window) }
            }
        }
        .onAppear {
            openLaunchScreen()
            #if DEBUG
            if let seed = UserDefaults.standard.string(forKey: "pokiDraft"), drafts[chat.sessionID].isEmpty {
                drafts[chat.sessionID] = seed
            }
            MemorySourceUITestFixture.beginActualLiveTaskIfRequested(chat)
            #endif
        }
        .environment(\.pokiGlassDeferred, glassDeferred)
        // A conversation archived or deleted (in the list or in Settings) is not left open on screen.
        .onChange(of: SessionStore.shared.removed) { _, removed in
            if let removed { leave(removed.id) }
        }
        .task {
            #if DEBUG
            // Development builds: `-pokiVoiceLink "poki://voice?…"` at launch starts a silent test run.
            if let link = UserDefaults.standard.string(forKey: "pokiVoiceLink"), let url = URL(string: link), url.host() == "voice" {
                show(.chat)
                model.voice.openAtLaunch(url)
            }
            #endif
        }
    }

    private func openExternal(link url: URL) {
        if url.isFileURL, url.pathExtension.lowercased() == "mobiledevicepairing" {
            guard !model.pairingUnderWay else { return }
            do {
                try model.importPairingFile(from: url)
            } catch {
                model.pairingNote = error.localizedDescription
            }
            openDetails([DetailsRoute.connection, SetupStep.pairing])
            return
        }
        guard url.scheme == XiaAppIdentity.urlScheme else { return }
        _ = route(link: url)
    }

    @discardableResult
    private func route(link url: URL) -> Bool {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        switch url.host() {
        case "today":
            detailsOpen = false
            show(.today)
        case "senses":
            openFeature(.senses)
        case "memory":
            let change = items?.first { $0.name == "change" }?.value
            openFeature(.memory, memoryPage: url.path() == "/recent" ? .recent(highlight: change) : nil)
        case "places":
            openFeature(.places)
        case "connection":
            openFeature(.connection)
        case "session":
            guard let id = url.pathComponents.dropFirst().first,
                  sessionStore.session(id) != nil else { return false }
            openRun(id)
        case "chat":
            if let text = items?.first(where: { $0.name == "text" })?.value, !text.isEmpty {
                let id = chat.sessionID
                if !drafts[id].isEmpty { drafts[id] += "\n" }
                drafts[id] += text
                chat.setDraftActivity(true)
            }
            detailsOpen = false
            show(.chat)
        case "voice":
            detailsOpen = false
            // A URL may be opened by another app. Wait for a tap before using the mic.
            openLocalVoice(start: false)
        case "settings":
            openDetails()
        case "reconnect":
            Task { _ = await HistoryCollector.shared.reconnect(model, by: "a link") }
        case "loopback-recovery":
            model.loopbackRecovery.returnedFromShortcut()
        default:
            return false
        }
        return true
    }

    private func openLocalVoice(start: Bool) {
        if model.voice.isOn { show(.chat); return }
        guard localVoice == nil else { return }
        liveVoiceStart?.cancel()
        voiceExit = nil
        localVoice = LocalVoiceRequest(start: start)
    }

    private func finishLocalVoice() {
        defer { voiceExit = nil }
        guard let destination = voiceExit, scenePhase == .active else { return }
        switch destination {
        case .close: break
        case .today: show(.today)
        case .chat(let text):
            show(.chat)
            MessageFieldAsk.shared.ask(prefill: text)
        case .live: openLiveVoice()
        }
    }

    private func openLiveVoice() {
        guard model.voice.canTalkLive else { openLocalVoice(start: true); return }
        show(.chat)
        guard !model.voice.isOn, scenePhase == .active else { return }
        liveVoiceStart?.cancel()
        liveVoiceStart = Task { _ = await model.voice.start() }
    }

    private func takeEntry() {
        guard scenePhase == .active, let request = PokiEntry.shared.take() else { return }
        detailsOpen = false
        show(.chat)
        guard request == .talk, !chat.running, !model.voice.isOn else { return }
        openLiveVoice()
    }

    private func takeNoticeEntry() {
        guard scenePhase == .active, let destination = XiavisNoticeEntry.shared.take() else { return }
        detailsOpen = false
        if destination != .chat { show(.today) }
        switch destination {
        case .chat: show(.chat)
        case .todo(let id):
            XiaTodayStore.shared.reloadIfNeeded()
            if XiaTodayStore.shared.items.contains(where: { $0.id == id }) { todayPath.append(FeatureRoute.todo(id)) }
        case .travel(let id):
            todayPath.append(FeatureRoute.places)
            XiaTravelStore.shared.reloadIfNeeded()
            if XiaTravelStore.shared.plans.contains(where: { $0.id == id }) {
                todayPath.append(FeatureRoute.travelPlan(id))
            }
        case .connection:
            todayPath.append(FeatureRoute.connection)
        }
    }

    /// The conversation `id` left the list. When it is the one in the chat, the chat stops its task and
    /// starts a new conversation (`ChatModel.conversationLeft`); when an outside agent's session with that
    /// id is open over the chat (iPhone) or beside the list (iPad), the chat comes back. The drawer stays
    /// as it is: the owner is in it.
    private func leave(_ id: String) {
        drafts[id] = ""
        chat.conversationLeft(id)
        if wide == .session(id) { wide = .chat }
        if home == NavigationPath([HomeRoute.session(id)]) { home = NavigationPath() }
    }

    /// A run from the Activity Log: Poki's own chat or an outside agent's session.
    private func openRun(_ id: String, entryID: UUID? = nil) {
        guard let session = sessionStore.session(id) else { return }
        if !detailsOpen && (linkedFeature != nil || (wide == .today && !todayPath.isEmpty)) {
            searchNavigation.open(entryID.map { ConversationSearchJump(sessionID: id, entryID: $0) }, preview: true)
            if linkedFeature != nil { linkedPath.append(FeatureRoute.sessionPreview(id)) }
            else { todayPath.append(FeatureRoute.sessionPreview(id)) }
            return
        }
        // A preview in Settings leaves drafts, attachments, and the active conversation in place.
        if Self.usesSessionPreview(id: id, activeID: chat.sessionID, running: chat.running, wide: showsSidebar) {
            if !detailsOpen { detailsPath = NavigationPath() }
            detailsOpen = true
            searchNavigation.open(entryID.map { ConversationSearchJump(sessionID: id, entryID: $0) }, preview: true)
            // A preview is separate from the active chat; don't perturb its transcript selection.
            detailsPath.append(DetailsRoute.sessionPreview(id))
            return
        }
        detailsOpen = false
        if session.kind == .poki {
            if session.id != chat.sessionID { chat.restore(session) }
            show(.chat)
        } else {
            show(.session(id))
        }
        // show() clears the old request; install a new one after routing.
        searchNavigation.open(entryID.map { ConversationSearchJump(sessionID: id, entryID: $0) }, preview: false)
    }

    static func usesSessionPreview(id: String, activeID: String, running: Bool, wide: Bool) -> Bool {
        id != activeID && (running || wide)
    }

    /// Opens an initial screen from the app's local screenshot/test launch flags.
    /// These launch arguments remain unchanged by conversation search.
    private func openLaunchScreen() {
        let defaults = UserDefaults.standard
        if let address = defaults.string(forKey: "pokiVoiceBridge") { _ = model.voice.setBridge(address) }
        // `-pokiHome sessions|paused` (the old home's samples): the conversations, open.
        if defaults.string(forKey: "pokiHome") != nil || defaults.string(forKey: "pokiChat") != nil {
            show(.chat)
            if defaults.string(forKey: "pokiChat") == nil { threadsOpen = true }
        }
        switch defaults.string(forKey: "pokiScreen") {
        case "chat":
            show(.chat)
        case "today":
            show(.today)
        case "home", "threads":
            show(.chat)
            threadsOpen = true
        case "voice":
            show(.voice)
        case "session":
            if let first = SessionStore.shared.ordered.first(where: { $0.kind == .agent || $0.kind == .handoff }) {
                show(.session(first.id))
            }
        case "setup":
            let step = defaults.integer(forKey: "pokiSetupStep")
            if step > 0 {
                let target = SetupStep.shown[min(step, SetupStep.shown.count) - 1]
                openDetails([DetailsRoute.connection, target])
            } else {
                openDetails([DetailsRoute.connection])
            }
        case "moreSettings", "details", "status":
            // More Settings is gone: its rows are on Poki's profile, by what they are about.
            openDetails()
        case "hands", "connection":
            openDetails([DetailsRoute.connection])
        case "rules", "approvals":
            openDetails([DetailsRoute.approvals])
        case "health", "advanced":
            openDetails([DetailsRoute.advanced])
        case "connect", "settings", "agents":
            openDetails([DetailsRoute.agents])
        case "debug":
            openDetails([DetailsRoute.advanced, SettingsRoute.diagnostics])
        case "activity":
            openDetails([DetailsRoute.advanced, SettingsRoute.diagnostics, SettingsRoute.activityPreview])
        case "connector":
            if let first = model.identity.secrets.first {
                openDetails([DetailsRoute.agents, SettingsRoute.connector(first)])
            } else {
                openDetails([DetailsRoute.agents])
            }
        case "model":
            openDetails([DetailsRoute.model])
        case "memory":
            openFeature(.memory)
        case "memoryRecent":
            openFeature(.memory, memoryPage: .recent())
        case "composer":
            openDetails([DetailsRoute.composer])
        case "interfaceSize":
            openDetails([DetailsRoute.interfaceSize])
        case "appearance":
            openDetails([DetailsRoute.appearance])
        case "language":
            openDetails([DetailsRoute.language])
        case "voiceSettings":
            openDetails([DetailsRoute.voice])
        case "conversations":
            openDetails([DetailsRoute.conversations])
        case "screenHistory":
            openFeature(.senses)
        case "updates":
            openDetails([DetailsRoute.updates])
        case "about":
            openDetails([DetailsRoute.about])
        case "steps":
            openDetails([DetailsRoute.history])
        default: break
        }
    }

}

/// A one-shot scroll and a retained, session-scoped reveal serve different purposes.
/// Opening a read-only preview does not disturb the current chat's retained selection.
struct ConversationSearchNavigation {
    private(set) var pending: ConversationSearchJump?
    private var selected: ConversationSearchJump?

    mutating func open(_ jump: ConversationSearchJump?, preview: Bool) {
        pending = jump
        if !preview { selected = jump }
    }

    mutating func consume(_ requestID: UUID) {
        if pending?.requestID == requestID { pending = nil }
    }

    func revealedEntry(in sessionID: String) -> UUID? {
        selected?.sessionID == sessionID ? selected?.entryID : nil
    }
}
