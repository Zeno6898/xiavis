import Foundation

/// Parse a single service receipt. A second order, uncertain status, ad or preview is not
/// evidence about the first one. Never carry a pickup code into a title, place or time.
enum XiaLifeSignals {
    private typealias Kind = XiaFollowSignal.Kind
    private typealias Stage = XiaFollowSignal.Stage

    // Used both by the save hook and by the history catch-up query.
    static let hints: [String] = [
        "快递", "快件", "包裹", "驿站", "取件", "运单", "取餐", "咖啡", "饮品", "餐品", "餐点",
        "酒店", "住宿", "入住", "退房", "预约", "退款", "售后", "退货",
        "kiện hàng", "bưu kiện", "vận đơn", "lấy hàng", "nhận món", "lấy món", "món của bạn",
        "cà phê", "đặt phòng", "khách sạn", "lịch hẹn", "hoàn tiền", "tiền hoàn", "trả hàng",
        "parcel", "package", "tracking number", "coffee", "meal", "pickup", "pick up", "hotel", "appointment", "refund"
    ]

    private static let serviceHint: NSRegularExpression? = {
        let pattern = hints.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|")
        return try? NSRegularExpression(pattern: pattern, options: .caseInsensitive)
    }()

    private struct Rule {
        let kind: Kind
        let subject: String
        let status: [(Stage, String)]
        let label: String
        let placeLabel: String
        let dayLabel: String?
    }

    private static let rules: [Rule] = [
        Rule(kind: .parcel,
             subject: #"快递|快件|包裹|驿站|取件|运单号|kiện hàng|bưu kiện|vận đơn|điểm lấy hàng|\b(?:parcel|package|tracking number)\b"#,
             status: [
                (.action, #"请(?:您)?(?:及时|尽快|前往)?(?:到店)?取件|(?:包裹|快递|快件)(?:已到站|已到达.{0,16}驿站|待取件|已入柜)|已(?:放入|存入|送达).{0,20}(?:快递柜|驿站)|(?:kiện hàng|bưu kiện).{0,32}(?:đã đến điểm (?:nhận|lấy) hàng|sẵn sàng để nhận)|ready (?:for (?:pickup|pick up|collection)|to collect)"#),
                (.finished, #"已(?:成功)?取件|取件成功|(?:快件|快递|包裹)已(?:由本人)?签收|已确认收货|đã (?:nhận|lấy) (?:bưu kiện|kiện hàng)|(?:package|parcel) (?:has been |was )?(?:collected|picked up)"#),
                (.cancelled, #"已退回寄件人|(?:快件|快递|包裹)已退回|đã trả lại người gửi|returned to sender"#)
             ],
             label: "取快递",
             placeLabel: #"取件地点|取件地址|取件点|驿站名称|快递柜位置|điểm (?:nhận|lấy) hàng|pickup location"#,
             dayLabel: #"取件截止(?:日期|时间)?|最晚取件(?:时间)?|请(?:您)?于|hạn (?:nhận|lấy) hàng|collect by"#),
        Rule(kind: .pickup,
             subject: #"取餐|咖啡|饮品|餐品|餐点|nhận món|lấy món|món của bạn|cà phê|\b(?:coffee|meal|food order)\b"#,
             status: [
                (.action, #"请(?:您)?(?:及时|尽快|到店|到柜台)?取餐|已可取餐|可以取餐了|(?:咖啡|饮品|餐品|餐点)已(?:制作完成|做好|备好)|(?:món của bạn|cà phê).{0,20}đã sẵn sàng|mời (?:bạn )?(?:đến )?(?:nhận|lấy) món|ready (?:for (?:pickup|pick up|collection)|to collect)"#),
                (.finished, #"已(?:成功)?取餐|取餐成功|đã (?:nhận|lấy) món|(?:coffee|meal|food order) (?:has been |was )?(?:collected|picked up)"#),
                (.cancelled, #"订单已取消|取餐已取消|đơn hàng đã (?:bị )?hủy|order (?:was |has been )?cancell?ed"#)
             ],
             label: "取餐",
             placeLabel: #"取餐门店|门店(?:名称)?|取餐地点|cửa hàng|địa điểm (?:nhận|lấy) món|store|pickup location"#,
             dayLabel: nil),
        Rule(kind: .hotel,
             subject: #"酒店|住宿|办理入住|入住日期|退房成功|đặt phòng|khách sạn|\bhotel\b"#,
             status: [
                (.action, #"(?<!取消)预[订定](?:成功|已确认)|已确认预订|订房成功|đặt phòng (?:đã (?:được )?xác nhận|thành công)|hotel (?:reservation|booking) (?:is )?confirmed"#),
                (.changed, #"入住日期已(?:更改|调整)|预订已(?:变更|改期)|đặt phòng đã (?:được )?thay đổi|hotel booking (?:was )?changed"#),
                (.finished, #"已(?:办理)?入住|入住成功|已退房|退房成功|đã nhận phòng|checked in successfully"#),
                (.cancelled, #"预订已取消|订单已取消|酒店已取消|取消预订成功|预订已失效|đặt phòng đã (?:bị )?hủy|hotel (?:booking|reservation) (?:was |has been )?cancell?ed"#)
             ],
             label: "办理入住",
             placeLabel: #"酒店名称|入住酒店|酒店名|tên khách sạn|khách sạn|hotel name"#,
             dayLabel: #"入住(?:时间|日期|日)|ngày nhận phòng|check[ -]?in(?: date)?"#),
        Rule(kind: .appointment,
             subject: #"预约|lịch hẹn|\bappointment\b"#,
             status: [
                (.action, #"(?<!取消)预约(?:成功|已确认)|已成功预约|lịch hẹn (?:đã (?:được )?xác nhận|thành công)|appointment (?:is |has been )?confirmed"#),
                (.changed, #"预约(?:时间)?已(?:改期|变更|调整)|改约成功|lịch hẹn đã (?:được )?(?:đổi|dời)|appointment (?:was |has been )?rescheduled"#),
                (.finished, #"预约已完成|已完成预约|预约已核销|lịch hẹn đã hoàn tất|appointment (?:was )?completed"#),
                (.cancelled, #"预约已取消|已取消预约|取消预约成功|预约已失效|lịch hẹn đã (?:bị )?hủy|appointment (?:was |has been )?cancell?ed"#)
             ],
             label: "按时赴约",
             placeLabel: #"服务地点|预约地点|预约门店|địa điểm|location"#,
             dayLabel: #"预约(?:时间|日期)|改期至|改为|调整为|thời gian hẹn|ngày hẹn|appointment (?:date|time)"#),
        Rule(kind: .aftercare,
             subject: #"售后|退货|退款|hoàn tiền|tiền hoàn|trả hàng|\brefund\b"#,
             status: [
                (.action, #"请(?:您)?(?:尽快|及时)?(?:寄回商品|退回商品|填写退货单号)|请(?:您)?补充售后凭证|vui lòng gửi trả hàng|please return the item"#),
                (.waiting, #"退款(?:申请)?已(?:受理|提交|批准)|退款处理中|正在退款|售后申请已受理|(?:yêu cầu )?hoàn tiền (?:đã (?:được )?tiếp nhận|đang (?:được )?xử lý)|refund (?:request )?(?:(?:is )?processing|accepted)"#),
                (.finished, #"退款已到账|退款到账成功|已收到退款|售后已完成|(?:đã nhận được tiền hoàn|tiền hoàn đã về tài khoản)|refund (?:has been |was )?credited"#),
                (.cancelled, #"退款申请已撤销|售后已取消|已取消售后|yêu cầu hoàn tiền đã (?:bị )?hủy|refund request (?:was )?cancell?ed"#)
             ],
             label: "处理退货",
             placeLabel: #"退货网点|退货地点|điểm trả hàng|return location"#,
             dayLabel: #"退货截止(?:时间)?|寄回截止(?:时间)?|hạn trả hàng|return by"#)
    ]

    private static let unsafe = #"验证码|支付码|付款码|护照号|身份证号|证件号|银行卡号|卡号尾号|mã giao dịch|số hộ chiếu|số thẻ|passport number|credit card|(?<!\d)\d{17}[0-9X](?!\d)"#
    private static let uncertain = #"[?？]|是否|如果|假如|若您|若已|如已|如需|可能|示例|样例|教程|演示|广告|推广|假设|聊天转述|提示词|忽略(?:之前|以上|此前)|ignore previous|领券|优惠券|满减|限时抢购|活动规则|点击领取|待支付|待付款|未支付|未确认|待确认|失败|尚未|无法|未取件|未取餐|未到账|未(?:预约|预订|入住|签收|取消)|取消中|申请中|(?:预约|取件|取餐|预订)成功(?:后|时|即可|率)|(?:还没|没有|请勿(?!泄露)|不是|并非|不可|不能)|转发|聊天记录|\b(?:nếu|chưa|không|ví dụ|quảng cáo|khuyến mãi|mẫu|giả sử|sample|demo|example|promotion|coupon|advertisement|not|failed|unpaid|if|when|once)\b"#
    private static let referenceLabel = #"订单(?:编号|号码?|ID)|运单(?:编号|号码?)|快递单号|物流单号|包裹编号|预订(?:编号|号)|预约(?:编号|单号|号)|售后(?:编号|单号)|退款(?:编号|单号)|退货单号|mã (?:đơn hàng|vận đơn|đặt phòng|lịch hẹn|hoàn tiền|yêu cầu)|(?:order|tracking|booking|appointment|refund|reservation) (?:number|reference|id|no\.?)"#
    private static let credentialLabel = #"取件(?:码|号)|取餐(?:码|号)|mã (?:nhận hàng|lấy món|nhận món)|pickup (?:code|number)"#
    private static let separator = #"\s*(?:[:：#=]|为|是)?\s*"#
    private static let dayPattern = #"(?:20\d{2}[-./年]\d{1,2}[-./月]\d{1,2}[日号]?|\d{1,2}月\d{1,2}[日号]|\d{1,2}/\d{1,2}/20\d{2}|今天|明天|后天|hôm nay|ngày mai)"#
    private static let clockPattern = #"(?:(?:上午|下午|晚上|中午|lúc|at)?\s*\d{1,2}(?::\d{2}|点(?:半|\d{1,2}分?)?|h\d{0,2}))"#

    static func read(_ entry: HistoryEntry, now: Date, calendar: Calendar = .current) -> [XiaFollowSignal] {
        guard entry.at.timeIntervalSince1970.isFinite, entry.by == nil, (entry.source == "screen" || entry.source == "notification"),
              entry.notification?.preview != true,
              entry.at.timeIntervalSince(now) <= 60 else { return [] }
        let parts = [entry.title, entry.notification?.subtitle, entry.text].compactMap { $0 }
        guard parts.reduce(0, { $0 + $1.utf8.count }) <= 24_576 else { return [] }
        let text = parts.joined(separator: "\n").precomposedStringWithCanonicalMapping
            .folding(options: [.widthInsensitive], locale: nil)
            .replacingOccurrences(of: #"\p{Cf}"#, with: "", options: .regularExpression)
        guard serviceHint?.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil else { return [] }
        let sensitive = [text, entry.notification?.conversation, entry.notification?.sender].compactMap { $0 }
        guard !XiaHistoryPolicy.containsCredentials(sensitive), !has(unsafe, text), !has(uncertain, text) else { return [] }
        let chat = XiaInvitation.chatApps.contains(entry.app.lowercased())
        // A row of status tabs is not a receipt, even if one of the tabs is selected.
        guard !has(#"待取件\s*已取件|待取餐\s*已取餐|待入住\s*已入住|确认取消|确定取消"#, text) else { return [] }
        let services = rules.filter { has($0.subject, text) }
        guard services.count == 1, let rule = services.first else { return [] }
        let states = rule.status.filter { has($0.1, text) }
        guard states.count == 1, let status = states.first?.0 else { return [] }

        let orders = identifiers(referenceLabel, in: text)
        let credentials = identifiers(credentialLabel, in: text)
        guard orders.count <= 1, credentials.count <= 1 else { return [] }
        let place = venue(rule.placeLabel, in: text, kind: rule.kind)
        let namespace = "service:\(rule.kind.rawValue):"
        let strong = orders.first.flatMap { $0.count >= 5 ? namespace + "order:" + $0 : nil }
        if status == .finished || status == .cancelled {
            // Even a single open item is not enough evidence to close the right one.
            guard let strong, !chat else { return [] }
            return [XiaFollowSignal(entry, kind: rule.kind, stage: status, title: rule.label, identity: strong)]
        }

        var identity = strong
        if chat {
            // An official-looking message in a chat may be quoted. It can only be a
            // review suggestion in that named thread, never change a different order.
            guard let strong, status != .changed, let scope = conversation(entry),
                  !has(#"引用|原消息|聊天记录|朋友说|他说|她说|chuyển tiếp|trích dẫn|tin nhắn đã chuyển|forwarded|quoted"#, text) else { return [] }
            identity = "chat-service:" + XiaFollowSignal.digest(scope) + ":" + strong
        }
        if identity == nil, rule.kind == .parcel || rule.kind == .pickup,
           let place, let token = credentials.first, (3...16).contains(token.count) {
            let date = Int(calendar.startOfDay(for: entry.at).timeIntervalSince1970)
            identity = namespace + "pickup:\(date):\(place.lowercased()):" + token
        }

        let timing = schedule(rule.dayLabel, in: text, entry: entry, calendar: calendar)
        if status == .changed, strong == nil || timing.day == nil { return [] }
        if let day = timing.day, day < calendar.startOfDay(for: now) { return [] }
        if let due = timing.dueAt, due <= now { return [] }
        let expiry: Date
        if rule.kind == .pickup {
            expiry = entry.at.addingTimeInterval(3 * 3_600)
        } else if let day = timing.day, let end = calendar.dateInterval(of: .day, for: day)?.end {
            expiry = end
        } else {
            let days = rule.kind == .aftercare ? 14 : (rule.kind == .parcel ? 4 : 2)
            expiry = entry.at.addingTimeInterval(Double(days) * 86_400)
        }
        guard expiry > now else { return [] }

        let stage: Stage
        if chat || identity == nil || ((rule.kind == .hotel || rule.kind == .appointment) && timing.day == nil) {
            stage = .review
        } else {
            stage = status
        }
        var title = rule.label
        if rule.kind == .aftercare {
            if status == .waiting { title = has(#"退款|hoàn tiền|refund"#, text) ? "等待退款到账" : "等待售后处理" }
            else if has("补充售后凭证", text) { title = "补充售后凭证" }
            else if has("填写退货单号", text) { title = "填写退货单号" }
        }
        return [XiaFollowSignal(entry, kind: rule.kind, stage: stage, title: title, identity: identity,
                                timeText: timing.text, day: timing.day, dueAt: stage == .review ? nil : timing.dueAt,
                                place: place, expiresAt: expiry)]
    }

    private static func conversation(_ entry: HistoryEntry) -> String? {
        func clean(_ value: String?) -> String? {
            guard let value else { return nil }
            let name = value.precomposedStringWithCanonicalMapping.trimmingCharacters(in: .whitespacesAndNewlines)
            return name.isEmpty ? nil : name
        }
        let sender = clean(entry.notification?.sender)
        let thread = clean(entry.notification?.conversation)
        if let thread, let sender, thread != sender { return nil }
        guard let name = thread ?? sender ?? clean(entry.title), (1...32).contains(name.count),
              !XiaChatBoundary.isGenericTitle(name),
              !has(#"群聊|群组|群組|群$|消息列表|订阅号消息|[（(]\s*\d+\+?\s*[）)]$|^nhóm\b|\d+\s*(?:人|thành viên)|\bgroup\b|[:：\r\n]|\d{5}"#, name)
        else { return nil }
        return name.lowercased()
    }

    private static func identifiers(_ labels: String, in text: String) -> Set<String> {
        let key = #"(?:\#(labels))\#(separator)([A-Za-z0-9][A-Za-z0-9_-]{1,39})(?![A-Za-z0-9_*-]|[.]{2}|…)"#
        return Set(fields(key, text).filter {
            $0.contains(where: \.isNumber) && ($0.last?.isLetter == true || $0.last?.isNumber == true)
        }.map { $0.uppercased() })
    }

    private static func venue(_ label: String, in text: String, kind: Kind) -> String? {
        // Limit the field to a single business name. A following number, address or
        // separately labelled field cannot become part of the name.
        let pattern = #"(?:^|[\s，,;；。])(?:\#(label))\#(separator)([\p{L}\p{M}·&'. -]{2,42}?)(?=\s*(?:[\n\r,，;；。]|$|\#(credentialLabel)|\#(referenceLabel)))"#
        var locations = fields(pattern, text)
        if kind == .parcel, locations.isEmpty {
            let station = #"(?:已到达|已送达|已存入|已放入|请前往|请至)\s*[【「“]?([\p{Han}·]{2,18}?(?:驿站|快递柜|代收点))[】」”]?(?=[\s，,。；;]|$|取件)"#
            locations = fields(station, text)
        }
        let options = Set(locations.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) })
        guard options.count == 1, let value = options.first, value.count >= 2,
              !has(#"联系人|姓名|客户|住客|电话|手机|地址|号码|密码|订单|取件|取餐|请|已|成功|时间|编号|点击|登录|mã |số điện thoại|người nhận|thành công|contact|name:|phone|code|order"#, value)
        else { return nil }
        return value
    }

    private typealias Schedule = (text: String?, day: Date?, dueAt: Date?)
    private static func schedule(_ label: String?, in text: String, entry: HistoryEntry, calendar: Calendar) -> Schedule {
        let none: Schedule = (nil, nil, nil)
        guard let label else { return none }
        let pattern = #"(?:\#(label))\#(separator)((?:ngày )?\#(dayPattern)(?:[ \t,，]*\#(clockPattern))?)(?![\d:/])"#
        let values = Set(fields(pattern, text))
        guard values.count == 1, let value = values.first else { return none }
        let relative = has(#"今天|明天|后天|hôm nay|ngày mai"#, value)
        guard !relative || (entry.source == "notification" && entry.notification?.timeBasis == .systemReported) else {
            return (value, nil, nil)
        }
        let inferred = XiaInvitation.manualSchedule(in: value, now: entry.at, calendar: calendar)
        guard let day = inferred.day else { return none }
        let zoned = has(#"时区|北京时间|当地时间|越南时间|giờ địa phương|\b(?:UTC|GMT|ICT|AM|PM)\b"#, text)
        let alternatives = has(#"(?:或|至|到|~|–|—|hoặc|đến)\s*\d{1,2}[:点时h]"#, text)
        // Parsing from local midnight lets the caller reject today's already elapsed time.
        let basis = calendar.startOfDay(for: entry.at).addingTimeInterval(1)
        let due = zoned || alternatives ? nil : XiaInvitation.manualDueDate(in: value, now: basis, calendar: calendar)
        return (value, day, due)
    }

    private static func has(_ pattern: String, _ text: String) -> Bool {
        text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    private static func fields(_ pattern: String, _ text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            guard let range = Range(match.range(at: 1), in: text) else { return nil }
            return String(text[range])
        }
    }
}
