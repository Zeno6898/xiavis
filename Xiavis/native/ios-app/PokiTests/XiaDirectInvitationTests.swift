import XCTest
@testable import Poki

final class XiaDirectInvitationTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 7 * 3_600)!
        return calendar
    }

    private func date(_ day: Int, _ hour: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
    }

    private func read(_ text: String, id: Int64 = 1, title: String = "小禾",
                      app: String = "vn.com.vng.zingalo", notification: Bool = false,
                      preview: Bool = false) -> [XiaInvitation] {
        let metadata = notification
            ? XiaNotificationMetadata(subtitle: nil, sender: title, conversation: nil,
                                      timeBasis: .systemReported, preview: preview)
            : nil
        let entry = HistoryEntry(id: id, at: date(7, 10), app: app, title: title, text: text,
                                 source: notification ? "notification" : "screen", notification: metadata)
        return XiaInvitation.read(entry, now: date(7, 11), calendar: calendar)
    }

    func testNamedDirectInviteUsesWordsOnScreenWithoutInventingTimeOrHost() throws {
        let simple = try XCTUnwrap(read("今晚我请你吃饭。").first)
        XCTAssertTrue(simple.confirmed)
        XCTAssertEqual(simple.title, "和小禾吃饭")
        XCTAssertEqual(simple.timeText, "今晚")
        XCTAssertNil(simple.place)
        XCTAssertTrue(simple.scheduleDateUnverified)
        XCTAssertNil(simple.dueAt)

        let venue = try XCTUnwrap(read("明天晚上在青屿酒家请你吃饭", app: "com.tencent.xin").first)
        XCTAssertTrue(venue.confirmed)
        XCTAssertEqual(venue.place, "青屿酒家")
        XCTAssertEqual(venue.context?.period, .evening)
        XCTAssertEqual(venue.context?.dayHint, date(8, 0))
        XCTAssertNil(venue.scheduleDay)
        XCTAssertNil(venue.dueAt)
    }

    func testVietnameseRequiresADirectOfferAndKeepsTheVenue() throws {
        for text in ["Tối nay tôi mời bạn ăn cơm.", "Tối mai mình mời anh đi ăn.", "Tối mai tôi mời em ăn tối."] {
            let invite = try XCTUnwrap(read(text.decomposedStringWithCanonicalMapping).first)
            XCTAssertTrue(invite.confirmed, text)
            XCTAssertTrue(invite.scheduleDateUnverified, text)
            XCTAssertNil(invite.dueAt, text)
        }
        let venue = try XCTUnwrap(read("Tối nay lúc 19h tôi mời bạn ăn tối tại Nhà hàng Sen.").first)
        XCTAssertTrue(venue.confirmed)
        XCTAssertEqual(venue.place, "Nhà hàng Sen")
        XCTAssertEqual(venue.context?.hour, 19)
        XCTAssertNil(venue.dueAt)
    }

    func testProposalsQuotedMessagesAndDeclinesDoNotBecomeConfirmed() {
        for text in [
            "今晚我请你吃饭吗？", "今晚我请你吃饭吧", "今晚我不请你吃饭", "今晚一起吃饭",
            "他说今晚我请你吃饭", "如果你有时间，今晚我请你吃饭", "明天晚上在青屿酒家吃饭",
            "今晚7点左右我请你吃饭", "今晚12点我请你吃饭", "今晚我请你吃饭\n没空",
            "今晚我请你吃饭\n改天再约", "转发\n今晚我请你吃饭", "明天晚上在青屿酒家请你吃饭\n取消了。",
            "Tối nay tôi mời bạn ăn cơm nhé?", "Tối nay tôi mời bạn ăn cơm nếu bạn rảnh.",
            "Tối mai mình mời anh đi ăn ở Quán Sen nhé.", "Tối nay tôi mời bạn ăn cơm.\nTôi bận.",
            "Anh ấy nói tối nay tôi mời bạn đi ăn.", "Tối nay đi ăn nhé?"
        ] {
            XCTAssertFalse(read(text).contains(where: \.confirmed), text)
        }
    }

    func testNotificationPreviewUnknownChatAndOtherAppsCannotUseTheNewRule() {
        let line = "今晚我请你吃饭"
        XCTAssertFalse(read(line, title: "Zalo").contains(where: \.confirmed))
        XCTAssertFalse(read(line, title: "工作群(18)").contains(where: \.confirmed))
        XCTAssertFalse(read(line, title: "Nhóm dự án").contains(where: \.confirmed))
        XCTAssertFalse(read(line, app: "com.example.notes").contains(where: \.confirmed))
        XCTAssertFalse(read("12月7日18:00在青屿酒家请你吃饭").contains(where: \.confirmed))
        XCTAssertFalse(read("今晚18点在青屿酒家请你吃饭", notification: true).contains(where: \.confirmed))
        XCTAssertFalse(read(line, notification: true, preview: true).contains(where: \.confirmed))
        XCTAssertFalse(read(line, notification: true).contains(where: \.confirmed))
    }

    @MainActor
    func testTentativeNotificationCannotLendTheScreenADateForAnAlarm() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = XiaTodayStore(fileURL: directory.appendingPathComponent("today.json"))
        let question = try XCTUnwrap(read("今晚18点在青屿酒家吃饭可以吗？", notification: true).first)
        let actual = try XCTUnwrap(read("今晚18点在青屿酒家请你吃饭", id: 2).first)
        XCTAssertNotNil(question.scheduleDay)
        XCTAssertFalse(question.confirmed)
        XCTAssertTrue(actual.confirmed)
        for _ in 0..<2 {
            try store.importInvitations([question, actual], at: date(7, 11))
            XCTAssertEqual(store.items.count, 1)
            XCTAssertNil(store.items.first?.scheduleDay)
            XCTAssertNil(store.items.first?.dueAt)
            XCTAssertTrue(store.pendingReminders(at: date(7, 11)).isEmpty)
        }
    }

    @MainActor
    func testFollowUpRefinesOneTodoAndOnlyExplicitConfirmationPermitsAnAlert() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("today.json")
        let store = XiaTodayStore(fileURL: file)
        let now = date(7, 11)
        let early = try XCTUnwrap(read("今晚我请你吃饭").first)
        let later = try XCTUnwrap(read("今晚18点在青屿酒家请你吃饭", id: 2).first)
        XCTAssertTrue(try store.importInvitations([early], at: now))
        let id = try XCTUnwrap(store.items.first?.id)
        XCTAssertTrue(store.invitations.isEmpty)
        XCTAssertTrue(try store.importInvitations([early, later], at: now))
        XCTAssertEqual(store.items.map(\.id), [id])
        XCTAssertEqual(store.items.first?.invitationPlace, "青屿酒家")
        XCTAssertEqual(store.items.first?.suggestedClock, date(7, 18))
        XCTAssertTrue(store.pendingReminders(at: now).isEmpty)
        let reopened = XiaTodayStore(fileURL: file)
        XCTAssertFalse(try reopened.importInvitations([early, later], at: now))
        XCTAssertEqual(reopened.items.map(\.id), [id])
        XCTAssertEqual(reopened.items.first?.suggestedClock, date(7, 18))
        XCTAssertTrue(reopened.pendingReminders(at: now).isEmpty)

        let anchored = try XCTUnwrap(read("12月7日18:00在青屿酒家吃饭，已确认。", id: 3).first)
        XCTAssertTrue(try reopened.importInvitations([anchored], at: now))
        XCTAssertEqual(reopened.items.map(\.id), [id])
        XCTAssertEqual(reopened.pendingReminders(at: now).map(\.at), [date(7, 18)])
    }
}
