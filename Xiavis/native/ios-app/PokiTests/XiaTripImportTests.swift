import XCTest
@testable import Poki

final class XiaTripImportTests: XCTestCase {
    private let now = ISO8601DateFormatter().date(from: "2026-12-12T03:00:00Z")!
    private let source = "cn.12306.rails12306"
    private let rail = """
        铁路12306 已出票
        车次 G1234
        广州南站 → 深圳北站
        出发 2026年12月13日 18:25
        到达 19:05
        06车12A号 检票口 8B
        """

    private func read(_ body: String, _ id: Int64, channel: String = "screen") throws -> XiaTicketObservation {
        let entry = HistoryEntry(id: id, at: now.addingTimeInterval(Double(id) - 60), app: source,
                                 title: "", text: body, source: channel)
        return try XCTUnwrap(XiaTicketObservation.read(entry))
    }

    func testKeptScreenFeedsTripsWithoutAnyManualFieldsOrPlaces() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let signal = expectation(description: "only a committed ticket schedules extraction")
        signal.assertForOverFulfill = true
        let history = HistoryStore(folder: folder, tripRecordKept: { id in
            XCTAssertGreaterThan(id, 0)
            signal.fulfill()
        })
        history.add(at: now, app: source, title: "", text: rail, canWrite: { false })
        history.add(at: now, app: source, title: "", text: "订单首页")
        history.add(at: now, app: source, title: "", text: rail)
        let rows = await history.travelTicketEntries(since: now.addingTimeInterval(-1), notificationApps: [], screenApps: [source])
        await fulfillment(of: [signal], timeout: 2)
        let row = try XCTUnwrap(rows.first)
        XCTAssertEqual(rows.count, 1)
        let scoped = await history.travelTicketEntries(since: now.addingTimeInterval(-1), notificationApps: [],
                                                        screenApps: [source], ids: [row.id])
        XCTAssertEqual(scoped, rows)
        var plans: [XiaTravelPlan] = []
        XiaTripImport.apply(scoped.compactMap(XiaTicketObservation.read), to: &plans, places: [], ignored: [], now: now)
        let plan = try XCTUnwrap(plans.first)
        XCTAssertTrue(plan.automatic)
        XCTAssertEqual(plan.itinerary?.route, "广州南站 → 深圳北站")
        XCTAssertTrue(plan.tripSummary.contains("18:25"))
        XCTAssertTrue(plan.tripSummary.contains("8B"))
        XCTAssertTrue(plan.tripSummary.contains("12A"))
        XCTAssertTrue(plan.pendingPlaceIDs(at: now).isEmpty)
        history.close()
        _ = await history.summaryGeneration()
    }

    func testPartialThenFullThenNewGateUpdatesOneTripAndReplayingDoesNothing() throws {
        let first = try read("出票成功 车次 G1234", 1)
        let full = try read(rail, 2)
        let update = try read("已出票 车次 G1234\n出发 2026-12-13\n检票口 9A", 3)
        var trips: [XiaTravelPlan] = []
        XiaTripImport.apply([first], to: &trips, places: [], ignored: [], now: now)
        let initial = try XCTUnwrap(trips.first)
        XCTAssertNil(initial.departureAt)
        XCTAssertTrue(initial.pendingPlaceIDs(at: now).isEmpty)
        XiaTripImport.apply([update, first, full], to: &trips, places: [], ignored: [], now: now)
        XCTAssertEqual(trips.map(\.id), [initial.id])
        let refined = try XCTUnwrap(trips.first)
        XCTAssertEqual(refined.departureAt, full.departureAt)
        XCTAssertEqual(refined.ticket.gate, "9A")
        XCTAssertEqual(refined.ticket.seat, "12A")
        XCTAssertEqual(refined.itinerary?.origin, "广州南站")
        XiaTripImport.apply([full, first, update], to: &trips, places: [], ignored: [], now: now)
        XCTAssertEqual(trips, [refined])
        let keys = refined.exclusionKeys
        trips = []
        XiaTripImport.apply([first, full, update], to: &trips, places: [], ignored: keys, now: now)
        XCTAssertTrue(trips.isEmpty)
    }

    func testUniqueSavedStationsOnlyAndNoAlertUntilCorrectTime() throws {
        let origin = XiaTodayPlace(id: UUID(), label: "广州南")
        let destination = XiaTodayPlace(id: UUID(), label: "深圳北站")
        var trips: [XiaTravelPlan] = []
        let item = try read(rail, 1)
        XiaTripImport.apply([item], to: &trips, places: [origin, destination], ignored: [], now: now)
        let trip = try XCTUnwrap(trips.first)
        XCTAssertEqual(trip.departurePlaceID, origin.id)
        XCTAssertEqual(trip.destinationPlaceID, destination.id)
        XCTAssertNil(trip.eligiblePhase(at: origin.id, observedAt: now))
        let departure = try XCTUnwrap(trip.departureAt)
        XCTAssertEqual(trip.eligiblePhase(at: origin.id, observedAt: departure.addingTimeInterval(-600)), .boarding)
        let second = XiaTodayPlace(id: UUID(), label: "广州南站")
        XiaTripImport.apply([], to: &trips, places: [origin, second], ignored: [], now: now)
        XCTAssertNil(trips.first?.departurePlaceID)
    }

    func testDistinctDaysAndSeatsDoNotMergeOrCancelEachOther() throws {
        let first = try read(rail, 1)
        let second = try read(rail.replacingOccurrences(of: "13日", with: "14日"), 2)
        let anotherSeat = try read(rail.replacingOccurrences(of: "12A", with: "12F"), 3)
        let cancelled = try read("退票成功 车次 G1234\n出发 2026年12月13日", 4)
        var trips: [XiaTravelPlan] = []
        XiaTripImport.apply([first, second, anotherSeat, cancelled], to: &trips, places: [], ignored: [], now: now)
        XCTAssertEqual(trips.count, 3)
        XCTAssertFalse(trips.contains { $0.cancelledAt != nil })
        let specific = try read("退票成功 车次 G1234\n出发 2026年12月13日\n座位 12A", 5)
        XiaTripImport.apply([specific, first], to: &trips, places: [], ignored: [], now: now)
        let cancelledTrip = try XCTUnwrap(trips.first { $0.cancelledAt != nil })
        XCTAssertTrue(cancelledTrip.isPast(at: now))
        XCTAssertEqual(cancelledTrip.ticket.seat, "12A")
        XCTAssertEqual(trips.filter { !$0.isPast(at: now) }.count, 2)
    }

    func testNoOverwritingOwnerEditsOrMixingSeparatelyGrantedSources() throws {
        let first = try read(rail, 1)
        let same = try read(rail, 2, channel: "notification")
        let changed = try read(rail.replacingOccurrences(of: "18:25", with: "19:10"), 3)
        var trips: [XiaTravelPlan] = []
        XiaTripImport.apply([first, same], to: &trips, places: [], ignored: [], now: now)
        XCTAssertEqual(trips.count, 1)
        var edited = try XCTUnwrap(trips.first)
        edited.edited = true
        edited.departureAt = now.addingTimeInterval(7200)
        trips = [edited]
        XiaTripImport.apply([changed], to: &trips, places: [], ignored: [], now: now)
        XCTAssertEqual(trips, [edited])
    }

    @MainActor
    func testUpgradeManualArrayThenRemoveAndReopenAutomaticTrip() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("travel.json")
        let oldTicket = try read("出票成功 车次 G456", 1).ticket
        let manual = XiaTravelPlan(ticket: oldTicket, departurePlaceID: UUID(), departureAt: now.addingTimeInterval(7200),
                                   destinationPlaceID: nil, destinationAt: nil)
        try JSONEncoder().encode([manual]).write(to: file)
        let store = XiaTravelStore(fileURL: file)
        store.reloadIfNeeded()
        XCTAssertEqual(store.plans, [manual])
        let found = try read(rail, 2)
        try store.importTickets([found], places: [], now: now)
        let auto = try XCTUnwrap(store.plans.first { $0.automatic })
        try store.remove(auto.id, now: now)
        let restored = XiaTravelStore(fileURL: file)
        try restored.importTickets([found], places: [], now: now)
        XCTAssertEqual(restored.plans, [manual])
    }
}
