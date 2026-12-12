import XCTest
@testable import Poki

final class XiaTicketObservationTests: XCTestCase {
    private func utc(_ value: String) -> Date {
        ISO8601DateFormatter().date(from: value)!
    }

    private func entry(_ body: String, source: String = "screen") -> HistoryEntry {
        HistoryEntry(id: 7, at: utc("2026-12-12T01:00:00Z"), app: "fixture.travel.tickets",
                     title: "", text: body, source: source)
    }

    func testRailIncludesUnlabelledSeatAndDoesNotTreatFareRulesAsRefunds() throws {
        let item = try XCTUnwrap(XiaTicketObservation.read(entry("""
            铁路12306 已出票
            G1234
            广州南站 → 深圳北站
            出发 2026年12月13日 18:25
            到达 19:05
            06车12A号 检票口 8B
            可退票 退改签须知
            """)))
        XCTAssertEqual(item.ticket.service, "G1234")
        XCTAssertEqual(item.ticket.coach, "06")
        XCTAssertEqual(item.ticket.seat, "12A")
        XCTAssertEqual(item.ticket.gate, "8B")
        XCTAssertFalse(item.isCancelled)
        XCTAssertEqual(item.origin, "广州南站")
        XCTAssertEqual(item.destination, "深圳北站")
        XCTAssertEqual(item.dayKey, "2026-12-13")
        XCTAssertEqual(item.zoneID, "Asia/Shanghai")
        XCTAssertEqual(item.departureAt, utc("2026-12-13T10:25:00Z"))
        XCTAssertEqual(item.destinationAt, utc("2026-12-13T11:05:00Z"))
    }

    func testNoDateKeepsTicketButDoesNotUseTheScreenCaptureTime() throws {
        let item = try XCTUnwrap(XiaTicketObservation.read(entry("出票成功 车次 G123，检票口 12A，座位 12F")))
        XCTAssertEqual(item.ticket.service, "G123")
        XCTAssertEqual(item.ticket.seat, "12F")
        XCTAssertNil(item.dayKey)
        XCTAssertNil(item.departureAt)
    }

    func testCrossBorderFlightResolvesEachAirportIndependently() throws {
        let item = try XCTUnwrap(XiaTicketObservation.read(entry("""
            机票已确认 航班 VN123
            出发地 广州白云国际机场
            目的地 河内内排国际机场
            起飞 2026-12-14 15:30 北京时间
            抵达 16:50 越南当地时间
            航站楼 T2 登机口 B12
            """, source: "notification")))
        XCTAssertEqual(item.ticket.terminal, "T2")
        XCTAssertEqual(item.origin, "广州白云国际机场")
        XCTAssertEqual(item.destination, "河内内排国际机场")
        XCTAssertEqual(item.destinationZoneID, "Asia/Ho_Chi_Minh")
        XCTAssertEqual(item.departureAt, utc("2026-12-14T07:30:00Z"))
        XCTAssertEqual(item.destinationAt, utc("2026-12-14T09:50:00Z"))
    }

    func testEnglishFlightAndVietnameseFlight() throws {
        let en = try XCTUnwrap(XiaTicketObservation.read(entry(
            "Booking confirmed Flight VN123\nFrom CAN to HAN\nDeparture 13 Dec 2026 3:25 PM\nArrival 4:20 PM"
        )))
        XCTAssertEqual(en.departureText, "15:25")
        XCTAssertEqual(en.departureAt, utc("2026-12-13T07:25:00Z"))
        XCTAssertEqual(en.destinationAt, utc("2026-12-13T09:20:00Z"))
        let vi = try XCTUnwrap(XiaTicketObservation.read(entry(
            "Đặt vé thành công Chuyến bay VN123\nSân bay đi HAN\nSân bay đến SGN\nKhởi hành 13/12/2026 16:30\nĐến 18:05"
        )))
        XCTAssertEqual(vi.origin, "HAN")
        XCTAssertEqual(vi.destination, "SGN")
        XCTAssertEqual(vi.departureAt, utc("2026-12-13T09:30:00Z"))
        XCTAssertEqual(vi.destinationAt, utc("2026-12-13T11:05:00Z"))
    }

    func testOnlyFlightNumberDoesNotProveTheTimeZone() throws {
        let item = try XCTUnwrap(XiaTicketObservation.read(entry("已出票 航班 VN123\n起飞 2026-12-14 15:30")))
        XCTAssertEqual(item.departureText, "15:30")
        XCTAssertEqual(item.dayKey, "2026-12-14")
        XCTAssertNil(item.zoneID)
        XCTAssertNil(item.departureAt)
    }

    func testPurchaseDateConflictsAndImpossibleDatesNeverBecomeDepartureTimes() throws {
        for body in ["出票时间 2026-12-12 10:05", "出发 2026年2月30日 18:25",
                     "出发 2026-12-13 16:30 出发 17:05", "出发 2026-12-13 26:30"] {
            let item = try XCTUnwrap(XiaTicketObservation.read(entry("已出票 车次 G123\n" + body)))
            XCTAssertNil(item.departureAt, body)
        }
    }

    func testRefundsAreOnlyForMatchingExistingTrips() throws {
        for text in ["退票成功 车次 G123 乘车日期 12月13日", "航班 VN123 已取消",
                     "Flight VN123 cancelled", "Chuyến bay VN123 đã hủy"] {
            let item = try XCTUnwrap(XiaTicketObservation.read(entry(text)), text)
            XCTAssertTrue(item.isCancelled, text)
            XCTAssertNil(XiaTravelTicket.read(entry(text)))
            XCTAssertNil(XiaTravelTicket.journey(in: text))
        }
    }

    func testPartialBookingsPrivateDetailsAndMultipleSegmentsAreNotAutoImported() {
        for text in [
            "已出票 车次 G123 待支付", "出票成功 车次 G123 候补中", "已出票 车次 G123 改签失败",
            "出票成功率 99% 高铁 G123", "已出票 车次 G123 验证码 123456",
            "已出票 航班 VN123 护照号 E12345678", "已出票 车次 G123 G234",
            "Ticket issued Flight VN123/VJ456", "Đặt vé thành công Chuyến bay VN123 chưa thanh toán"
        ] {
            XCTAssertNil(XiaTicketObservation.read(entry(text)), text)
        }
        XCTAssertNil(XiaTicketObservation.read(entry("已出票 车次 G123", source: "assistant")))
    }
}
