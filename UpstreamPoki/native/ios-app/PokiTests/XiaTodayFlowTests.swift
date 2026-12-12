import XCTest
@testable import Poki

final class XiaTodayFlowTests: XCTestCase {
    private var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(secondsFromGMT: 7 * 3_600)!
        return value
    }

    private func time(_ day: Int, _ hour: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
    }

    private func source(_ id: Int64, _ body: String, name: String = "测试联系人") -> HistoryEntry {
        HistoryEntry(id: id, at: time(12, 9).addingTimeInterval(Double(id)), app: "vn.com.vng.zingalo",
                     title: name, text: body)
    }

    func testSourceLinkRequiresTheSameIDAppTimeAndKind() {
        let input = source(2, "今晚一起吃饭")
        let record = XiaTodayEvidence.history(entryID: input.id, appBundleID: input.app, at: input.at)
        XCTAssertTrue(record.matches(input))
        XCTAssertFalse(record.matches(source(3, input.text)))
        XCTAssertFalse(XiaTodayEvidence.notification(entryID: input.id, appBundleID: input.app, at: input.at).matches(input))
        XCTAssertFalse(XiaTodayEvidence.history(entryID: input.id, appBundleID: "com.tencent.xin", at: input.at).matches(input))
        XCTAssertFalse(XiaTodayEvidence.history(entryID: input.id, appBundleID: input.app, at: time(13, 9)).matches(input))
    }

    @MainActor
    func testVagueScreenDinnerWithLaterClockAndVenueSurvivesReload() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("today.json")
        let store = XiaTodayStore(fileURL: url)
        let now = time(12, 10)
        let first = source(1, "今晚一起吃饭，就这么定。")
        let second = source(2, "18:00 在青屿酒家吃饭，已确认。")
        let invitations = [first, second].flatMap { XiaInvitation.read($0, now: now, calendar: calendar) }
        XCTAssertEqual(invitations.count, 2)
        XCTAssertTrue(try store.importInvitations(invitations, at: now))
        let reopened = XiaTodayStore(fileURL: url)
        let item = try XCTUnwrap(reopened.items.first)
        XCTAssertEqual(reopened.items.count, 1)
        XCTAssertTrue(item.evidence?.matches(first) == true)
        XCTAssertTrue(item.refinementEvidence?.matches(second) == true)
        XCTAssertEqual(item.invitationPlace, "青屿酒家")
        XCTAssertNil(item.dueAt)
        XCTAssertEqual(item.suggestedDay, time(12, 0))
        XCTAssertEqual(item.suggestedClock, time(12, 18))
        XCTAssertTrue(reopened.pendingReminders(at: now).isEmpty)
        XCTAssertThrowsError(try reopened.acceptSuggestedDay(id: item.id, expectedDay: time(12, 0), expectedClock: nil,
                                                            now: now, calendar: calendar))
        try reopened.acceptSuggestedDay(id: item.id, expectedDay: time(12, 0), expectedClock: time(12, 18),
                                        now: now, calendar: calendar)
        XCTAssertFalse(try reopened.importInvitations(invitations, at: now))
        XCTAssertEqual(reopened.pendingReminders(at: now).map(\.at), [time(12, 18)])
        XCTAssertEqual(reopened.items.first?.id, item.id)
        XCTAssertFalse(try String(contentsOf: url, encoding: .utf8).contains(second.text))
    }

    @MainActor
    func testAcceptingOnlyTheDayDoesNotSetATimerOrMoveOldScreensForward() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = XiaTodayStore(fileURL: folder.appendingPathComponent("today.json"))
        let now = time(12, 10)
        let invitations = XiaInvitation.read(source(1, "今晚吃饭，就这么定。"), now: now, calendar: calendar)
        try store.importInvitations(invitations, at: now)
        let item = try XCTUnwrap(store.items.first)
        XCTAssertThrowsError(try store.acceptSuggestedDay(id: item.id, expectedDay: time(12, 0), expectedClock: nil,
                                                         now: time(13, 9), calendar: calendar))
        try store.acceptSuggestedDay(id: item.id, expectedDay: time(12, 0), expectedClock: nil,
                                     now: now, calendar: calendar)
        XCTAssertEqual(store.items.first?.scheduleDay, time(12, 0))
        XCTAssertNil(store.items.first?.dueAt)
        XCTAssertTrue(store.pendingReminders(at: now).isEmpty)
        let precise = XiaInvitation.read(source(2, "18:00 吃饭，就这么定。"), now: now, calendar: calendar)
        try store.importInvitations(precise, at: now)
        XCTAssertEqual(store.items.count, 1)
        XCTAssertEqual(store.items.first?.dueAt, time(12, 18))
    }

    @MainActor
    func testReminderCanResumeOnlyBeforeItsDeadline() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = XiaTodayStore(fileURL: folder.appendingPathComponent("today.json"))
        let item = try store.add(title: "返程", dueAt: time(12, 14))
        try store.stopReminding(id: item.id)
        XCTAssertTrue(store.pendingReminders(at: time(12, 10)).isEmpty)
        XCTAssertThrowsError(try store.resumeReminding(id: item.id, now: time(13, 10)))
        try store.resumeReminding(id: item.id, now: time(12, 10))
        XCTAssertEqual(store.pendingReminders(at: time(12, 10)).map(\.itemID), [item.id])
        try store.complete(id: item.id)
        XCTAssertThrowsError(try store.resumeReminding(id: item.id, now: time(12, 10)))
        XCTAssertTrue(store.pendingReminders(at: time(12, 10)).isEmpty)
    }

    func testOnlyLocalTaskNoticeIdentifiersRouteToTaskDetails() {
        let id = UUID()
        XCTAssertEqual(XiaTodayLifecycle.reminderItemID("xia.today.reminder." + id.uuidString), id)
        XCTAssertNil(XiaTodayLifecycle.reminderItemID("xia.travel.arrival." + id.uuidString))
        XCTAssertNil(XiaTodayLifecycle.reminderItemID("xia.today.reminder."))
        XCTAssertNil(XiaTodayLifecycle.reminderItemID("approval-xia.today.reminder." + id.uuidString))
    }

    func testExactTimeInManualTitleIsNotRepeated() {
        XCTAssertEqual(XiaTodayPresentation.headline("今晚18点，请小禾吃饭", time: "今晚 18:00", recorded: "今晚 18点"),
                       "今晚 18:00 · 请小禾吃饭")
        XCTAssertEqual(XiaTodayPresentation.headline("提醒我今晚18点吃饭", time: "今晚 18:00", recorded: "今晚 18点"),
                       "今晚 18:00 · 提醒我今晚18点吃饭")
    }
}
