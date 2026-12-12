import XCTest
@testable import Poki

final class XiaInvitationTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 7 * 3_600)!
        return calendar
    }

    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    private func read(_ text: String, id: Int64 = 1, notification: Bool = false, preview: Bool = false) -> [XiaInvitation] {
        let metadata = notification
            ? XiaNotificationMetadata(subtitle: nil, sender: "小禾", conversation: nil, timeBasis: .systemReported, preview: preview)
            : nil
        return XiaInvitation.read(HistoryEntry(id: id, at: date(7, 10), app: "vn.com.vng.zingalo", title: "小禾",
                                              text: text, source: notification ? "notification" : "screen", notification: metadata),
                                  now: date(7, 11), calendar: calendar)
    }

    private func dinner(_ id: Int64, app: String, name: String, notification: Bool = false,
                        preview: Bool = false) throws -> XiaInvitation {
        let metadata = notification
            ? XiaNotificationMetadata(subtitle: nil, sender: name, conversation: " ", timeBasis: .systemReported, preview: preview)
            : nil
        let entry = HistoryEntry(id: id, at: date(7, 10), app: app, title: notification ? "Zalo" : name,
                                 text: "12月8日晚上7点在青屿酒家吃饭，就这么定。",
                                 source: notification ? "notification" : "screen", notification: metadata)
        return try XCTUnwrap(XiaInvitation.read(entry, now: date(7, 11), calendar: calendar).first)
    }

    @MainActor
    func testDinnerAtSameVenueIsSeparateAcrossChatsAndApps() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("today.json")
        let store = XiaTodayStore(fileURL: url)
        let zalo = "vn.com.vng.zingalo"
        let screen = try dinner(1, app: zalo, name: "Thành")
        let notification = try dinner(2, app: zalo.uppercased(), name: " THÀNH ", notification: true, preview: true)
        let colleague = try dinner(3, app: zalo, name: "Thanh")
        let wechat = try dinner(4, app: "com.tencent.xin", name: "Thành")
        let wechatOther = try dinner(5, app: "com.tencent.xin", name: "同事乙")
        XCTAssertEqual(screen.id, notification.id)
        XCTAssertEqual(Set([screen, colleague, wechat, wechatOther].map(\.id)).count, 4)
        let found = [notification, screen, colleague, wechat, wechatOther]
        XCTAssertTrue(try store.importInvitations(found, at: date(7, 11)))
        XCTAssertTrue(store.invitations.isEmpty)
        let reopened = XiaTodayStore(fileURL: url)
        XCTAssertFalse(try reopened.importInvitations(found, at: date(7, 11)))
        XCTAssertEqual(reopened.items.compactMap(\.evidence), [screen, colleague, wechat, wechatOther].map(\.evidence))
        XCTAssertEqual(reopened.pendingReminders(at: date(7, 11)).count, 4)
    }

    @MainActor
    func testDismissalAndAnonymousPagesCannotHideAnotherChat() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = XiaTodayStore(fileURL: folder.appendingPathComponent("today.json"))
        let app = "com.tencent.xin"
        let first = try dinner(1, app: app, name: "甲", notification: true, preview: true)
        let second = try dinner(2, app: app, name: "乙")
        let anonymous = try dinner(3, app: app, name: "微信")
        let untitled = try dinner(4, app: app, name: "")
        let time = date(7, 11)
        _ = try store.importInvitations([first], at: time)
        try store.dismissInvitation(id: first.id)
        let found = [first, second, anonymous, untitled]
        XCTAssertTrue(try store.importInvitations(found, at: time))
        XCTAssertFalse(try store.importInvitations(found, at: time))
        XCTAssertEqual(store.items.map(\.evidence), [second.evidence])
        XCTAssertEqual(Set(store.invitations.map(\.id)), [anonymous.id, untitled.id])
        XCTAssertEqual(store.pendingReminders(at: time).count, 1)
    }

    @MainActor
    func testLegacyVenueKeyKeepsOriginalTodoAndDoesNotAbsorbAnotherChat() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("today.json")
        let app = "com.tencent.xin"
        let first = try dinner(1, app: app, name: "Thành")
        let second = try dinner(2, app: app, name: "Thanh")
        let time = date(7, 11)
        let old = XiaTodayStore(fileURL: url)
        _ = try old.importInvitations([first], at: time)
        let original = try XCTUnwrap(old.items.first)
        try old.rename(id: original.id, title: "我改过的标题")
        var state = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        var items = try XCTUnwrap(state["items"] as? [[String: Any]])
        let legacyID = "吃饭|青屿酒家|\(Int(date(8, 19).timeIntervalSince1970 / 60))"
        XCTAssertEqual(first.legacyID, legacyID)
        items[0]["invitationID"] = legacyID
        items[0]["invitationMatchKey"] = "吃饭|青屿酒家|19:0"
        var context = try XCTUnwrap(items[0]["invitationContext"] as? [String: Any])
        context.removeValue(forKey: "threadLabel")
        items[0]["invitationContext"] = context
        state["items"] = items
        try JSONSerialization.data(withJSONObject: state).write(to: url)
        let migrated = XiaTodayStore(fileURL: url)
        XCTAssertTrue(try migrated.importInvitations([second, first], at: time))
        XCTAssertEqual(migrated.items.count, 2)
        XCTAssertEqual(migrated.items.first?.id, original.id)
        XCTAssertEqual(migrated.items.first?.title, "我改过的标题")
        XCTAssertEqual(migrated.items.last?.evidence, second.evidence)
        XCTAssertFalse(try migrated.importInvitations([second, first], at: time))
    }

    @MainActor
    func testLegacyVenueDismissalRequiresReviewInsteadOfCreatingOrHidingTodos() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("today.json")
        let old = XiaTodayStore(fileURL: url)
        let time = date(7, 11)
        let dismissed = try dinner(1, app: "com.tencent.xin", name: "甲", notification: true, preview: true)
        _ = try old.importInvitations([dismissed], at: time)
        try old.dismissInvitation(id: dismissed.id)
        var state = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let key = try XCTUnwrap(dismissed.legacyID)
        state["invitationDecisions"] = [key: dismissed.expiresAt.timeIntervalSinceReferenceDate]
        try JSONSerialization.data(withJSONObject: state).write(to: url)
        let migrated = XiaTodayStore(fileURL: url)
        let other = try dinner(2, app: "vn.com.vng.zingalo", name: "乙")
        XCTAssertFalse(try migrated.importInvitations([dismissed, other], at: time))
        XCTAssertTrue(migrated.items.isEmpty)
        XCTAssertEqual(Set(migrated.invitations.map(\.id)), [dismissed.id, other.id])
        try migrated.dismissInvitation(id: dismissed.id)
        try migrated.confirmInvitation(id: other.id, title: other.title, dueAt: other.dueAt, at: time)
        XCTAssertFalse(try migrated.importInvitations([dismissed, other], at: time))
        XCTAssertTrue(migrated.invitations.isEmpty)
        XCTAssertEqual(migrated.items.map(\.evidence), [other.evidence])
    }

    func testIndexedChineseAndVietnameseInvitationsReachToday() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let history = HistoryStore(folder: folder)
        defer {
            history.close()
            try? FileManager.default.removeItem(at: folder)
        }
        let app = "vn.com.vng.zingalo"
        let messages = ["12月8日19:00约个饭", "12月8日19:00见个面", "12月8日19:00约你饭",
                        "8 tháng 12 lúc 19h30 GẶP NHAU", "8 tháng 12 lúc 18h30 hỌp"]
        for text in messages { history.add(at: date(7, 10), app: app, title: "同事", text: text) }
        history.add(at: date(7, 10), app: "com.tencent.xin", title: "同事", text: messages[0])
        let rows = await history.invitationEntries(since: date(7, 9), notificationApps: [], screenApps: [app])
        XCTAssertEqual(rows.map(\.text), Array(messages.reversed()))
        XCTAssertEqual(rows.flatMap { XiaInvitation.read($0, now: date(7, 11), calendar: calendar) }.count, messages.count)
        let wrongSource = await history.invitationEntries(since: date(7, 9), notificationApps: [app], screenApps: [])
        XCTAssertTrue(wrongSource.isEmpty)
    }

    func testConfirmedChineseDinnerKeepsDateVenueAndSource() throws {
        let result = try XCTUnwrap(read("12月8日晚上7点在青屿酒家吃饭，就这么定。").first)
        XCTAssertTrue(result.confirmed)
        XCTAssertEqual(result.dueAt, date(8, 19))
        XCTAssertEqual(result.place, "青屿酒家")
        XCTAssertEqual(result.title, "和小禾吃饭")
        XCTAssertEqual(result.evidence, .history(entryID: 1, appBundleID: "vn.com.vng.zingalo", at: date(7, 10)))
    }

    func testVietnameseInviteStaysTentativeAndRelativeNotificationUsesTimestamp() throws {
        let result = try XCTUnwrap(read("Tối mai 7 giờ ở Quán Sen ăn tối nhé?", notification: true).first)
        XCTAssertFalse(result.confirmed)
        XCTAssertEqual(result.dueAt, date(8, 19))
        XCTAssertEqual(result.place, "Quán Sen")
        XCTAssertEqual(result.evidence, .notification(entryID: 1, appBundleID: "vn.com.vng.zingalo", at: date(7, 10)))
    }

    func testNaturalChineseAndVietnameseClockAndCalendarPhrases() throws {
        let cases: [(String, Date)] = [
            ("明晚七点一刻一起吃饭", date(8, 19, 15)),
            ("明早七点三十分开会", date(8, 7, 30)),
            ("下周二下午三点半开会", date(15, 15, 30)),
            ("Thứ ba tuần sau lúc 15h30 họp", date(15, 15, 30)),
            ("Chiều mai 3 giờ rưỡi gặp nhau", date(8, 15, 30)),
            ("Sáng mai 7 giờ đi ăn", date(8, 7)),
            ("Trưa mai 1 giờ đi ăn", date(8, 13)),
            ("08/12/2026 lúc 19h30 đi ăn ở Quán Sen", date(8, 19, 30)),
            ("2026-12-08 19:30 约个饭", date(8, 19, 30))
        ]
        for (text, expected) in cases {
            let result = try XCTUnwrap(read(text, notification: true).first, text)
            XCTAssertEqual(result.dueAt, expected, text)
        }
        let flexible = try XCTUnwrap(read("Tối nay mình đi ăn ở Quán Sen nhé?").first)
        XCTAssertEqual(flexible.timeText, "Tối nay")
        XCTAssertEqual(flexible.place, "Quán Sen")
        XCTAssertFalse(flexible.confirmed)
        XCTAssertNil(flexible.scheduleDay)
        XCTAssertNil(flexible.dueAt)
        let dinner = try XCTUnwrap(read("Tối nay đi ăn ở Quán Sen lúc 7 giờ rưỡi, đã chốt.", notification: true).first)
        XCTAssertEqual(dinner.timeText, "Tối nay 7 giờ rưỡi")
        XCTAssertEqual(dinner.place, "Quán Sen")
        XCTAssertEqual(dinner.dueAt, date(7, 19, 30))
        XCTAssertTrue(dinner.confirmed)
        XCTAssertTrue(XiaInvitation.mayContainInvite(in: "Đi ăn".decomposedStringWithCanonicalMapping))
    }

    func testDeclinedPlansAndQuestionMarksCannotCreateConfirmedItems() throws {
        for text in ["今晚不吃饭，就这么定。", "明晚不能一起吃饭，已确认。", "今晚不去吃晚饭了",
                     "下周二不开会，时间地点都定了。", "Tối nay không đi ăn, đã chốt.",
                     "Tối mai không thể gặp nhau, đã hẹn.", "上周五18点聚餐，已确认。"] {
            XCTAssertTrue(read(text, notification: true).isEmpty, text)
        }
        for text in ["今晚吃饭就这么定？", "Tối nay đi ăn đã chốt?", "今晚吃饭，就这么定。\n我去不了。",
                     "今晚要不要吃饭", "明晚能不能吃饭？", "今晚吃不吃饭", "今晚去不去吃饭"] {
            XCTAssertFalse(try XCTUnwrap(read(text).first, text).confirmed)
        }
        for title in ["微信（12）", "Chats", "Tin nhắn (99+)", "聊天记录", "Danh bạ"] {
            let invitation = try dinner(10, app: "vn.com.vng.zingalo", name: title)
            XCTAssertFalse(invitation.confirmed)
            XCTAssertNil(invitation.context)
            XCTAssertEqual(invitation.title, "吃饭")
        }
    }

    func testOptInTitleReminderNeedsUnambiguousFutureDateAndTime() throws {
        let now = date(7, 11)
        func due(_ text: String) -> Date? {
            XiaInvitation.manualDueDate(in: text, now: now, calendar: calendar)
        }
        XCTAssertEqual(due("今晚18点请小禾吃饭"), date(7, 18))
        XCTAssertEqual(due("明晚七点半见面"), date(8, 19, 30))
        XCTAssertEqual(due("12月8日 19:30 会议"), date(8, 19, 30))
        XCTAssertEqual(due("Tối mai đi ăn ở Quán Sen lúc 7 giờ rưỡi"), date(8, 19, 30))
        for text in ["今晚吃饭", "18点吃饭", "明天六点吃饭", "明晚12点吃饭", "今天上午十点开会",
                     "明早18:00开会", "12月32日19:00开会", "明天18:75开会", "今晚18点或19点吃饭",
                     "今晚6到7点见面", "明晚7点左右吃饭", "Tối nay tầm 7 giờ đi ăn", "今晚18点吃饭取消了"] {
            XCTAssertNil(due(text), text)
        }
        let approximate = try XCTUnwrap(read("今晚7点左右吃饭，就这么定。", notification: true).first)
        XCTAssertFalse(approximate.confirmed)
        XCTAssertNil(approximate.dueAt)
        XCTAssertNil(approximate.context?.hour)
    }

    func testVietnameseFullDateAndPreviewDoesNotMakeACommitment() throws {
        let message = "8 tháng 12 lúc 19h30 tại Quán Sen ăn tối, đã chốt."
        let fullText = try XCTUnwrap(read(message, notification: true).first)
        XCTAssertTrue(fullText.confirmed)
        XCTAssertEqual(fullText.dueAt, date(8, 19, 30))
        let preview = try XCTUnwrap(read(message, notification: true, preview: true).first)
        XCTAssertFalse(preview.confirmed)
    }

    func testDoesNotGuessDateOnAnOldVisibleThreadOrCombineSeparateMessages() throws {
        let result = try XCTUnwrap(read("明晚七点在青屿酒家吃饭，就这么定。").first)
        XCTAssertTrue(result.confirmed)
        XCTAssertNil(result.dueAt)
        XCTAssertTrue(result.scheduleDateUnverified)
        let noPlace = try XCTUnwrap(read("12月8日晚上7点一起吃饭吧").first)
        XCTAssertFalse(noPlace.confirmed)
        XCTAssertNil(noPlace.place)
        XCTAssertEqual(noPlace.dueAt, date(8, 19))
        let oldPlace = try XCTUnwrap(read("12月8日晚上7点在老地方吃饭。").first)
        XCTAssertNil(oldPlace.place)
        XCTAssertTrue(read("一起吃饭吧\n12月8日晚上7点在青屿酒家").isEmpty)
        XCTAssertTrue(read("12月8日下午3点或者晚上7点在青屿酒家吃饭。").isEmpty)
        XCTAssertTrue(read("12月8日晚上7点在青屿酒家吃饭，取消了。").isEmpty)
    }

    @MainActor
    func testConfirmedAndTentativeSourcesDeduplicateAndKeepExistingTodos() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("today.json")
        let old = try XiaTodayStore(fileURL: file).add(title: "现有待办")
        let store = XiaTodayStore(fileURL: file)
        let time = date(7, 11)
        let tentative = try XCTUnwrap(read("12月8日晚上7点在青屿酒家吃饭可以吗？", notification: true).first)
        let confirmed = try XCTUnwrap(read("12月8日晚上7点在青屿酒家吃饭，就这么定。", id: 2).first)
        let unanchored = try XCTUnwrap(read("明晚七点在青屿酒家吃饭。", id: 3).first)
        XCTAssertEqual(tentative.id, confirmed.id)
        XCTAssertFalse(try store.importInvitations([tentative], at: time))
        XCTAssertEqual(store.invitations.count, 1)
        XCTAssertTrue(store.pendingReminders(at: time).isEmpty)
        XCTAssertTrue(try store.importInvitations([tentative, confirmed, unanchored], at: time))
        XCTAssertTrue(store.invitations.isEmpty)
        XCTAssertEqual(store.items.count, 2)
        XCTAssertEqual(store.items.last?.invitationPlace, "青屿酒家")
        XCTAssertEqual(store.pendingReminders(at: time).map(\.at), [date(8, 19)])

        let reopened = XiaTodayStore(fileURL: file)
        XCTAssertEqual(reopened.items.first?.id, old.id)
        XCTAssertFalse(try reopened.importInvitations([confirmed, unanchored], at: time))
        XCTAssertEqual(reopened.items.count, 2)
        XCTAssertTrue(reopened.invitations.isEmpty)
    }

    @MainActor
    func testManualConfirmationAndDismissalPersist() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("today.json")
        let store = XiaTodayStore(fileURL: file)
        let time = date(7, 11)
        let first = try XCTUnwrap(read("12月8日晚上7点在海港酒家吃饭可以吗？").first)
        let second = try XCTUnwrap(read("12月8日晚上8点在松林酒家吃饭可以吗？").first)
        _ = try store.importInvitations([first, second], at: time)
        try store.dismissInvitation(id: first.id)
        try store.confirmInvitation(id: second.id, title: "和小禾吃饭", dueAt: second.dueAt, at: time)

        let reopened = XiaTodayStore(fileURL: file)
        _ = try reopened.importInvitations([first, second], at: time)
        XCTAssertTrue(reopened.invitations.isEmpty)
        XCTAssertEqual(reopened.items.map(\.title), ["和小禾吃饭"])
        XCTAssertEqual(reopened.items.first?.invitationPlace, "松林酒家")
    }

    @MainActor
    func testPersistedZaloPageIndexesInvitationAndSharesSourceWithSavedTodo() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let history = HistoryStore(folder: directory.appendingPathComponent("History", isDirectory: true))
        defer {
            history.close()
            try? FileManager.default.removeItem(at: directory)
        }

        let app = "vn.com.vng.zingalo"
        let at = date(7, 10)
        let now = date(7, 11)
        let expectedTime = try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 19)))
        let message = "2026年12月8日晚上7点在青屿酒家吃饭，就这么定。"
        history.add(at: at, app: app, title: "测试联系人", text: message)
        let entries = await history.entries(from: at.addingTimeInterval(-1), to: now)
        let raw = try XCTUnwrap(entries.first)
        XCTAssertEqual(raw.text, message)
        XCTAssertEqual(raw.source, "screen")

        let index = await history.indexedHistory(from: at.addingTimeInterval(-1), to: now, before: .max,
                                                 apps: [app], query: "青屿酒家", limit: 10)
        let summary = try XCTUnwrap(index.first)
        XCTAssertEqual(summary.id, raw.id)
        XCTAssertEqual(summary.source, raw.source)
        XCTAssertEqual(summary.at, raw.at)
        XCTAssertEqual(summary.facts.topics, ["吃饭"])
        let fields = Dictionary(summary.facts.fields.map { ($0.kind, $0.value) }, uniquingKeysWith: { first, _ in first })
        XCTAssertEqual(summary.facts.fields.count, 4)
        XCTAssertEqual(fields["appointment_type"], "吃饭")
        XCTAssertEqual(fields["appointment_place"], "青屿酒家")
        XCTAssertEqual(fields["appointment_due_at"], expectedTime.ISO8601Format())
        XCTAssertTrue(fields["appointment_time"]?.contains("晚上") == true)
        let factsJSON = String(decoding: try JSONEncoder().encode(summary.facts), as: UTF8.self)
        XCTAssertFalse(factsJSON.contains("测试联系人"))
        XCTAssertFalse(factsJSON.contains("就这么定"))

        let disallowed = await history.invitationEntries(since: at.addingTimeInterval(-1), notificationApps: [], screenApps: [])
        XCTAssertTrue(disallowed.isEmpty)
        let selected = await history.invitationEntries(since: at.addingTimeInterval(-1), notificationApps: [], screenApps: [app])
        let invitations = selected.flatMap { XiaInvitation.read($0, now: now) }
        let fileURL = directory.appendingPathComponent("today.json")
        let store = XiaTodayStore(fileURL: fileURL)
        XCTAssertTrue(try store.importInvitations(invitations, at: now))
        let reopened = XiaTodayStore(fileURL: fileURL)
        let todo = try XCTUnwrap(reopened.items.first)
        XCTAssertEqual(todo.evidence, .history(entryID: summary.id, appBundleID: app, at: at))
        let link = await history.latestChatEvidence(for: app, source: "screen", at: at)
        XCTAssertEqual(link, todo.evidence)
        let originals = await history.xiaOriginals(ids: [summary.id], apps: [app])
        XCTAssertEqual(originals.filter { link?.matches($0) == true }.map(\.text), [message])
        XCTAssertEqual(todo.dueAt, expectedTime)
        XCTAssertEqual(todo.invitationPlace, fields["appointment_place"])
        XCTAssertFalse(try reopened.importInvitations(invitations, at: now))
        XCTAssertEqual(reopened.items.count, 1)
        await history.delete(app: app)
        let afterDeletion = await history.xiaOriginals(ids: [summary.id], apps: [app])
        XCTAssertTrue(afterDeletion.isEmpty)
        XCTAssertEqual(reopened.items.first?.id, todo.id)
    }

    func testSummaryKeepsUnanchoredRelativeTimeLiteral() throws {
        let title = "测试联系人"
        let text = "Tối mai 7 giờ ở Quán Sen ăn tối nhé?"
        let sources = [
            (false, false, nil as Date?),
            (true, false, nil as Date?),
            (true, true, date(8, 19))
        ]
        for (notification, reliable, expectedDate) in sources {
            let invitations = XiaInvitation.summaries(title: title, text: text, observedAt: date(7, 10),
                                                       fromNotification: notification, reliableRelativeDate: reliable,
                                                       calendar: calendar)
            let summary = try XCTUnwrap(invitations.first)
            XCTAssertEqual(summary.place, "Quán Sen")
            XCTAssertEqual(summary.dueAt, expectedDate)
            let fields = XiaHistoryFacts.extract([title, text], invitations: invitations).fields
            XCTAssertEqual(fields.first(where: { $0.kind == "appointment_time" })?.value, "Tối mai 7 giờ")
            XCTAssertEqual(fields.first(where: { $0.kind == "appointment_due_at" })?.value, expectedDate?.ISO8601Format())
        }
    }

    func testNaturalEveningWithoutVenuePreservesConfidenceAndSourceDate() throws {
        let screen = try XCTUnwrap(read("今晚吃饭，就这么定。").first)
        XCTAssertEqual(screen.timeText, "今晚")
        XCTAssertTrue(screen.confirmed)
        XCTAssertNil(screen.place)
        XCTAssertNil(screen.address)
        XCTAssertNil(screen.scheduleDay)
        XCTAssertNil(screen.dueAt)
        XCTAssertTrue(screen.scheduleDateUnverified)

        let anchored = try XCTUnwrap(read("Tối nay ăn tối, đã chốt.", notification: true).first)
        XCTAssertEqual(anchored.timeText, "Tối nay")
        XCTAssertTrue(anchored.confirmed)
        XCTAssertNil(anchored.place)
        XCTAssertEqual(anchored.scheduleDay, calendar.startOfDay(for: date(7, 10)))
        XCTAssertNil(anchored.dueAt)
        XCTAssertFalse(anchored.scheduleDateUnverified)

        let proposal = try XCTUnwrap(read("Tối nay ăn tối nhé?", notification: true).first)
        XCTAssertFalse(proposal.confirmed)
        XCTAssertNil(proposal.place)
        XCTAssertNil(proposal.dueAt)
    }

    @MainActor
    func testReviewedAmbiguousDinnerDoesNotReturnOnReplay() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("today.json")
        let store = XiaTodayStore(fileURL: url)
        let now = date(7, 11)
        let first = try XCTUnwrap(read("12月7日18:00在青屿酒家吃饭，就这么定。", id: 1).first)
        let second = try XCTUnwrap(read("12月7日20:00在青屿酒家吃饭，就这么定。", id: 2).first)
        let vague = try XCTUnwrap(read("今晚一起吃饭好吗？", id: 3).first)
        XCTAssertTrue(try store.importInvitations([first, second, vague], at: now))
        XCTAssertEqual(store.items.count, 2)
        XCTAssertEqual(store.invitations.map(\.id), [vague.id])
        _ = try store.importInvitations([vague, first, second], at: now)
        try store.confirmInvitation(id: vague.id, title: "另外约的晚饭", dueAt: nil, at: now)
        let reopened = XiaTodayStore(fileURL: url)
        _ = try reopened.importInvitations([first, vague, second], at: now)
        XCTAssertEqual(reopened.items.count, 3)
        XCTAssertEqual(reopened.items.last?.title, "另外约的晚饭")
        XCTAssertNil(reopened.items.last?.dueAt)
        XCTAssertTrue(reopened.invitations.isEmpty)
        XCTAssertThrowsError(try reopened.confirmInvitation(id: vague.id, title: "重复", dueAt: nil, at: now))
    }

    @MainActor
    func testFuzzyInvitationBecomesOneEditedTodoAndLaterExactTime() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("today.json")
        let store = XiaTodayStore(fileURL: url)
        let now = date(7, 11)
        let early = try XCTUnwrap(read("今晚吃饭，就这么定。").first)
        XCTAssertTrue(try store.importInvitations([early], at: now))
        let first = try XCTUnwrap(store.items.first)
        XCTAssertEqual(first.scheduleText, "今晚")
        XCTAssertTrue(first.scheduleDateUnverified)
        XCTAssertEqual(first.invitationStatus, .confirmed)
        XCTAssertNil(first.dueAt)
        XCTAssertTrue(store.pendingReminders(at: now).isEmpty)
        try store.updateItem(id: first.id, title: "吃饭和谈报价", dueAt: nil, scheduleDay: nil,
                             scheduleText: first.scheduleText, invitationPlace: "我选的餐厅",
                             address: nil, coordinates: nil, note: "带合同", placeID: nil)

        let refined = try XCTUnwrap(read("12月7日18:00在青屿酒家吃饭，就这么定。", id: 2).first)
        XCTAssertTrue(try store.importInvitations([early, refined], at: now))
        let reopened = XiaTodayStore(fileURL: url)
        let item = try XCTUnwrap(reopened.items.first)
        XCTAssertEqual(item.id, first.id)
        XCTAssertEqual(item.evidence, early.evidence)
        XCTAssertEqual(item.title, "吃饭和谈报价")
        XCTAssertEqual(item.note, "带合同")
        XCTAssertEqual(item.invitationPlace, "我选的餐厅")
        XCTAssertEqual(item.dueAt, date(7, 18))
        XCTAssertFalse(item.scheduleDateUnverified)
        XCTAssertEqual(reopened.items.count, 1)
        XCTAssertEqual(reopened.pendingReminders(at: now).first?.at, date(7, 18))
        XCTAssertFalse(try reopened.importInvitations([early, refined], at: now))
    }

    @MainActor
    func testAcceptsTentativeWithoutInventingDateOrTimer() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = XiaTodayStore(fileURL: directory.appendingPathComponent("today.json"))
        let now = date(7, 11)
        let proposal = try XCTUnwrap(read("今晚一起吃饭好吗？").first)
        XCTAssertFalse(proposal.confirmed)
        XCTAssertFalse(try store.importInvitations([proposal], at: now))
        XCTAssertTrue(store.items.isEmpty)
        XCTAssertEqual(store.invitations.count, 1)
        try store.confirmInvitation(id: proposal.id, title: proposal.title, dueAt: nil, at: now)
        XCTAssertTrue(store.invitations.isEmpty)
        let item = try XCTUnwrap(store.items.first)
        XCTAssertEqual(item.scheduleText, "今晚")
        XCTAssertTrue(item.scheduleDateUnverified)
        XCTAssertNil(item.dueAt)
        XCTAssertTrue(store.pendingReminders(at: now).isEmpty)

        let manual = XiaInvitation.manualSchedule(in: "今晚和小禾吃饭", now: now, calendar: calendar)
        XCTAssertEqual(manual.day, calendar.startOfDay(for: now))
        XCTAssertEqual(manual.text, "今晚")
        let legacyTyped = try store.add(title: "今晚手动待办")
        XCTAssertEqual(legacyTyped.scheduleText, "今晚")
        XCTAssertNil(legacyTyped.dueAt)
        let optedOut = try store.add(title: "今晚手动待办", details: XiaTodayDetails())
        XCTAssertNil(optedOut.scheduleText)
        XCTAssertNil(optedOut.scheduleDay)
    }


    @MainActor
    func testCannotMergeSeparateChatDateAndKeepsRemoteRequestIdempotentAfterEdits() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = XiaTodayStore(fileURL: directory.appendingPathComponent("today.json"))
        let now = date(7, 11)
        let tonight = try XCTUnwrap(read("今晚吃饭，就这么定。").first)
        let tomorrow = try XCTUnwrap(read("12月8日18:00在青屿酒家吃饭，就这么定。", id: 2).first)
        XCTAssertTrue(try store.importInvitations([tonight, tomorrow], at: now))
        XCTAssertEqual(store.items.count, 2)

        let created = try store.add(title: "远程待办", requestID: "agent-example")
        try store.updateItem(id: created.id, title: "手动更新", dueAt: date(8, 19), scheduleDay: nil,
                             scheduleText: nil, invitationPlace: "餐厅", address: "一号路", coordinates: nil,
                             note: "记得出发", placeID: nil)
        let retry = try store.add(title: "远程待办", requestID: "agent-example")
        XCTAssertEqual(retry.id, created.id)
        XCTAssertEqual(retry.note, "记得出发")
        XCTAssertEqual(retry.dueAt, date(8, 19))
        XCTAssertThrowsError(try store.add(title: "另一件事", requestID: "agent-example"))
    }


    @MainActor
    func testExactClockFollowupDoesNotAnchorOldScreenRelativeDate() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = XiaTodayStore(fileURL: directory.appendingPathComponent("today.json"))
        let now = date(7, 11)
        let early = try XCTUnwrap(read("今晚吃饭，就这么定。").first)
        let clockOnly = try XCTUnwrap(read("18:00在青屿酒家吃饭，就这么定。", id: 2).first)
        XCTAssertTrue(try store.importInvitations([early], at: now))
        let id = try XCTUnwrap(store.items.first?.id)
        XCTAssertTrue(try store.importInvitations([early, clockOnly], at: now))
        let item = try XCTUnwrap(store.items.first)
        XCTAssertEqual(item.id, id)
        XCTAssertEqual(item.scheduleText, "今晚 18:00")
        XCTAssertEqual(item.invitationPlace, "青屿酒家")
        XCTAssertTrue(item.scheduleDateUnverified)
        XCTAssertNil(item.dueAt)
        XCTAssertTrue(store.pendingReminders(at: now).isEmpty)
        XCTAssertEqual(store.items.count, 1)
    }

}
