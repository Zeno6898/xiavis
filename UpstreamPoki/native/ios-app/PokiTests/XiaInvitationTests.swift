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
        XCTAssertEqual(result.title, "吃饭 · 小禾")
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
        XCTAssertFalse(result.confirmed)
        XCTAssertNil(result.dueAt)
        XCTAssertTrue(read("12月8日晚上7点一起吃饭吧").isEmpty)
        XCTAssertTrue(read("12月8日晚上7点在老地方吃饭。").isEmpty)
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
}
