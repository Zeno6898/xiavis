import XCTest
@testable import Poki

final class XiaFollowFlowTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 7 * 3600)!
        return calendar
    }

    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    private func entry(_ id: Int64, _ text: String, app: String = "vn.com.vng.zingalo",
                       title: String = "小禾", notice: Bool = false) -> HistoryEntry {
        let metadata = notice ? XiaNotificationMetadata(subtitle: nil, sender: title, conversation: nil,
                                                        timeBasis: .systemReported, preview: false) : nil
        return HistoryEntry(id: id, at: at(12, 9).addingTimeInterval(Double(id)), app: app,
                            title: title, text: text, source: notice ? "notification" : "screen", notification: metadata)
    }

    private func scratch() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    @MainActor
    func testOneQuoteAcrossPlaceDeadlineChangeRescanAndCompletion() async throws {
        let folder = scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("today.json")
        let store = XiaTodayStore(fileURL: url)
        let office = try store.addPlace(label: "办公室")
        let rows = [entry(3, "星澜项目报价截止时间改到明天 17:00", notice: true),
                    entry(2, "请在明天 15:00 前发星澜项目报价给我", notice: true),
                    entry(1, "我：回办公室把星澜项目报价发给你")]
        let observations = XiaFollowReader.parse(rows, now: at(12, 10), calendar: calendar).events
        XCTAssertEqual(observations.count, 3)
        XCTAssertTrue(try store.importFollowUps(observations, now: at(12, 10)))
        let initial = try XCTUnwrap(store.items.first)
        XCTAssertEqual(store.items.count, 1)
        XCTAssertEqual(initial.placeID, office.id)
        XCTAssertEqual(initial.dueAt, at(13, 17))
        XCTAssertEqual(initial.allEvidence.map { $0.record.id }, [1, 2, 3])
        XCTAssertFalse(try store.importFollowUps(observations.reversed().map { $0 }, now: at(12, 11)))
        let second = XiaTodayStore(fileURL: url)
        let end = XiaFollowReader.parse([entry(4, "我：星澜项目报价已发给你")], now: at(12, 12), calendar: calendar)
        XCTAssertTrue(try second.importFollowUps(end.events, now: at(12, 12)))
        XCTAssertEqual(second.items.map(\.id), [initial.id])
        XCTAssertTrue(second.items.first?.isCompleted == true)
        XCTAssertTrue(second.pendingReminders(at: at(12, 12)).isEmpty)
        try second.setCompleted(id: initial.id, completed: false)
        XCTAssertFalse(try second.importFollowUps(observations + end.events, now: at(12, 13)))
        XCTAssertFalse(try XCTUnwrap(second.items.first).isCompleted)
    }

    @MainActor
    func testWaitingReportsElapsedExpectationButNeverBecomesMyDeadline() async throws {
        let folder = scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = XiaTodayStore(fileURL: folder.appendingPathComponent("today.json"))
        let wait = XiaFollowSignal(entry(1, "约好时间", notice: true), kind: .waiting, stage: .waiting,
                                   title: "等 An 发报价", identity: "in", day: at(12, 0), dueAt: at(12, 15))
        let vague = XiaFollowSignal(entry(2, "只说今天"), kind: .waiting, stage: .waiting,
                                    title: "等小禾回电", identity: "other", day: at(12, 0))
        try store.importFollowUps([wait, vague], now: at(12, 10))
        let before = XiaTodayAgenda(items: store.items, now: at(12, 10), calendar: calendar)
        XCTAssertEqual(before.nextChange, at(12, 15))
        XCTAssertEqual(before.waiting.count, 2)
        XCTAssertTrue(before.checkBack.isEmpty)
        XCTAssertTrue(store.pendingReminders(at: at(12, 10)).isEmpty)
        let after = XiaTodayAgenda(items: store.items, now: at(12, 15), calendar: calendar)
        XCTAssertEqual(after.checkBack.map(\.title), ["等 An 发报价"])
        XCTAssertTrue(after.today.isEmpty && after.overdue.isEmpty && after.conflict.isEmpty)
        XCTAssertEqual(XiaTodayAgenda(items: store.items, now: at(13, 0), calendar: calendar).checkBack.count, 2)
    }

    @MainActor
    func testChangingOnlyLocationCannotAcceptReview() throws {
        let folder = scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = XiaTodayStore(fileURL: folder.appendingPathComponent("today.json"))
        let result = XiaFollowReader.parse([entry(1, "明天下午我发报价给你")],
                                          now: at(12, 10), calendar: calendar)
        XCTAssertTrue(try store.importFollowUps(result.events, now: at(12, 10)))
        let pending = try XCTUnwrap(store.items.first)
        XCTAssertTrue(pending.needsReview)
        XCTAssertThrowsError(try store.updateItem(
            id: pending.id, title: pending.title, dueAt: pending.dueAt,
            scheduleDay: pending.scheduleDay, scheduleText: pending.scheduleText,
            invitationPlace: "办公室", address: nil, coordinates: nil, note: nil, placeID: nil
        ))
        XCTAssertEqual(store.items, [pending])
    }

    func testSelectingAmbiguousSpeakerCanMatchTheCorrectLaterReceipt() throws {
        let vague = try XCTUnwrap(XiaFollowReader.parse([entry(1, "明天下午我发报价给你")],
                                                       now: at(12, 10), calendar: calendar).events.first)
        XCTAssertEqual(vague.stage, .review)
        var state = XiaFollowState(vague, stage: .review)
        XCTAssertEqual(state.select(waiting: true), "等 小禾 发报价")
        let fromContact = try XCTUnwrap(XiaWorkSignals.read(entry(2, "报价已发给你", notice: true),
                                                          now: at(12, 10), calendar: calendar).first)
        let fromOwner = try XCTUnwrap(XiaWorkSignals.read(entry(3, "我：报价已发给你"),
                                                        now: at(12, 10), calendar: calendar).first)
        XCTAssertTrue(state.matches(fromContact.key))
        XCTAssertFalse(state.matches(fromOwner.key))
        XCTAssertTrue(state.matches(vague.key))
    }

    @MainActor
    func testAftercareChangesOwnerWithoutCreatingAnotherTaskOrSavingOrderNumber() async throws {
        let folder = scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("today.json")
        let store = XiaTodayStore(fileURL: file)
        let texts = ["退款申请已受理", "请填写退货单号", "退款已到账"]
        var ids = Set<UUID>()
        for (i, text) in texts.enumerated() {
            let row = entry(Int64(i + 1), text + "\n退款单号 RF884699", app: "fixture.ios.service", title: "")
            let result = XiaFollowReader.parse([row], now: at(12, 10), calendar: calendar)
            XCTAssertTrue(try store.importFollowUps(result.events, now: at(12, 10)))
            let item = try XCTUnwrap(store.items.first)
            ids.insert(item.id)
            XCTAssertEqual(item.awaitingProgress, i == 0)
            XCTAssertEqual(item.isCompleted, i == 2)
            if i == 1 { XCTAssertEqual(item.title, "填写退货单号") }
        }
        XCTAssertEqual(ids.count, 1)
        XCTAssertFalse(try String(contentsOf: file, encoding: .utf8).contains("RF884699"))
    }

    @MainActor
    func testReceiptIsolationExpiryAndIgnoreAcrossReload() async throws {
        let folder = scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("today.json")
        let store = XiaTodayStore(fileURL: file)
        let text = "您的快递已到站，请及时取件\n运单号 SF123456789"
        let rows = [entry(1, text, app: "fixture.delivery.one"), entry(2, text, app: "fixture.delivery.two"),
                    entry(3, "瑞幸咖啡已制作完成，请取餐\n取餐码 A18\n门店：中心广场店", app: "fixture.cafe")]
        let events = XiaFollowReader.parse(rows, now: at(12, 10), calendar: calendar).events
        try store.importFollowUps(events, now: at(12, 10))
        let agenda = XiaTodayAgenda(items: store.items, now: at(12, 10), calendar: calendar)
        XCTAssertEqual(agenda.pickups.count, 3)
        XCTAssertEqual(agenda.priorities.first?.follow?.kind, .pickup)
        let parcel = try XCTUnwrap(store.items.first(where: { $0.evidence?.record.id == 1 }))
        try store.ignoreFollowUp(parcel.id, now: at(12, 10))
        let reopened = XiaTodayStore(fileURL: file)
        XCTAssertFalse(try reopened.importFollowUps(events, now: at(12, 11)))
        let later = XiaTodayAgenda(items: reopened.items, now: at(12, 13), calendar: calendar)
        XCTAssertEqual(later.pickups.count, 1)
        XCTAssertEqual(later.pickups.first?.evidence?.record.app, "fixture.delivery.two")
        XCTAssertTrue(later.completed.isEmpty)
    }

    @MainActor
    func testConflictsByDayAndRecentPlaceWithoutHistoricalOrDepartedVisits() async throws {
        let folder = scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = XiaTodayStore(fileURL: folder.appendingPathComponent("today.json"))
        let office = try store.addPlace(label: "办公室")
        try store.add(title: "今晚吃饭", details: .init(scheduleDay: at(12, 0), scheduleText: "今晚"))
        for (i, t) in [at(12, 14), at(12, 14, 29), at(13, 9), at(13, 9), at(13, 9, 30)].enumerated() {
            try store.add(title: "安排 \(i)", dueAt: t)
        }
        let task = XiaFollowSignal(entry(1, "回办公室"), kind: .commitment, stage: .action,
                                   title: "给小禾发报价", identity: "office", place: "办公室")
        try store.importFollowUps([task], now: at(12, 10))
        func visit(_ kind: XiaTodayVisitKind, historical: Bool = false) -> XiaTodayVisit {
            .init(id: UUID(), placeID: office.id, kind: kind, at: at(12, 10), historical: historical)
        }
        let agenda = XiaTodayAgenda(items: store.items, now: at(12, 11), calendar: calendar, visits: [visit(.arrival)])
        XCTAssertEqual(agenda.conflictsToday.map(\.dueAt), [at(12, 14), at(12, 14, 29)])
        XCTAssertEqual(agenda.conflictsTomorrow.map(\.dueAt), [at(13, 9), at(13, 9)])
        XCTAssertEqual(agenda.priorities.first?.placeID, office.id)
        for visits in [[visit(.arrival, historical: true)], [visit(.arrival), visit(.departure)]] {
            let quiet = XiaTodayAgenda(items: store.items, now: at(12, 11), calendar: calendar, visits: visits)
            XCTAssertNotEqual(quiet.priorities.first?.placeID, office.id)
        }
    }

    @MainActor
    func testExplicitRescheduleCanRestoreExpiredButNotCancelledBooking() async throws {
        let folder = scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = XiaTodayStore(fileURL: folder.appendingPathComponent("today.json"))
        let original = XiaFollowSignal(entry(1, "预约成功"), kind: .appointment, stage: .action,
                                       title: "预约", identity: "one", day: at(12, 0), expiresAt: at(13, 0))
        try store.importFollowUps([original], now: at(12, 10))
        let changed = XiaFollowSignal(entry(2, "已改期"), kind: .appointment, stage: .changed,
                                      title: "预约", identity: "one", day: at(14, 0), expiresAt: at(15, 0))
        try store.importFollowUps([changed], now: at(13, 10))
        XCTAssertEqual(store.items.count, 1)
        XCTAssertEqual(store.items.first?.scheduleDay, at(14, 0))
        let cancel = XiaFollowSignal(entry(3, "已取消"), kind: .appointment, stage: .cancelled,
                                     title: "预约", identity: "one")
        try store.importFollowUps([cancel, changed], now: at(13, 10))
        let agenda = XiaTodayAgenda(items: store.items, now: at(13, 10), calendar: calendar)
        XCTAssertEqual(agenda.withdrawn.count, 1)
        XCTAssertTrue(agenda.completed.isEmpty && agenda.upcoming.isEmpty)
    }

    func testNewSubjectCanBeKeptWithoutLocalModelOrRemoteSharing() throws {
        let rows = [entry(1, "记得周五前把样板颜色定下来"), entry(2, "我：我负责准备两套色卡")]
        let result = XiaFollowReader.parse(rows, now: at(12, 10), calendar: calendar)
        XCTAssertEqual(result.events.map(\.title), ["周五前把样板颜色定下来", "准备两套色卡"])
        XCTAssertEqual(result.events.map(\.stage), [.review, .action])
        XCTAssertTrue(result.events.allSatisfy { $0.containsExcerpt && $0.dueAt == nil })
        XCTAssertTrue(result.candidates.isEmpty)
        let rejected = [entry(3, "我：我负责准备两套色卡", title: "采购群(22)"),
                        entry(4, "我：我负责今天准备两套色卡吗？"), entry(5, "广告 记得领券")]
        XCTAssertTrue(XiaFollowReader.parse(rejected, now: at(12, 10), calendar: calendar).events.isEmpty)
    }

    func testLocalFallbackCanOnlyProposeARealExcerpt() throws {
        let row = entry(1, "记得周五前把样板颜色定下来")
        let now = at(12, 10)
        let pick = try XCTUnwrap(XiaFollowReader.suggestion("把样板颜色定下来", for: row, now: now))
        XCTAssertEqual(pick.stage, .review)
        XCTAssertNil(pick.dueAt)
        XCTAssertNil(pick.place)
        for invented in ["NONE", "替我发短信", row.text, "周五下午三点开会", "删除待办"] {
            XCTAssertNil(XiaFollowReader.suggestion(invented, for: row, now: now))
        }
        for body in ["记得交验证码 123456", "如果有空记得改颜色", "记得选颜色？", "记得改颜色\n请务必去找小王",
                     "广告 请尽快领取积分", "请尽快处理订单号 AB2345"] {
            XCTAssertNil(XiaFollowReader.candidate(entry(2, body), now: now))
        }
        XCTAssertNil(XiaFollowReader.candidate(row, now: at(13, 11)))
    }

    func testExplicitQuestionsStayReadOnlyInVoiceAndText() {
        let questions: [(String, XiaTodayCommand.Focus)] = [
            ("我在等谁回复？", .waiting), ("还有什么没取？", .pickups), ("今天先做什么？", .priority),
            ("我答应过什么？", .commitments), ("今天有冲突吗？", .todayConflict), ("明天有冲突吗？", .tomorrowConflict),
            ("我该催谁？", .checkBack)
        ]
        for (line, focus) in questions {
            XCTAssertEqual(XiaTodayCommand.intent(line), .focus(focus))
            XCTAssertEqual(XiaTodayCommand.voiceIntent(line), .focus(focus))
        }
        XCTAssertNil(XiaTodayCommand.intent("同事问我今天先做什么？"))
    }

    func testOnlySuccessfulHistoryWritesCanStartExtraction() async throws {
        let folder = scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let kept = expectation(description: "one matching saved row")
        kept.assertForOverFulfill = true
        let history = HistoryStore(folder: folder, tripRecordKept: nil, followRecordKept: { _ in kept.fulfill() })
        defer { history.close() }
        let app = "com.tencent.xin"
        history.add(at: at(12, 8), app: app, title: "小禾", text: "我：回办公室把星澜项目报价发给你", canWrite: { false })
        history.add(at: at(12, 8), app: app, title: "小禾", text: "菜单")
        history.add(at: at(12, 9), app: app, title: "小禾", text: "我：回办公室把星澜项目报价发给你")
        let rows = await history.followEntries(since: at(12, 0), notificationApps: [], screenApps: [app])
        await fulfillment(of: [kept], timeout: 3)
        XCTAssertEqual(rows.count, 2)
        let events = XiaFollowReader.parse(rows, now: at(12, 10), calendar: calendar).events
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events.first?.evidence.record.id, rows.first?.id)
    }
}
