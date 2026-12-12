import XCTest
@testable import Poki

final class XiaChatCommandTests: XCTestCase {
    private var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(secondsFromGMT: 7 * 3_600)!
        return value
    }

    private func time(_ day: Int, _ hour: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
    }

    func testUnsentVoiceAndLateInputStayInTheOriginalConversation() {
        var drafts = XiaSessionDrafts()
        drafts["first"] = "语音草稿"
        XCTAssertTrue(drafts["second"].isEmpty)
        drafts["second"] = "另一件事"
        drafts["first"] += "。"
        XCTAssertEqual(drafts["second"], "另一件事")
        XCTAssertEqual(drafts["first"], "语音草稿。")
        drafts["first"] = ""
        XCTAssertTrue(drafts["first"].isEmpty)
    }

    func testDirectTypedAndDictatedRequests() {
        let cases = [
            ("提醒我明天上午9点交报价", "明天上午9点交报价"),
            ("明天上午九点，提醒我交报价。", "明天上午九点交报价"),
            ("请帮我记一下，今晚和小禾吃饭。", "今晚和小禾吃饭"),
            ("帮我加个待办：回电话", "回电话"),
            ("添加待办：买咖啡", "买咖啡"),
            ("Add a to-do: Call An", "Call An")
        ]
        for (text, title) in cases {
            XCTAssertEqual(XiaTodayCommand.intent(text), .add(title), text)
        }
        XCTAssertEqual(XiaTodayCommand.intent("添加待办："), .missingTitle)
        XCTAssertEqual(XiaTodayCommand.intent("提醒我明天上午9点"), .missingTitle)
        XCTAssertEqual(XiaTodayCommand.intent("提醒我" + String(repeating: "字", count: 281)), .missingTitle)
    }

    func testQuickMicrophoneUnderstandsTimedPlansWithoutWritingOrdinaryChat() {
        XCTAssertEqual(XiaTodayCommand.voiceIntent("今晚和小禾吃饭。"), .add("今晚和小禾吃饭"))
        XCTAssertEqual(XiaTodayCommand.voiceIntent("明天上午九点交报价"), .add("明天上午九点交报价"))
        XCTAssertEqual(XiaTodayCommand.voiceIntent("我几点出发？"), .trips)
        for line in ["今晚和小禾吃饭吗", "今晚和小禾吃饭？", "今晚不和小禾吃饭", "跟小禾确认餐厅",
                     "有人说明天开会", "明天可能开会", "明晚如果有空就吃饭", "今晚和谁吃饭"] {
            XCTAssertNil(XiaTodayCommand.voiceIntent(line), line)
        }
        XCTAssertNil(XiaTodayCommand.intent("今晚和小禾吃饭"))
    }

    func testReadOnlyQuestionsAndOrdinaryChatAreNotWrites() {
        for text in ["今天有哪些待办？", "我今天还有什么安排", "查看今日待办", "今天要做什么"] {
            XCTAssertEqual(XiaTodayCommand.intent(text), .today, text)
        }
        for text in ["下一趟行程", "待出行", "我的车票", "我几号出发？", "请帮我查一下我的机票"] {
            XCTAssertEqual(XiaTodayCommand.intent(text), .trips, text)
        }
        for text in ["今晚和小禾吃饭", "不要提醒我回电话", "他说要提醒我明天交报价", "你能提醒我吗？",
                     "提醒我是什么意思", "提醒我这个功能怎么用", "明天提醒我交报价吗", "添加待办怎么用",
                     "今天有哪些待办值得优先做？", "讲讲下一趟行程的天气", "请解释「提醒我」"] {
            XCTAssertFalse(XiaTodayCommand.recognizes(text), text)
        }
    }

    @MainActor
    func testExactAndPeriodOnlySchedulesDeduplicateAcrossReloadWithoutReadingDetailsAloud() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("today.json")
        let store = XiaTodayStore(fileURL: url)
        let now = time(12, 10)
        let first = XiaTodayCommand.apply(.add("明天上午9点交报价"), to: store, now: now, calendar: calendar)
        XCTAssertEqual(first.kind, .created)
        XCTAssertFalse(first.spoken.contains("报价"))
        XCTAssertEqual(store.items.first?.dueAt, time(13, 9))
        let reopened = XiaTodayStore(fileURL: url)
        let repeatRequest = XiaTodayCommand.apply(.add("明天上午 9点，交报价"), to: reopened, now: now, calendar: calendar)
        XCTAssertEqual(repeatRequest.kind, .existing)
        XCTAssertEqual(repeatRequest.itemID, first.itemID)
        let dictated = XiaTodayCommand.apply(.add("明天上午九点交报价"), to: reopened, now: now, calendar: calendar)
        XCTAssertEqual(dictated.itemID, first.itemID)
        XCTAssertEqual(reopened.items.count, 1)
        let dinner = XiaTodayCommand.apply(.add("今晚和小禾吃饭"), to: reopened, now: now, calendar: calendar)
        XCTAssertEqual(dinner.kind, .created)
        let item = try XCTUnwrap(reopened.items.first { $0.id == dinner.itemID })
        XCTAssertNil(item.dueAt)
        XCTAssertEqual(item.scheduleDay, time(12, 0))
        XCTAssertEqual(item.scheduleText, "今晚")
        XCTAssertFalse(dinner.message.contains("小禾"))
        XCTAssertFalse(dinner.spoken.contains("小禾"))
        XCTAssertEqual(reopened.pendingReminders(at: now).map(\.at), [time(13, 9)])
        let today = XiaTodayCommand.apply(.today, to: reopened, now: now, calendar: calendar)
        XCTAssertEqual(today.spoken, "今天还有 1 件待办")
        try reopened.setCompleted(id: item.id, completed: true)
        XCTAssertEqual(XiaTodayCommand.apply(.today, to: reopened, now: now, calendar: calendar).spoken, "今天暂无待办")
        let next = XiaTodayCommand.apply(.add("今晚和小禾吃饭"), to: reopened, now: time(13, 10), calendar: calendar)
        XCTAssertNotEqual(next.itemID, dinner.itemID)
    }

    @MainActor
    func testOneExplicitVenueReachesDinnerDetailWithoutInventingAnAlarm() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = XiaTodayStore(fileURL: folder.appendingPathComponent("today.json"))
        let request = try XCTUnwrap(XiaTodayCommand.intent("帮我记一下今晚和小禾在青屿酒家吃饭"))
        let reply = XiaTodayCommand.apply(request, to: store, now: time(12, 10), calendar: calendar)
        let dinner = try XCTUnwrap(store.items.first { $0.id == reply.itemID })
        XCTAssertEqual(dinner.invitationPlace, "青屿酒家")
        XCTAssertNil(dinner.dueAt)
        XCTAssertNil(dinner.coordinates)
        XCTAssertFalse(reply.spoken.contains("青屿酒家"))
    }

    @MainActor
    func testVoiceQuoteOnlyIncludesLastSpokenExchangeAndCannotRunAsALocalCommand() throws {
        let lines = [VoiceLine(role: .you, text: "Earlier question"),
                     VoiceLine(role: .poki, text: "Earlier response"),
                     VoiceLine(role: .you, text: "提醒我明天开会"),
                     VoiceLine(role: .note, text: "Private status"),
                     VoiceLine(role: .tool, text: "Private tool output"),
                     VoiceLine(role: .poki, text: "请用本机语音。")]
        XCTAssertEqual(ChatModel.suggestedVoiceTodo(lines), "明天开会")
        XCTAssertNil(ChatModel.suggestedVoiceTodo([VoiceLine(role: .poki, text: "提醒我明天开会")]))
        XCTAssertNil(ChatModel.suggestedVoiceTodo(lines + [VoiceLine(role: .you, text: "今晚和小禾吃饭吗？")]))
        XCTAssertNil(ChatModel.suggestedVoiceTodo(lines + [VoiceLine(role: .you, text: "不用了")]))
        let voiceEntries = SessionStore.entries(voice: lines, started: Date())
        var session = SavedSession(id: "voice-check", kind: .poki, client: nil, title: "Private voice title",
                                   started: .now, updated: .now, live: false, outcome: nil,
                                   entries: voiceEntries, calls: [])
        XCTAssertNil(session.continuationTask)
        session.entries.insert(ChatEntry(.you("Previous typed task", delivered: true)), at: 0)
        XCTAssertEqual(session.continuationTask, "Previous typed task")
        XCTAssertTrue(session.modelContext.contains("Previous typed task"))
        XCTAssertFalse(session.modelContext.contains("Private"))
        XCTAssertFalse(session.modelContext.contains("明天开会"))
        let quote = try XCTUnwrap(ChatModel.quoteLastExchange(lines))
        XCTAssertTrue(quote.contains("提醒我明天开会"))
        XCTAssertTrue(quote.contains("请用本机语音。"))
        XCTAssertFalse(quote.contains("Earlier"))
        XCTAssertFalse(quote.contains("Private"))
        XCTAssertNil(XiaTodayCommand.intent(quote))
        XCTAssertNil(ChatModel.quoteLastExchange([VoiceLine(role: .poki, text: "Greeting")]))
        XCTAssertNil(ChatModel.quoteLastExchange([VoiceLine(role: .you, text: " ")]))
    }

    @MainActor
    func testOwnerQueriesAndVoiceNeverBecomeModelContext() async throws {
        let id = UUID().uuidString
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: id))
        defer {
            defaults.removePersistentDomain(forName: id)
            try? FileManager.default.removeItem(at: folder)
        }
        let sessions = SessionStore(folder: folder, defaults: defaults)
        let model = AppModel(launcher: FakeLauncher(), pairer: FakePairing(), automation: FakeAutomation())
        defer { model.stopSession() }
        let chat = ChatModel(app: model, store: sessions)
        let initial = chat.entries.map(\.id)
        chat.send("今天有哪些待办", attachments: [])
        XCTAssertEqual(chat.localTodayReply?.kind, .today)
        chat.send("今日待办")
        XCTAssertEqual(chat.localTodayReply?.kind, .today)
        chat.send(spoken: "提醒我")
        XCTAssertEqual(chat.localTodayReply?.kind, .problem)
        XCTAssertEqual(chat.entries.map(\.id), initial)
        XCTAssertFalse(chat.running)
        XCTAssertNil(sessions.session(chat.sessionID))
        let handoff = ChatModel(app: model, kind: .handoff, requester: "Test", store: sessions)
        XCTAssertFalse(handoff.sendLocalToday("今天有哪些待办"))
        XCTAssertNil(handoff.localTodayReply)
        let original = chat.sessionID
        XCTAssertEqual(model.voice.currentConversation?(), original)
        XCTAssertFalse(handoff.offerUnsentVoice("Sample"))
        XCTAssertFalse(chat.offerUnsentVoice(" "))
        XCTAssertTrue(chat.offerUnsentVoice("  提醒我  "))
        XCTAssertTrue(chat.isUnsentVoice)
        XCTAssertEqual(chat.voiceQuote, "提醒我")
        XCTAssertFalse(chat.offerUnsentVoice("Replacement"))
        XCTAssertEqual(chat.entries.map(\.id), initial)
        XCTAssertFalse(chat.running)
        XCTAssertNil(chat.localTodayReply)
        XCTAssertTrue(chat.sendLocalToday("今天有哪些待办"))
        XCTAssertEqual(chat.voiceQuote, "提醒我")
        chat.clearLocalTodayReply()
        chat.appendVoice([VoiceLine(role: .you, text: "今晚开会")], started: Date())
        XCTAssertTrue(chat.isUnsentVoice)
        XCTAssertEqual(chat.voiceQuote, "提醒我")
        XCTAssertNil(chat.voiceTodoTitle)
        chat.dismissVoiceQuote()
        XCTAssertFalse(chat.isUnsentVoice)
        chat.appendVoice([VoiceLine(role: .you, text: "A question"),
                          VoiceLine(role: .note, text: "Disconnected")], started: Date())
        XCTAssertNotNil(chat.voiceQuote)
        XCTAssertFalse(chat.canRetry)
        let visible = chat.entries
        chat.retry()
        XCTAssertEqual(chat.entries, visible)
        XCTAssertFalse(chat.running)
        chat.newConversation()
        XCTAssertNil(chat.voiceQuote)
        XCTAssertNotEqual(model.voice.currentConversation?(), original)
    }

    @MainActor
    func testStorageProblemIsNotReportedAsEmptyOrSaved() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("today.json")
        try Data("incomplete".utf8).write(to: url)
        let store = XiaTodayStore(fileURL: url)
        XCTAssertTrue(XiaTodayCommand.apply(.today, to: store).isError)
        XCTAssertTrue(XiaTodayCommand.apply(.add("回电话"), to: store).isError)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "incomplete")
    }
}
