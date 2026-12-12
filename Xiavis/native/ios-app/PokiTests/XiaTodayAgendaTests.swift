import SwiftUI
import UIKit
import XCTest
@testable import Poki

final class XiaTodayAgendaTests: XCTestCase {
    private var calendar: Calendar {
        var result = Calendar(identifier: .gregorian)
        result.timeZone = TimeZone(secondsFromGMT: 7 * 3600)!
        return result
    }

    private func at(_ day: Int, _ hour: Int = 0, _ minute: Int = 0, _ second: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute, second: second))!
    }

    @MainActor
    private func item(_ title: String, day: Date? = nil, due: Date? = nil, wording: String? = nil,
                      completed: Date? = nil) throws -> XiaTodayItem {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = XiaTodayStore(fileURL: folder.appendingPathComponent("today.json"))
        var item = try store.add(title: title, dueAt: due, details: XiaTodayDetails(scheduleDay: day, scheduleText: wording))
        item.completedAt = completed
        return item
    }

    @MainActor
    func testFeaturedIncludesDinnerDespiteTomorrowConflictButRespectsTodayConflict() throws {
        let dinner = try item("和小禾吃饭", day: at(12), wording: "今晚")
        let tomorrow = try item("见客户", due: at(13, 14))
        let meeting = try item("项目例会", due: at(13, 14, 10))
        let agenda = XiaTodayAgenda(items: [dinner, tomorrow, meeting], now: at(12, 9), calendar: calendar)
        XCTAssertEqual(agenda.featured?.id, dinner.id)
        XCTAssertEqual(agenda.conflictsTomorrow.count, 2)
        let today = try [item("出发", due: at(12, 10)), item("电话会议", due: at(12, 10, 5))]
        let busy = XiaTodayAgenda(items: [dinner] + today, now: at(12, 9), calendar: calendar)
        XCTAssertEqual(busy.conflictsToday.count, 2)
        XCTAssertNil(busy.featured)
    }

    @MainActor
    func testDecisionUndoNeverReplacesLaterEditsOrCompletion() throws {
        let original = try item("发星澜报价", due: at(12, 14))
        XCTAssertTrue(XiaTodayStore.unchangedDecision(original, since: original))
        var changed = original
        changed.title = "发星澜新版报价"
        XCTAssertFalse(XiaTodayStore.unchangedDecision(changed, since: original))
        changed = original
        changed.dueAt = at(12, 15)
        XCTAssertFalse(XiaTodayStore.unchangedDecision(changed, since: original))
        changed = original
        changed.completedAt = at(12, 11)
        XCTAssertFalse(XiaTodayStore.unchangedDecision(changed, since: original))
    }

    // These attachments use synthetic fixtures and the actual SwiftUI components.
    // Never take a screenshot of the owner's live Today screen here.
    @MainActor
    func testNativeAgendaCardsAtPhoneWidths() throws {
        for kind in [XiaStatusGlyph.Kind.waiting, .review] {
            XCTAssertNotNil(UIImage(systemName: kind.symbol), kind.symbol)
        }
        let quote = try item("给小禾发星澜项目报价")
        for width in [CGFloat(320), 390, 430] {
            for scheme in [ColorScheme.light, .dark] {
                let sample = VStack(spacing: 14) {
                    XiaNextCard(item: quote, reason: "刚到过相关地点", open: {}, finish: {})
                    XiaPendingLine(kind: .waiting, title: "等 An 发报价", detail: "今天 12:00 · Zalo · 09:01")
                        .padding(15).xiaSurface()
                    VStack(spacing: 0) {
                        XiaPendingLine(kind: .review, title: "确认样板颜色和交付时间", detail: "明天下午（待核对） · 微信 · 09:25")
                            .padding(15)
                        XiaReviewActions {
                            Button("加入待办") {}
                            Button("等对方") {}
                            Button("忽略") {}
                        }
                    }
                    .xiaSurface()
                }
                .padding(16).frame(width: width)
                .background(XiaStyle.canvas)
                .environment(\.colorScheme, scheme)
                .environment(\.dynamicTypeSize, width == 320 ? .xxLarge : .large)
                let renderer = ImageRenderer(content: sample)
                renderer.scale = 2
                let image = try XCTUnwrap(renderer.uiImage)
                XCTAssertEqual(image.size.width, width, accuracy: 1)
                XCTAssertGreaterThan(image.size.height, 200)
                let capture = XCTAttachment(image: image)
                capture.name = "xiavis-cards-\(Int(width))-\(scheme == .dark ? "dark" : "light")"
                capture.lifetime = .keepAlways
                add(capture)
            }
        }
    }

    @MainActor
    func testDatesDoNotBuryTodayOrInventAPreciseTimeForDinner() throws {
        let items = try [
            item("旧任务", day: at(11)),
            item("下周", day: at(18)),
            item("今晚吃饭", day: at(12), wording: "今晚"),
            item("下午开会", due: at(12, 15)),
            item("上午开会", due: at(12, 9)),
            item("明天", due: at(13)),
            item("已完成", due: at(11, 10), completed: at(12, 10)),
            item("待核对", wording: "今晚")
        ]
        let agenda = XiaTodayAgenda(items: items, now: at(12, 10), calendar: calendar)
        XCTAssertEqual(agenda.today.map(\.title), ["今晚吃饭", "下午开会", "待核对"])
        XCTAssertTrue(agenda.today.last?.scheduleDateUnverified == true)
        XCTAssertEqual(agenda.nextChange, at(12, 15))
        XCTAssertEqual(agenda.overdue.map(\.title), ["上午开会", "旧任务"])
        XCTAssertEqual(agenda.upcoming.map(\.title), ["明天", "下周"])
        XCTAssertEqual(agenda.completed.map(\.title), ["已完成"])

        let after = XiaTodayAgenda(items: items, now: at(12, 15), calendar: calendar)
        XCTAssertEqual(after.today.map(\.title), ["今晚吃饭", "待核对"])
        XCTAssertEqual(after.overdue.first?.title, "下午开会")
        XCTAssertEqual(after.nextChange, at(13))
        let midnight = XiaTodayAgenda(items: items, now: at(13), calendar: calendar)
        XCTAssertTrue(midnight.overdue.contains(where: { $0.title == "今晚吃饭" }))
        XCTAssertEqual(midnight.today.map(\.title), ["待核对"])
    }

    @MainActor
    func testPickerStaysInChosenPeriodAndDoesNotUseInvisibleSeconds() {
        let evening = XiaTodayQuickAdd.initialTime(on: at(12), wording: "今晚", now: at(12, 8, 13, 42), calendar: calendar)
        XCTAssertEqual(evening, at(12, 18))
        XCTAssertEqual(XiaTodayQuickAdd.initialTime(on: nil, wording: "今晚", now: at(12, 8), calendar: calendar), at(12, 18))
        let later = XiaTodayQuickAdd.initialTime(on: at(12), wording: "今晚", now: at(12, 18, 13, 42), calendar: calendar)
        XCTAssertEqual(later, at(12, 19, 13))
        let late = XiaTodayQuickAdd.initialTime(on: at(12), wording: "今晚", now: at(12, 23, 30, 42), calendar: calendar)
        XCTAssertEqual(late, at(12, 23, 59))
        let tomorrow = XiaTodayQuickAdd.initialTime(on: at(13), wording: "明天下午", now: at(12, 8), calendar: calendar)
        XCTAssertEqual(tomorrow, at(13, 15))
    }

    @MainActor
    func testDayAndPeriodPrefixesFollowRolloverAndRescheduling() throws {
        for (title, action, afterMidnight) in [
            ("明天下午开会", "开会", "今天下午"),
            ("后天去车站", "去车站", "明天"),
            ("Tối mai đi ăn", "đi ăn", "今晚"),
            ("Ngày mai buổi sáng họp", "họp", "今天上午")
        ] {
            let parsed = XiaInvitation.manualSchedule(in: title, now: at(12, 9), calendar: calendar)
            let task = try item(title, day: parsed.day, wording: parsed.text)
            let editable = XiaTodayPresentation.actionTitle(for: task)
            XCTAssertEqual(editable, action)
            XCTAssertEqual(XiaTodayPresentation.rescheduledTitle(title), action)
            XCTAssertEqual(XiaTodayPresentation.headline(editable, time: afterMidnight), "\(afterMidnight) · \(action)")
            XCTAssertEqual(XiaTodayPresentation.headline(editable, time: "明天 13:00"), "明天 13:00 · \(action)")
        }
    }

    @MainActor
    func testUnresolvedClockAndQualifiersRemainInTitle() throws {
        for (title, wording) in [
            ("明天6点开会", "明天 6点"),
            ("明天下午的演出", "明天 下午"),
            ("后天左右吃饭", "后天"),
            ("明天前后出发", "明天")
        ] {
            let task = try item(title, day: at(13), wording: wording)
            XCTAssertEqual(XiaTodayPresentation.actionTitle(for: task), title)
        }
        XCTAssertEqual(XiaTodayPresentation.headline("明天左右出发", time: "明天"), "明天左右出发")
    }

    @MainActor
    func testEditingSeparatesAnExactPrefixButPreservesMeaningfulWords() throws {
        let dinner = try item("今晚 18点，请朋友吃饭", due: at(12, 18), wording: "今晚 18点")
        XCTAssertEqual(XiaTodayPresentation.actionTitle(for: dinner), "请朋友吃饭")
        let evening = try item("今晚吃饭", day: at(12), wording: "今晚")
        XCTAssertEqual(XiaTodayPresentation.actionTitle(for: evening), "吃饭")
        let relative = try item("明天吃饭", day: at(12), wording: "明天")
        let headline = XiaTodayPresentation.headline(XiaTodayPresentation.actionTitle(for: relative), time: "今天")
        XCTAssertEqual(headline, "今天 · 吃饭")
        for title in ["今晚的演出", "今晚18点左右吃饭", "提醒我今晚吃饭", "今晚"] {
            let task = try item(title, day: at(12), wording: "今晚")
            XCTAssertEqual(XiaTodayPresentation.actionTitle(for: task), title)
        }
    }
}
