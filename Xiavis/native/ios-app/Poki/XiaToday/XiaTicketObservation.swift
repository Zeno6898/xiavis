import Foundation

/// Evidence from exactly one saved ticket. Unresolved local times are display text,
/// never absolute dates constructed in the phone's current time zone.
struct XiaTicketObservation: Sendable {
    let ticket: XiaTravelTicket
    let departureAt: Date?
    let destinationAt: Date?
    let origin: String?
    let destination: String?
    let dayKey: String?
    let isCancelled: Bool
    let zoneID: String?
    var destinationZoneID: String? = nil
    var departureText: String? = nil
    var destinationText: String? = nil

    static func read(_ entry: HistoryEntry) -> Self? {
        guard entry.source == "screen" || entry.source == "notification",
              entry.notification?.preview != true,
              let parsed = XiaTravelTicket.parse(entry) else { return nil }
        let body = parsed.body
        guard !contains(#"(?<![0-9])\d{17}[0-9X](?![0-9])|(?:护照号|证件号码?|passport(?: number)?)\s*[:：]?\s*[A-Z0-9]{7,18}\b"#, in: body),
              !contains(#"往返程|返程航班|中转换乘|第二程|第二段|多程机票|\b(?:return flight|round trip|multi-city)\b|chuyến về"#, in: body)
        else { return nil }

        let route = Route(body: body)
        guard route.starts.count <= 1, route.ends.count <= 1 else { return nil }
        let from = route.starts.first
        let to = route.ends.first
        let inferred = inferZone(from, kind: parsed.ticket.kind, body: body)
        let dates = Dictionary(grouping: hits(dayPattern, in: body), by: role)
        let departureDay = only(dates[.depart] ?? dates[.unknown] ?? [])
        let arrivalDay = only(dates[.arrive] ?? [])
        let clocks = Dictionary(grouping: hits(clockPattern, in: body), by: role)
        let paired = (clocks[.unknown] ?? []).filter { contains(dayPattern + tail, in: $0.before) }
        let start = only(clocks[.depart] ?? paired)
        let finish = only(clocks[.arrive] ?? [])
        let startZone = timeZone(near: start, inferred: inferred)
        let arrivalZone = timeZone(near: finish, inferred: inferZone(to, kind: parsed.ticket.kind, body: body))
        let day = departureDay.flatMap { Day($0, captured: entry.at, zone: startZone) }
        let startClock = start.flatMap(Clock.init)
        let endClock = finish.flatMap(Clock.init)
        let departure = day?.date(startClock, zone: startZone)
        let nextDay = finish.map {
            contains(#"^\s*(?:\+1(?:天)?(?!\d)|次日|翌日|next day)"#, in: $0.after) ||
                contains(#"(?:次日|翌日|next day)\s*(?:到达|抵达|arrival)?\s*[:：]?\s*$"#, in: $0.before)
        } ?? false
        let arrival: Date?
        if let arrivalDay {
            let dated = Day(arrivalDay, captured: entry.at, zone: arrivalZone)
            arrival = dated?.date(endClock, zone: arrivalZone)
        } else if dates[.arrive] == nil {
            arrival = day?.date(endClock, zone: arrivalZone, nextDay: nextDay)
        } else {
            arrival = nil
        }
        var destinationAt: Date?
        if let departure, let arrival, arrival > departure, arrival.timeIntervalSince(departure) < 48 * 3_600 {
            destinationAt = arrival
        }
        return Self(ticket: parsed.ticket, departureAt: departure, destinationAt: destinationAt,
                    origin: from, destination: to, dayKey: day?.key, isCancelled: parsed.cancelled,
                    zoneID: startZone, destinationZoneID: arrivalZone, departureText: startClock?.text,
                    destinationText: endClock?.text)
    }

    private static let dayPattern = #"(?<!\d)(?:(20\d{2})\s*[-./年]\s*(\d{1,2})\s*[-./月]\s*(\d{1,2})(?:日|号)?|(\d{1,2})\s*月\s*(\d{1,2})\s*[日号]|(\d{1,2})/(\d{1,2})/(20\d{2})|(\d{1,2})[ -]([A-Za-z]{3,9})[ -](20\d{2})|([A-Za-z]{3,9}) (\d{1,2}),? (20\d{2}))(?!\d)"#
    private static let clockPattern = #"(?<![+\-:\d])(\d{1,2})\s*[:时点]\s*(\d{2})(?:分)?(?![\d:])(?:\s*(AM|PM)\b)?"#
    private static let departurePattern = #"(?:乘车|出发|发车|开车|始发|起飞|预计起飞|离站)(?:时间|日期|日)?|\b(?:departure|departs?|departing)(?: date| time)?\b|(?:ngày |giờ )?(?:khởi hành|cất cánh)"#
    private static let arrivalPattern = #"(?:到达|抵达|到站|降落)(?:时间|日期|日)?|\b(?:arrival|arrives?|arriving)(?: date| time)?\b|(?:ngày |giờ )?(?:đến|hạ cánh)"#
    private static let excludedPattern = #"支付|付款|订票|出票|预订|下单|交易|购买|退款|退票|登机|检票|截止|订单创建|\b(?:booked|booking|issued|ordered|boarding|payment|purchase|check.in|gate closes?|deadline|paid|refunded)\b|ngày đặt vé|thanh toán|lên máy bay"#
    private static let tail = #"\s*[:：,，]?\s*(?:[(（]?(?:星期|周)[一二三四五六日天][）)]?\s*)?$"#
    private static let chinaZone = #"(?:北京时间|中国(?:当地)?时间|上海时间|(?:UTC|GMT)\s*\+0?8(?::?00)?(?!\d))"#
    private static let vietnamZone = #"(?:越南(?:当地)?时间|河内时间|胡志明市?时间|giờ Việt Nam|\bICT\b|(?:UTC|GMT)\s*\+0?7(?::?00)?(?!\d))"#
    private static let shanghai = "Asia/Shanghai"
    private static let vietnam = "Asia/Ho_Chi_Minh"

    private enum Role: Hashable { case depart, arrive, ignored, unknown }

    private static func role(of hit: Hit) -> Role {
        // Strip the companion date or time, so "起飞 2026-12-13 18:25" has one semantic role.
        let stripped = hit.before.replacingOccurrences(
            of: "(?:\(dayPattern)|\(clockPattern)|\(chinaZone)|\(vietnamZone))" + tail,
            with: " ", options: [.regularExpression, .caseInsensitive])
        if contains("(?:" + excludedPattern + #")(?:时间|日期| time| date| on| at)?"# + tail, in: stripped) { return .ignored }
        if contains("(?:" + departurePattern + ")" + tail, in: stripped) { return .depart }
        if contains("(?:" + arrivalPattern + ")" + tail, in: stripped) { return .arrive }
        if contains(#"^\s*(?:开(?!票)|发车|出发|起飞)(?!时间|日期|\s*[:：]?\s*\d{1,2}:)"#, in: hit.after) { return .depart }
        if contains(#"^\s*(?:抵达|到达|到站|到)(?!时间|日期|\s*[:：]?\s*\d{1,2}:)"#, in: hit.after) { return .arrive }
        return .unknown
    }

    private static func timeZone(near hit: Hit?, inferred: String?) -> String? {
        guard let hit else { return inferred }
        let zh = contains(#"^\s*[(（]?\s*"# + chinaZone, in: hit.after) || contains(chinaZone + tail, in: hit.before)
        let vi = contains(#"^\s*[(（]?\s*"# + vietnamZone, in: hit.after) || contains(vietnamZone + tail, in: hit.before)
        if zh || vi { return zh == vi ? nil : (zh ? shanghai : vietnam) }
        return inferred
    }

    private static func inferZone(_ place: String?, kind: XiaTravelTicket.Kind, body: String) -> String? {
        if let place {
            if contains(#"^(?:CAN|SZX|PEK|PKX|SHA|PVG|NNG|KMG|TFU|CTU|HGH|CKG|XMN|XIY)$|^(?:广州|深圳|北京|上海|成都|杭州|南宁|厦门|西安|重庆|昆明)|Guangzhou|Beijing|Shanghai|Shenzhen"#, in: place) { return shanghai }
            if contains(#"^(?:HAN|SGN|DAD|PQC|CXR|HPH|HUI|VDO|VCA)$|河内|胡志明|内排|新山一|岘港|芽庄|富国岛|Hà Nội|Hanoi|Nội Bài|Ho Chi Minh|Hồ Chí Minh|Đà Nẵng|Tân Sơn Nhất"#, in: place) { return vietnam }
        }
        guard kind == .rail else { return nil }
        if contains(#"铁路12306|12306|高铁|动车|车次\s*[:：]?\s*[GDC]\d|[GDC]\d{1,5}次"#, in: body) { return shanghai }
        if contains(#"mã tàu|đường sắt Việt Nam"#, in: body) { return vietnam }
        return nil
    }

    private struct Clock {
        let hour: Int
        let minute: Int
        var text: String { String(format: "%02d:%02d", hour, minute) }

        init?(_ hit: Hit) {
            guard var hour = Int(hit[1]), let minute = Int(hit[2]), minute < 60 else { return nil }
            if !hit[3].isEmpty {
                guard (1...12).contains(hour) else { return nil }
                hour = hour % 12 + (hit[3].uppercased() == "PM" ? 12 : 0)
            }
            guard hour < 24 else { return nil }
            self.hour = hour
            self.minute = minute
        }
    }

    private struct Day {
        let year: Int
        let month: Int
        let day: Int
        var key: String { String(format: "%04d-%02d-%02d", year, month, day) }

        init?(_ hit: Hit, captured: Date, zone: String?) {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = zone.flatMap { TimeZone(identifier: $0) } ?? TimeZone(secondsFromGMT: 0)!
            let yr: Int?, mo: Int?, dy: Int?
            if !hit[1].isEmpty {
                (yr, mo, dy) = (Int(hit[1]), Int(hit[2]), Int(hit[3]))
            } else if !hit[4].isEmpty {
                let rollover = calendar.component(.month, from: captured) == 12 && Int(hit[4]) == 1
                (yr, mo, dy) = (calendar.component(.year, from: captured) + (rollover ? 1 : 0), Int(hit[4]), Int(hit[5]))
            } else if !hit[6].isEmpty {
                // dd/mm for Vietnamese receipts. Do not reverse an ambiguous US-format booking.
                guard (Int(hit[6]) ?? 0) > 12 || contains(#"ngày|khởi hành|cất cánh|đến|tàu|vé|chuyến bay"#, in: hit.before)
                else { return nil }
                (yr, mo, dy) = (Int(hit[8]), Int(hit[7]), Int(hit[6]))
            } else {
                let monthFirst = !hit[12].isEmpty
                let label = monthFirst ? hit[12] : hit[10]
                let names = ["january", "february", "march", "april", "may", "june",
                             "july", "august", "september", "october", "november", "december"]
                let number = names.firstIndex { $0 == label.lowercased() || String($0.prefix(3)) == label.lowercased() }
                yr = Int(monthFirst ? hit[14] : hit[11])
                dy = Int(monthFirst ? hit[13] : hit[9])
                mo = number.map { $0 + 1 }
            }
            guard let yr, let mo, let dy,
                  let value = calendar.date(from: DateComponents(year: yr, month: mo, day: dy)),
                  calendar.component(.year, from: value) == yr, calendar.component(.month, from: value) == mo,
                  calendar.component(.day, from: value) == dy else { return nil }
            (self.year, self.month, self.day) = (yr, mo, dy)
        }

        func date(_ clock: Clock?, zone: String?, nextDay: Bool = false) -> Date? {
            guard let clock, let zone, let tz = TimeZone(identifier: zone) else { return nil }
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = tz
            let parts = DateComponents(year: year, month: month, day: day, hour: clock.hour, minute: clock.minute)
            guard let date = calendar.date(from: parts) else { return nil }
            return nextDay ? calendar.date(byAdding: .day, value: 1, to: date) : date
        }
    }

    private struct Route {
        var starts: Set<String> = []
        var ends: Set<String> = []

        init(body: String) {
            let from = #"(?:出发站|发站|出发地|始发站|上车站|起点站|起飞机场|出发机场|\bfrom\b|\borigin\b|departure (?:airport|station)|ga đi|điểm đi|sân bay đi)"#
            let to = #"(?:到达站|到站|目的地|到达地|终点站|下车站|到达机场|抵达机场|\bto\b|\bdestination\b|arrival (?:airport|station)|ga đến|điểm đến|sân bay đến)"#
            let name = #"([\p{L}\p{M}][\p{L}\p{M} ’'.]{1,44}?)"#
            let stop = #"(?=\s*(?:[\n\r,，;；|。()（）\d]|$|→|->|—|开往|至|-|\#(from)|\#(to)|\#(departurePattern)|\#(arrivalPattern)|航班|车次|座位|检票口|登机口|航站楼|terminal|gate|flight|seat))"#
            let label = #"\s*[:：]?\s*"#
            func station(_ text: String) -> String? {
                let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard value.count >= 2, !contains(#"姓名|旅客|乘客|乘车人|订单|出票|时间|日期|支付|座位|退票|成功|通知|取消|车次|航班|证件|未定|待定|^(?:TBD|unknown|N\.A\.)$|\b(?:passenger|issued|confirmed|booking|name|ticket|refund|payment|order|reservation)\b"#, in: value)
                else { return nil }
                return value
            }
            for item in hits(from + label + name + stop, in: body) {
                if let value = station(item[1]) { starts.insert(value) }
            }
            for item in hits(to + label + name + stop, in: body) {
                if let value = station(item[1]) { ends.insert(value) }
            }
            if starts.isEmpty && ends.isEmpty {
                for pair in hits(name + #"[ \t]*(?:→|->|—|开往|至|－|-)[ \t]*"# + name + stop, in: body) {
                    if let first = station(pair[1]), let second = station(pair[2]) {
                        starts.insert(first)
                        ends.insert(second)
                    }
                }
            }
            if starts.isEmpty {
                for item in hits(#"([\p{Han}]{1,12}站)\s*\d{1,2}:\d{2}\s*(?:开|出发)"#, in: body) {
                    if let value = station(item[1]) { starts.insert(value) }
                }
            }
            if ends.isEmpty {
                for item in hits(#"([\p{Han}]{1,12}站)\s*\d{1,2}:\d{2}\s*(?:到|抵达)"#, in: body) {
                    if let value = station(item[1]) { ends.insert(value) }
                }
            }
        }
    }

    private struct Hit {
        let parts: [String]
        let before: String
        let after: String
        subscript(_ i: Int) -> String { parts[i] }
    }

    private static func only(_ values: [Hit]) -> Hit? {
        guard let first = values.first, values.allSatisfy({ $0[0] == first[0] }) else { return nil }
        return first
    }

    private static func hits(_ pattern: String, in text: String) -> [Hit] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            guard let span = Range(match.range, in: text) else { return nil }
            let parts = (0..<match.numberOfRanges).map { index in
                Range(match.range(at: index), in: text).map { String(text[$0]) } ?? ""
            }
            return Hit(parts: parts, before: String(text[..<span.lowerBound].suffix(64)),
                       after: String(text[span.upperBound...].prefix(44)))
        }
    }

    private static func contains(_ pattern: String, in text: String) -> Bool {
        text.range(of: pattern, options: [.caseInsensitive, .regularExpression]) != nil
    }
}
