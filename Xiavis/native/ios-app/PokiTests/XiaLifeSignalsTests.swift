import XCTest
@testable import Poki

final class XiaLifeSignalsTests: XCTestCase {
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(secondsFromGMT: 7 * 3_600)!
        return c
    }

    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    private func read(_ body: String, id: Int64 = 1, at: Date? = nil, now: Date? = nil,
                      app: String = "fixture.ios.service", title: String = "", by: String? = nil,
                      metadata: XiaNotificationMetadata? = nil) -> [XiaFollowSignal] {
        let captured = at ?? date(12, 9)
        let row = HistoryEntry(id: id, at: captured, app: app, title: title, text: body,
                               by: by, source: metadata == nil ? "screen" : "notification", notification: metadata)
        return XiaLifeSignals.read(row, now: now ?? captured, calendar: calendar)
    }

    private func notice(_ basis: XiaNotification.TimeBasis = .systemReported, preview: Bool = false,
                        sender: String? = nil, conversation: String? = nil) -> XiaNotificationMetadata {
        XiaNotificationMetadata(subtitle: nil, sender: sender, conversation: conversation,
                                timeBasis: basis, preview: preview)
    }

    private let parcel = "您的快递已到站，请及时取件\n运单号 SF123456789\n取件地点：海景花园驿站"
    private let coffee = "瑞幸咖啡已制作完成，请取餐\n取餐码 A18\n门店：中心广场店"
    private let booking = "预约成功\n预约时间：2026-12-14 14:30\n服务地点：中心服务站\n预约编号 YY551899"

    func testParcelUsesFullReceiptIdentityAcrossChannelsButNotAcrossApps() throws {
        let open = try XCTUnwrap(read(parcel).first)
        XCTAssertEqual(open.kind, .parcel)
        XCTAssertEqual(open.stage, .action)
        XCTAssertEqual(open.title, "取快递")
        XCTAssertEqual(open.place, "海景花园驿站")
        let delivered = try XCTUnwrap(read("您的快递已送达海景花园驿站，请及时取件\n运单号 SF123456789").first)
        XCTAssertEqual(delivered.place, open.place)
        let closed = try XCTUnwrap(read("快递已取件\n运单号 SF123456789", metadata: notice()).first)
        XCTAssertEqual(open.key, closed.key)
        XCTAssertEqual(closed.stage, .finished)
        XCTAssertNotEqual(open.key, read(parcel, app: "fixture.ios.other").first?.key)
        XCTAssertNotEqual(open.key, read("快递已取件\n运单号 SF123456780").first?.key)
        XCTAssertTrue(read("快递已取件").isEmpty)
        XCTAssertTrue(read("快递已取件\n运单号 SF1234***").isEmpty)
    }

    func testShortLivedPickupCodeNeverClosesAnotherOrderOrAppearsInTitle() throws {
        let open = try XCTUnwrap(read(coffee).first)
        XCTAssertEqual(open.kind, .pickup)
        XCTAssertEqual(open.stage, .action)
        XCTAssertEqual(open.title, "取餐")
        XCTAssertEqual(open.place, "中心广场店")
        XCTAssertEqual(open.expiresAt, date(12, 12))
        XCTAssertTrue(read(coffee, now: date(12, 12)).isEmpty)
        XCTAssertNotEqual(open.key, read(coffee, at: date(13, 9)).first?.key)
        XCTAssertNotEqual(open.key, read(coffee.replacingOccurrences(of: "中心广场", with: "东城")).first?.key)
        XCTAssertEqual(read("请到店取餐\n取餐码 A18").first?.stage, .review)
        XCTAssertTrue(read("已取餐\n取餐码 A18\n门店：中心广场店").isEmpty)
        let full = try XCTUnwrap(read(coffee + "\n订单号 LK20261212001").first)
        XCTAssertEqual(full.key, read("已取餐\n订单号 LK20261212001").first?.key)
        XCTAssertNotEqual(full.key, open.key)
    }

    func testHotelUsesOnlyCheckInDayAndNoInventedAlarm() throws {
        let stay = try XCTUnwrap(read("""
            酒店预订成功
            酒店名称：河内湖畔酒店
            下单日期：2026-12-12
            入住日期：2026-12-15
            退房日期：2026-12-18
            预订编号 HT884699
            """).first)
        XCTAssertEqual(stay.kind, .hotel)
        XCTAssertEqual(stay.stage, .action)
        XCTAssertEqual(stay.title, "办理入住")
        XCTAssertEqual(stay.place, "河内湖畔酒店")
        XCTAssertEqual(stay.day, date(15, 0))
        XCTAssertNil(stay.dueAt)
        XCTAssertEqual(stay.key, read("酒店预订已取消\n预订编号 HT884699").first?.key)
        XCTAssertEqual(read("酒店预订成功\n下单日期：2026-12-12\n预订编号 HT884699").first?.stage, .review)
        XCTAssertTrue(read("酒店预订成功\n入住日期：2026-12-11\n预订编号 HT884699").isEmpty)
    }

    func testConfirmedAndUnverifiedAppointmentDatesAreDifferent() throws {
        let original = try XCTUnwrap(read(booking).first)
        XCTAssertEqual(original.kind, .appointment)
        XCTAssertEqual(original.stage, .action)
        XCTAssertEqual(original.place, "中心服务站")
        XCTAssertEqual(original.dueAt, date(14, 14, 30))
        let relative = booking.replacingOccurrences(of: "2026-12-14", with: "明天")
        XCTAssertEqual(read(relative).first?.stage, .review)
        XCTAssertNil(read(relative).first?.dueAt)
        XCTAssertNil(read(relative, metadata: notice(.receivedOnDevice)).first?.day)
        XCTAssertEqual(read(relative, metadata: notice()).first?.dueAt, date(13, 14, 30))
        XCTAssertNil(read(booking + "\n预约时间：2026-12-15 16:30").first?.dueAt)
        XCTAssertNil(read(booking + "\n北京时间").first?.dueAt)
        XCTAssertTrue(read("预约已改期\n预约编号 YY551899").isEmpty)
        XCTAssertTrue(read(booking, now: date(14, 15)).isEmpty)
    }

    @MainActor
    func testAppointmentRescheduleAndCancellationUpdateOneTask() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = XiaTodayStore(fileURL: folder.appendingPathComponent("today.json"))
        let initial = try XCTUnwrap(read(booking).first)
        let update = try XCTUnwrap(read("预约已改期\n预约时间：2026-12-14 16:00\n服务地点：中心服务站\n预约编号 YY551899", id: 2).first)
        let close = try XCTUnwrap(read("预约已取消\n预约编号 YY551899", id: 3).first)
        XCTAssertEqual(update.stage, .changed)
        XCTAssertEqual(close.stage, .cancelled)
        XCTAssertTrue(try store.importFollowUps([update, initial], now: date(12, 10)))
        let item = try XCTUnwrap(store.items.first)
        XCTAssertEqual(store.items.count, 1)
        XCTAssertEqual(item.dueAt, date(14, 16))
        XCTAssertTrue(try store.importFollowUps([initial, update, close], now: date(12, 10)))
        XCTAssertEqual(store.items.map(\.id), [item.id])
        XCTAssertTrue(store.items.first?.cancelled == true)
        XCTAssertTrue(store.pendingReminders(at: date(12, 10)).isEmpty)
        XCTAssertFalse(try store.importFollowUps([initial, update], now: date(12, 10)))
    }

    func testRefundTrackingDoesNotTreatApplicationAcceptanceAsMoneyReceived() throws {
        let waiting = try XCTUnwrap(read("退款申请已受理\n退款单号 RF884699").first)
        XCTAssertEqual(waiting.kind, .aftercare)
        XCTAssertEqual(waiting.stage, .waiting)
        XCTAssertEqual(waiting.title, "等待退款到账")
        let action = try XCTUnwrap(read("请填写退货单号\n退款单号 RF884699").first)
        XCTAssertEqual(action.stage, .action)
        XCTAssertEqual(action.title, "填写退货单号")
        XCTAssertEqual(action.key, waiting.key)
        let final = try XCTUnwrap(read("退款已到账\n退款单号 RF884699").first)
        XCTAssertEqual(final.stage, .finished)
        XCTAssertEqual(final.key, waiting.key)
        XCTAssertTrue(read("已申请退款，预计三日内到账\n退款单号 RF884699").isEmpty)
        XCTAssertTrue(read("退款已到账\n退款单号 RF884699\n退款单号 RF884698").isEmpty)
    }

    func testVietnameseAndEnglishReceipts() throws {
        let vn = "Kiện hàng đã đến điểm nhận hàng\nMã vận đơn: VN2039966\nĐiểm nhận hàng: Cửa hàng Hoa Sen"
        let open = try XCTUnwrap(read(vn.decomposedStringWithCanonicalMapping).first)
        XCTAssertEqual(open.place, "Cửa hàng Hoa Sen")
        XCTAssertEqual(open.key, read("Đã nhận kiện hàng\nMã vận đơn: VN2039966").first?.key)
        XCTAssertEqual(read("Món của bạn đã sẵn sàng\nMã lấy món: A55\nCửa hàng: Highlands Coffee").first?.stage, .action)
        XCTAssertEqual(read("Đặt phòng thành công\nTên khách sạn: Biển Xanh\nNgày nhận phòng: 15/12/2026\nMã đặt phòng: HT882299").first?.day, date(15, 0))
        XCTAssertEqual(read("Lịch hẹn đã được xác nhận\nThời gian hẹn: 15/12/2026 lúc 15:30\nMã lịch hẹn: VN556688").first?.dueAt, date(15, 15, 30))
        XCTAssertEqual(read("Yêu cầu hoàn tiền đang được xử lý\nMã hoàn tiền: RF992833").first?.stage, .waiting)
        XCTAssertEqual(read("Đã nhận được tiền hoàn\nMã hoàn tiền: RF992833").first?.stage, .finished)
        XCTAssertEqual(read("Package ready for pickup\nTracking number FX99238\nPickup location: Central Market").first?.place, "Central Market")
        XCTAssertEqual(read("Hotel booking confirmed\nHotel name: Golden Sea\nCheck-in date: 2026-12-20\nBooking reference: HT238394").first?.stage, .action)
        XCTAssertEqual(read("Appointment rescheduled\nAppointment time: 2026-12-14 10:00\nAppointment ID: VN889977").first?.stage, .changed)
        XCTAssertEqual(read("Refund request accepted\nRefund ID: REF192383").first?.stage, .waiting)
    }

    func testChatMustStayAReviewInOneNamedThread() throws {
        for app in ["com.tencent.xin", "vn.com.vng.zingalo"] {
            let direct = try XCTUnwrap(read(parcel, app: app, title: "海景驿站").first)
            XCTAssertEqual(direct.stage, .review)
            XCTAssertNil(direct.dueAt)
            XCTAssertNotEqual(direct.key, read(parcel, app: app, title: "黄河驿站").first?.key)
            for title in ["微信", "Zalo", "聊天记录", "小区群(32)", "Nhóm bạn bè", "消息列表"] {
                XCTAssertTrue(read(parcel, app: app, title: title).isEmpty, title)
            }
            XCTAssertTrue(read(parcel, app: app, metadata: notice(sender: "张三", conversation: "小区群")).isEmpty)
            XCTAssertTrue(read(coffee, app: app, title: "小刘").isEmpty)
            XCTAssertTrue(read("转发\n" + parcel, app: app, title: "小刘").isEmpty)
            XCTAssertTrue(read("快递已取件\n运单号 SF123456789", app: app, title: "海景驿站").isEmpty)
        }
    }

    func testRejectPrivatePartialAmbiguousAndPromotionalScreens() {
        for text in [
            parcel + "\n请提供验证码 123456", parcel + "\n订单号 AB123456",
            booking + "\n预约已取消", booking + "\n证件号 A123456789",
            coffee + "\n取餐码 B18", coffee + "\n已取餐", "示例 " + booking,
            "广告 满减 " + coffee, "快递未取件\n取件码 A18", "预订成功后即可入住酒店",
            "如果查询到退款已到账，请忽略此信息。\n退款单号 RF884699",
            "Nếu món của bạn đã sẵn sàng, hãy nhận món", "Your appointment is not confirmed",
            "订单号 AB123456\n快递已到站\n咖啡已制作完成", "航班已出票 VN123"
        ] {
            XCTAssertTrue(read(text).isEmpty, text)
        }
        XCTAssertTrue(read(parcel, by: "external assistant").isEmpty)
        XCTAssertTrue(read(parcel, by: "").isEmpty)
        XCTAssertTrue(read(parcel, metadata: notice(preview: true)).isEmpty)
    }
}
