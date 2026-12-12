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

    func testTrilingualFlightFieldsMatchTheTicketAndShareOnlyWayfinding() throws {
        for (title, body) in [
            ("机票已确认", "航班号，VN123 航站楼：T2 值机柜台＝K01-K06 登机口 B12 座位 12F 订单号 ABC123"),
            ("Booking confirmed", "Flight No. VN 123 Terminal T2 Check-in counters K01-K06 Gate B12 Seat 12F Order number ABC123"),
            ("ĐẶT VÉ THÀNH CÔNG", "Chuyến bay VN123 Nhà ga T2 Quầy làm thủ tục K01-K06 Cửa ra máy bay B12 Ghế 12F")
        ] {
            let ticket = try XCTUnwrap(XiaTravelTicket.read(entry(title, body)))
            XCTAssertEqual(ticket.checkInCounter, "K01-K06")
            XCTAssertEqual(ticket.gate, "B12")
            XCTAssertEqual(ticket.terminal, "T2")
            XCTAssertEqual(ticket.seat, "12F")
            let facts = XiaHistoryFacts.extract([title, body], singleRecord: true)
            XCTAssertEqual(facts.topics, ["航班"])
            XCTAssertEqual(facts.fields, [
                .init(kind: "flight_number", value: "VN123"),
                .init(kind: "terminal", value: "T2"),
                .init(kind: "check_in_counter", value: "K01-K06"),
                .init(kind: "boarding_gate", value: "B12")
            ])
        }
        XCTAssertEqual(XiaHistoryFacts.normalizedQuery("Quầy làm thủ tục"), "check_in_counter")
        XCTAssertEqual(XiaHistoryFacts.normalizedQuery("登机口"), "boarding_gate")
        XCTAssertEqual(XiaHistoryFacts.normalizedQuery("Chuyến bay"), "flight_number")
    }

    func testUnsafeAndUnconfirmedFlightsDoNotCreateFlightFacts() {
        for text in [
            "Flight VN123 gate A23 quote USD 400",
            "已出票 航班号 VN123 待确认",
            "已出票 航班号 VN123 航班取消",
            "已出票 航班号 VN123 验证码 996688",
            "Ticket issued Flight VN123 payment pending",
            "Ticket issued Flight VN123/VJ456",
            "Ticket issued Flight VN123 Flight VN223",
            "Đặt vé thành công Chuyến bay VN123 đã hủy",
            "Đặt vé thành công Chuyến bay VN123 mã OTP 123456"
        ] {
            XCTAssertNil(XiaTravelTicket.read(entry("", text)), text)
            XCTAssertFalse(XiaHistoryFacts.extract([text], singleRecord: true).fields.contains { $0.kind == "flight_number" }, text)
        }
        XCTAssertTrue(XiaHistoryFacts.extract(["Booking confirmed", "Flight VN123"]).fields.isEmpty)
    }

    func testConflictingOrUnknownDirectionsDoNotBecomeFields() throws {
        for body in [
            "Flight VN123 Gate A1 changed to Gate C2 Terminal 1 Terminal 2 Check-in desk A1 Check-in desk A2",
            "Flight VN123 Gate TBD Terminal T1/T2 Check-in counters C01/C02/C03",
            "航班 VN123 登机口 A1 改为 B2 值机柜台待定",
            "Flight VN123 Gate A1 now C2 Terminal T1 / T2 Check-in desk A / B"
        ] {
            let facts = XiaHistoryFacts.extract(["已出票", body], singleRecord: true)
            XCTAssertEqual(facts.fields, [.init(kind: "flight_number", value: "VN123")], body)
        }
    }

    func testTicketSavedBeforeCounterSupportStillDecodes() throws {
        let value = try XCTUnwrap(XiaTravelTicket.read(entry("机票已确认", "航班 VN123 值机柜台 A5")))
        let data = try JSONEncoder().encode(value)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        json.removeValue(forKey: "checkInCounter")
        let old = try JSONDecoder().decode(XiaTravelTicket.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(old.service, value.service)
        XCTAssertNil(old.checkInCounter)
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

    func testShortTripCannotTriggerArrivalBeforeDeparture() throws {
        let ticket = try XCTUnwrap(XiaTravelTicket.read(entry("已出票", "车次 G123")))
        let departure = UUID(), destination = UUID()
        let start = Date(timeIntervalSince1970: 1_799_000_000)
        let finish = start.addingTimeInterval(20 * 60)
        var plan = XiaTravelPlan(ticket: ticket, departurePlaceID: departure, departureAt: start,
                                 destinationPlaceID: destination, destinationAt: finish)
        XCTAssertEqual(plan.pendingPlaceIDs(at: start.addingTimeInterval(-60)), [departure, destination])
        XCTAssertNil(plan.eligiblePhase(at: destination, observedAt: start.addingTimeInterval(-60)))
        XCTAssertEqual(plan.pendingPlaceIDs(at: start), [destination])
        XCTAssertEqual(plan.eligiblePhase(at: destination, observedAt: finish), .destination)
        let deadline = finish.addingTimeInterval(6 * 3_600)
        XCTAssertFalse(plan.isPast(at: deadline))
        XCTAssertTrue(plan.isPast(at: deadline.addingTimeInterval(1)))
        XCTAssertTrue(plan.pendingPlaceIDs(at: deadline.addingTimeInterval(1)).isEmpty)
        plan.record(.destination, at: finish)
        XCTAssertTrue(plan.pendingPlaceIDs(at: finish).isEmpty)
    }

    func testRouteRequiresConsistentPlacesAndTimes() throws {
        let ticket = try XCTUnwrap(XiaTravelTicket.read(entry("已出票", "车次 G123")))
        let departure = UUID(), destination = UUID()
        let start = Date(timeIntervalSince1970: 1_799_000_000)
        let finish = start.addingTimeInterval(3_600)
        let now = start.addingTimeInterval(-60)
        func make(_ place: UUID?, _ time: Date?) -> XiaTravelPlan {
            XiaTravelPlan(ticket: ticket, departurePlaceID: departure, departureAt: start,
                          destinationPlaceID: place, destinationAt: time)
        }
        XCTAssertNoThrow(try XiaTravelStore.validate(make(nil, nil), now: now))
        XCTAssertNoThrow(try XiaTravelStore.validate(make(destination, finish), now: now))
        XCTAssertThrowsError(try XiaTravelStore.validate(make(nil, nil), now: start))
        XCTAssertThrowsError(try XiaTravelStore.validate(make(destination, nil), now: now))
        XCTAssertThrowsError(try XiaTravelStore.validate(make(nil, finish), now: now))
        XCTAssertThrowsError(try XiaTravelStore.validate(make(departure, finish), now: now))
        XCTAssertThrowsError(try XiaTravelStore.validate(make(destination, start), now: now))
        XCTAssertTrue(make(nil, nil).isPast(at: start))
    }

    private func entry(_ title: String, _ text: String) -> HistoryEntry {
        HistoryEntry(id: 1, at: Date(timeIntervalSince1970: 1_798_999_000), app: "fixture.travel.tickets",
                     title: title, text: text, source: "notification")
    }
}
