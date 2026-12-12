import XCTest
@testable import Poki

final class XiaWorkSignalsTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 7 * 3600)!
        return calendar
    }

    private func at(_ day: Int, _ hour: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
    }

    private func read(_ body: String, id: Int64 = 1, contact: String = "小禾", app: String = "vn.com.vng.zingalo",
                      notice: Bool = false, system: Bool = true, preview: Bool = false, by: String? = nil) -> [XiaFollowSignal] {
        let metadata = notice ? XiaNotificationMetadata(subtitle: nil, sender: contact, conversation: nil,
                                                        timeBasis: system ? .systemReported : .receivedOnDevice,
                                                        preview: preview) : nil
        let entry = HistoryEntry(id: id, at: at(12, 9).addingTimeInterval(Double(id)), app: app,
                                 title: contact, text: body, by: by, source: notice ? "notification" : "screen",
                                 notification: metadata)
        return XiaWorkSignals.read(entry, now: at(12, 10), calendar: calendar)
    }

    func testOwnCommitmentsPreferActualPlaceAndKeepOnlyTheStructuredAction() throws {
        let quote = try XCTUnwrap(read("我：回办公室把星澜项目报价发给你").first)
        XCTAssertEqual(quote.title, "给小禾发星澜项目报价")
        XCTAssertEqual(quote.kind, .commitment)
        XCTAssertEqual(quote.stage, .action)
        XCTAssertEqual(quote.place, "办公室")
        XCTAssertNil(quote.dueAt)
        let drawings = try XCTUnwrap(read("我：到工地后核对图纸。", app: "com.tencent.xin").first)
        XCTAssertEqual(drawings.title, "核对图纸")
        XCTAssertEqual(drawings.place, "工地")
        XCTAssertEqual(drawings.evidence.record.kind, "screen")
        XCTAssertNotEqual(quote.key, drawings.key)
    }

    func testDirectionlessScreenIsNotTheOwnersPromiseOrAnAbsoluteDate() throws {
        let signal = try XCTUnwrap(read("明天下午我发报价给你").first)
        XCTAssertEqual(signal.kind, .other)
        XCTAssertEqual(signal.stage, .review)
        XCTAssertEqual(signal.title, "与小禾核对报价发送安排")
        XCTAssertEqual(signal.timeText, "明天 下午")
        XCTAssertNil(signal.day)
        XCTAssertNil(signal.dueAt)
        let fromMe = try XCTUnwrap(read("我：明天 15:00 发报价给你").first)
        XCTAssertEqual(fromMe.kind, .commitment)
        XCTAssertNil(fromMe.day)
        XCTAssertNil(fromMe.dueAt)
        XCTAssertEqual(fromMe.timeText, "明天 15:00")
        let unknown = try XCTUnwrap(read("明天发报价", notice: true).first)
        XCTAssertEqual(unknown.stage, .review)
    }

    func testMatchingUsesConversationProjectDirectionAndObjectNotScreenOrClock() throws {
        let own = try XCTUnwrap(read("我：回办公室把星澜项目报价发给你").first)
        let request = try XCTUnwrap(read("请在明天 15:00 前发星澜项目报价给我", id: 2, notice: true).first)
        XCTAssertEqual(request.kind, .request)
        XCTAssertEqual(request.dueAt, at(13, 15))
        let changed = try XCTUnwrap(read("星澜项目报价截止时间改到明天 17:00", id: 3, notice: true).first)
        XCTAssertEqual(changed.stage, .changed)
        XCTAssertEqual(changed.dueAt, at(13, 17))
        let finished = try XCTUnwrap(read("我：星澜项目报价已发给你", id: 4).first)
        XCTAssertEqual(finished.stage, .finished)
        let stopped = try XCTUnwrap(read("不用再发星澜项目报价了", id: 5, notice: true).first)
        XCTAssertEqual(stopped.stage, .cancelled)
        let receipt = try XCTUnwrap(read("已收到你发的星澜项目报价", id: 6, notice: true).first)
        XCTAssertEqual(receipt.stage, .finished)
        for update in [request, changed, finished, stopped, receipt] { XCTAssertEqual(update.key, own.key) }
        for example in [
            read("我：星澜项目报价已发给你", contact: "An"),
            read("我：星澜项目报价已发给你", app: "com.tencent.xin"),
            read("我：星澜项目图纸已发给你"),
            read("我：河内项目报价已发给你"),
            read("星澜项目报价已发给你", notice: true)
        ] {
            XCTAssertNotEqual(try XCTUnwrap(example.first).key, own.key)
        }
        XCTAssertTrue(read("星澜项目报价已发给你").isEmpty)
        XCTAssertTrue(read("我：已经发了").isEmpty)
    }

    func testVietnameseWaitingAndCompletionPreserveConversationAndDoNotRing() throws {
        let first = try XCTUnwrap(read("Ngày mai tôi sẽ gửi báo giá cho bạn.".decomposedStringWithCanonicalMapping,
                                      contact: "An", notice: true).first)
        XCTAssertEqual(first.kind, .waiting)
        XCTAssertEqual(first.stage, .waiting)
        XCTAssertEqual(first.title, "等 An 发报价")
        XCTAssertEqual(first.day, at(13, 0))
        XCTAssertNil(first.dueAt)
        let sent = try XCTUnwrap(read("Tôi đã gửi báo giá cho bạn", id: 2, contact: "An", notice: true).first)
        XCTAssertEqual(sent.stage, .finished)
        XCTAssertEqual(first.key, sent.key)
        let other = try XCTUnwrap(read("Tôi đã gửi báo giá cho bạn", id: 3, contact: "Mình", notice: true).first)
        XCTAssertNotEqual(first.key, other.key)
        let request = try XCTUnwrap(read("Vui lòng gửi báo giá cho tôi trước 15h ngày mai.", contact: "An", notice: true).first)
        XCTAssertEqual(request.kind, .request)
        XCTAssertEqual(request.dueAt, at(13, 15))
        XCTAssertNotEqual(first.key, request.key)
    }

    func testCallsAndRepliesDistinguishWhoOwesTheResponse() throws {
        let callback = try XCTUnwrap(read("请明天给我回电话", notice: true).first)
        XCTAssertEqual(callback.kind, .request)
        XCTAssertEqual(callback.title, "回电小禾")
        let wait = try XCTUnwrap(read("我：明天请你给我发报价").first)
        XCTAssertEqual(wait.stage, .waiting)
        let reply = try XCTUnwrap(read("Tôi sẽ phản hồi vào ngày mai", contact: "An", notice: true).first)
        XCTAssertEqual(reply.title, "等 An 回复")
        XCTAssertEqual(reply.stage, .waiting)
        XCTAssertTrue(read("我：已回复").isEmpty)
    }

    func testReportedTimeIsRequiredForRelativeAlarmsAndChanges() throws {
        let signal = try XCTUnwrap(read("请在明天 15:00 前发报价给我", notice: true, system: false).first)
        XCTAssertNil(signal.day)
        XCTAssertNil(signal.dueAt)
        XCTAssertEqual(signal.timeText, "明天 15:00")
        let uncertain = try XCTUnwrap(read("星澜项目报价截止时间改到明天 17:00", notice: true, system: false).first)
        XCTAssertEqual(uncertain.stage, .review)
        XCTAssertNil(uncertain.dueAt)
        let named = try XCTUnwrap(read("我：12月15日 15:00 前发报价给你").first)
        XCTAssertEqual(named.dueAt, at(15, 15))
        XCTAssertTrue(read("我：12月10日 15:00 前发报价给你").isEmpty)
        let metadata = XiaNotificationMetadata(subtitle: nil, sender: "小禾", conversation: nil,
                                               timeBasis: .systemReported, preview: false)
        XCTAssertTrue(read("请在今天 08:00 前发报价给我", notice: true).isEmpty)
        let old = HistoryEntry(id: 9, at: at(12, 20), app: "com.tencent.xin", title: "小禾",
                               text: "请在明天 15:00 前发报价给我", by: nil, source: "notification", notification: metadata)
        let replay = XiaWorkSignals.read(old, now: at(13, 10), calendar: calendar).first
        XCTAssertEqual(replay?.dueAt, at(13, 15))
        XCTAssertTrue(XiaWorkSignals.read(old, now: at(13, 16), calendar: calendar).isEmpty)
    }

    func testFormalProjectDeadlineRequiresASpecificProjectAndCannotCrossForms() throws {
        let app = "example.project.bids"
        let first = try XCTUnwrap(read("项目名称：星澜项目\n投标截止时间：2026-12-16 17:00", app: app).first)
        XCTAssertEqual(first.kind, .deadline)
        XCTAssertEqual(first.title, "提交星澜项目投标文件")
        XCTAssertEqual(first.dueAt, at(16, 17))
        let changed = try XCTUnwrap(read("星澜项目截标时间改到2026-12-17 15:00", id: 2, app: app).first)
        let done = try XCTUnwrap(read("星澜项目投标文件已提交", id: 3, app: app).first)
        XCTAssertEqual(changed.stage, .changed)
        XCTAssertEqual(done.stage, .finished)
        XCTAssertEqual(first.key, changed.key)
        XCTAssertEqual(first.key, done.key)
        let quote = try XCTUnwrap(read("星澜项目报价截止时间：2026-12-16 17:00", app: app).first)
        let sent = try XCTUnwrap(read("星澜项目报价已发", app: app).first)
        XCTAssertNotEqual(first.key, quote.key)
        XCTAssertEqual(quote.key, sent.key)
        XCTAssertTrue(read("投标截止时间 2026-12-16 17:00", app: app).isEmpty)
        XCTAssertTrue(read("项目名称：星澜项目\n项目名称：河内项目\n投标截止时间 2026-12-16 17:00", app: app).isEmpty)
    }

    func testNoCredentialPreviewUnattributedStatusQuoteOrGroupInference() {
        for line in [
            "我：明天发报价给你吗？", "我：明天不发报价了", "我：如果明天发报价给你", "我：明天发报价或图纸给你",
            "我：明天发报价给你\n不用了", "我：明天发报价给你\n阿明：请发报价", "我：明天发报价给你\n验证码 102938",
            "我：发报价失败", "我：明天我发报价给你\n转发消息", "我：明天给你发报价和合同",
            "Tôi chưa gửi báo giá cho bạn", "我：明天我给我发报价", "我：发报价给客户",
            "我：报价已发给你\n我：明天给你发报价", "我：回办公室到工地核对图纸"
        ] {
            XCTAssertTrue(read(line).isEmpty, line)
        }
        for chat in ["Zalo", "微信", "项目群(15)", "Nhóm dự án", "工程群", ""] {
            XCTAssertTrue(read("我：明天给你发报价", contact: chat).isEmpty)
        }
        XCTAssertTrue(read("明天我发报价给你", notice: true, preview: true).isEmpty)
        XCTAssertTrue(read("我：明天发报价给你", by: "agent").isEmpty)
        XCTAssertTrue(read("我：明天发报价给你", notice: true).isEmpty)
    }

    func testRepeatedLinesAreNotNewActionsAndASeparateTimestampDoesNotAttach() throws {
        let line = "我：回办公室把星澜项目报价发给你"
        let first = read(line + "\n" + line + "\n明天 17:00")
        XCTAssertEqual(first.count, 1)
        let signal = try XCTUnwrap(first.first)
        let next = try XCTUnwrap(read(line, id: 2).first)
        XCTAssertNil(signal.day)
        XCTAssertNil(signal.dueAt)
        XCTAssertEqual(signal.key, next.key)
        XCTAssertEqual(signal.fingerprint, next.fingerprint)
        XCTAssertNotEqual(signal.evidence, next.evidence)
    }
}
