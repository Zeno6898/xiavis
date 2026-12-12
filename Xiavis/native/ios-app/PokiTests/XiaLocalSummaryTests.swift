import XCTest
@testable import Poki

final class XiaLocalSummaryTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 7 * 3600)!
        return calendar
    }

    private func row(_ id: Int64, _ second: Int, app: String = "vn.com.vng.zingalo",
                     source: String = "screen", preview: Bool = false, topic: String = "吃饭") -> XiaIndexedHistory {
        let midnight = calendar.date(from: DateComponents(year: 2026, month: 12, day: 12))!
        return XiaIndexedHistory(id: id, at: midnight.addingTimeInterval(TimeInterval(second)),
                                 app: app, source: source, preview: preview,
                                 facts: XiaHistoryFacts(topics: [topic], fields: [], leads: []))
    }

    func testRepeatedScreensDoNotCrowdOutAnotherTopicOrDiscardOriginals() throws {
        var rows = (1...40).map { row(Int64($0), $0) }
        rows.append(row(41, 1, topic: "报价"))
        let groups = XiaSummaryGroup.grouped(rows, calendar: calendar)
        XCTAssertEqual(groups.map(\.id), [40, 41])
        let first = try XCTUnwrap(groups.first)
        XCTAssertEqual(first.earlier.map(\.id), (1...39).reversed().map { Int64($0) })
        XCTAssertEqual(XiaSummaryGroup.source(first.latest), .history(entryID: 40, appBundleID: "vn.com.vng.zingalo",
                                                                      at: first.latest.at))
    }

    @MainActor
    func testRepeatedFactsPagePast120AndStopAtLimit() async {
        let rows = (1...245).reversed().map { row(Int64($0), $0, topic: $0 == 1 ? "机票" : "吃饭") }
        var cursors: [Int64] = []
        let groups = await XiaSummaryGroup.recent(calendar: calendar) { cursor, size in
            cursors.append(cursor)
            return Array(rows.filter { $0.id < cursor }.prefix(size))
        }
        XCTAssertEqual(cursors, [Int64.max, 126, 6])
        XCTAssertEqual(groups.map(\.id), [245, 1])
        XCTAssertEqual(groups.first?.earlier.count, 243)
        var queries = 0
        _ = await XiaSummaryGroup.recent(calendar: calendar) { _, size in
            queries += 1
            return (1...size).map { self.row(Int64(1000 - (queries - 1) * size - $0), 1) }
        }
        XCTAssertEqual(queries, 4)
    }

    func testDifferentAppsSourcesPreviewsAndDaysStaySeparate() throws {
        let rows = [
            row(1, -1), row(2, 0), row(3, 0, app: "com.tencent.xin"),
            row(4, 0, source: "notification"), row(5, 0, source: "notification", preview: true),
            row(6, 301)
        ]
        let groups = XiaSummaryGroup.grouped(rows, calendar: calendar)
        XCTAssertEqual(groups.count, rows.count)
        let preview = try XCTUnwrap(groups.first { $0.id == 5 })
        XCTAssertEqual(XiaSummaryGroup.source(preview.latest),
                       .notification(entryID: 5, appBundleID: "vn.com.vng.zingalo", at: preview.latest.at))
    }

    func testFoldingWindowIsAnchoredAtNewestAndBounded() {
        let rows = [row(1, 0), row(2, 300), row(3, 600)]
        let groups = XiaSummaryGroup.grouped(rows, calendar: calendar)
        XCTAssertEqual(groups.map(\.id), [3, 1])
        XCTAssertEqual(groups.first?.earlier.map(\.id), [2])
        let unique = (1...45).map { row(Int64($0), $0, topic: "订单\($0)") }
        XCTAssertEqual(XiaSummaryGroup.grouped(unique, calendar: calendar).count, 30)
    }

    func testEachAppointmentHasItsOwnTimeAndPlaceWithoutInventingAClock() {
        let due = row(1, 18 * 3600).at
        let facts = XiaHistoryFacts(topics: ["吃饭", "见面"], fields: [
            .init(kind: "appointment_type", value: "吃饭"),
            .init(kind: "appointment_time", value: "今晚"),
            .init(kind: "appointment_place", value: "青屿酒家"),
            .init(kind: "appointment_type", value: "见面"),
            .init(kind: "appointment_time", value: "今天下午六点"),
            .init(kind: "appointment_due_at", value: due.ISO8601Format()),
            .init(kind: "appointment_address", value: "河内站")
        ], leads: [])
        XCTAssertEqual(XiaSummaryGroup.summaryLines(facts), [
            "「今晚」 · 吃饭 · 青屿酒家",
            "\(due.formatted(date: .abbreviated, time: .shortened)) · 见面 · 河内站"
        ])
    }

    func testEmptyFactsAndTravelFields() {
        XCTAssertTrue(XiaSummaryGroup.summaryLines(.init(topics: [], fields: [], leads: [])).isEmpty)
        let flight = XiaHistoryFacts(topics: ["航班"], fields: [
            .init(kind: "flight_number", value: "VN123"),
            .init(kind: "terminal", value: "T2"),
            .init(kind: "boarding_gate", value: "8")
        ], leads: [])
        XCTAssertEqual(XiaSummaryGroup.summaryLines(flight), ["航班 VN123 · 航站楼 T2 · 登机口 8"])
    }
}
