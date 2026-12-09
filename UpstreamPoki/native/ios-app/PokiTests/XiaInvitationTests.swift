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
        XCTAssertEqual(todo.dueAt, expectedTime)
        XCTAssertEqual(todo.invitationPlace, fields["appointment_place"])
        XCTAssertFalse(try reopened.importInvitations(invitations, at: now))
        XCTAssertEqual(reopened.items.count, 1)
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
