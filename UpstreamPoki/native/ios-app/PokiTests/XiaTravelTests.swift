import XCTest
@testable import Poki

final class XiaTravelTests: XCTestCase {
    func testReadsConfirmedRailTicketWithTicketFields() throws {
        let ticket = try XCTUnwrap(XiaTravelTicket.read(entry(
            "出票成功", "车次 G123，检票口 12A，楼层 2楼，站台 7，车厢 05，座位 12F"
        )))
        XCTAssertEqual(ticket.kind, .rail)
        XCTAssertEqual(ticket.service, "G123")
        XCTAssertEqual(ticket.gate, "12A")
        XCTAssertEqual(ticket.floor, "2楼")
        XCTAssertEqual(ticket.platform, "7")
        XCTAssertEqual(ticket.coach, "05")
        XCTAssertEqual(ticket.seat, "12F")
    }

    func testDoesNotGuessGateOrConsiderUnconfirmedTicket() throws {
        XCTAssertNil(XiaTravelTicket.read(entry("待付款", "车次 G123，检票口 12A")))
        XCTAssertNil(XiaTravelTicket.read(entry("出票成功后已退票", "车次 G123，检票口 12A")))
        let ticket = try XCTUnwrap(XiaTravelTicket.read(entry(
            "Booking confirmed", "Flight VN123 Terminal T2 Gate B12 changed to Gate C1 Seat 22A"
        )))
        XCTAssertEqual(ticket.kind, .flight)
        XCTAssertEqual(ticket.terminal, "T2")
        XCTAssertNil(ticket.gate)
        XCTAssertNil(ticket.floor)
        XCTAssertEqual(ticket.seat, "22A")
    }

    func testReadsMixedSeparatorsWithoutStrippingTicketPunctuation() throws {
        let rail = try XCTUnwrap(XiaTravelTicket.read(entry(
            "已出票", "车次＝G321，检票口，A-01，楼层＝2层，站台：7，车厢＃05，座位·12F"
        )))
        XCTAssertEqual(rail.service, "G321")
        XCTAssertEqual(rail.gate, "A-01")
        XCTAssertEqual(rail.floor, "2层")
        XCTAssertEqual(rail.platform, "7")
        XCTAssertEqual(rail.coach, "05")
        XCTAssertEqual(rail.seat, "12F")

        let flight = try XCTUnwrap(XiaTravelTicket.read(entry(
            "机票已确认", "航班，VN123，航站楼=T2，登机口：A/1，座位＃22A"
        )))
        XCTAssertEqual(flight.service, "VN123")
        XCTAssertEqual(flight.gate, "A/1")
        XCTAssertEqual(flight.terminal, "T2")
        XCTAssertEqual(flight.seat, "22A")
    }

    func testDoesNotUseAmbiguousOrTruncatedGateWithNewSeparators() throws {
        let conflicting = try XCTUnwrap(XiaTravelTicket.read(entry(
            "出票成功", "车次＝G321，检票口，A-01，检票口＝3B"
        )))
        XCTAssertNil(conflicting.gate)

        let compound = try XCTUnwrap(XiaTravelTicket.read(entry(
            "出票成功", "车次＝G321，检票口，A-01/B-02"
        )))
        XCTAssertNil(compound.gate)
        XCTAssertNil(XiaTravelTicket.read(entry("行程取消，已出票", "车次＝G321，检票口，A-01")))
    }

    func testMatchesPlaceAndTimeAndOnlyOncePerPhase() throws {
        let departure = UUID()
        let destination = UUID()
        let start = Date(timeIntervalSince1970: 1_799_000_000)
        let finish = start.addingTimeInterval(2 * 3_600)
        let ticket = try XCTUnwrap(XiaTravelTicket.read(entry("出票成功", "航班 VN123，登机口 A14")))
        var plan = XiaTravelPlan(ticket: ticket, departurePlaceID: departure, departureAt: start,
                                 destinationPlaceID: destination, destinationAt: finish)
        XCTAssertNil(plan.eligiblePhase(at: UUID(), observedAt: start.addingTimeInterval(-120)))
        XCTAssertNil(plan.eligiblePhase(at: departure, observedAt: start.addingTimeInterval(-8 * 3_600)))
        XCTAssertNil(plan.eligiblePhase(at: departure, observedAt: start))
        XCTAssertEqual(plan.eligiblePhase(at: departure, observedAt: start.addingTimeInterval(-120)), .boarding)
        plan.record(.boarding, at: start.addingTimeInterval(-120))
        XCTAssertNil(plan.eligiblePhase(at: departure, observedAt: start.addingTimeInterval(-60)))
        XCTAssertNil(plan.eligiblePhase(at: destination, observedAt: start))
        XCTAssertEqual(plan.eligiblePhase(at: destination, observedAt: finish), .destination)
        plan.record(.destination, at: finish)
        XCTAssertNil(plan.eligiblePhase(at: destination, observedAt: finish.addingTimeInterval(60)))
    }

    private func entry(_ title: String, _ text: String) -> HistoryEntry {
        HistoryEntry(id: 1, at: Date(timeIntervalSince1970: 1_798_999_000), app: "fixture.travel.tickets",
                     title: title, text: text, source: "notification")
    }
}
