import Foundation

struct XiaInvitation: Identifiable, Codable, Equatable, Sendable {
    let id: String
    let matchKey: String
    let title: String
    let place: String?
    var address: String? = nil
    var scheduleDay: Date? = nil
    var context: Context? = nil
    let timeText: String
    let dueAt: Date?
    let observedAt: Date
    let expiresAt: Date
    let evidence: XiaTodayEvidence
    let confirmed: Bool
    // Older versions keyed a named venue without the app or conversation.
    // Only compare this key after checking the original conversation or evidence.
    var legacyID: String? = nil

    var scheduleDateUnverified: Bool { scheduleDay == nil && dueAt == nil && !timeText.isEmpty }

    enum Period: String, Codable, Equatable, Sendable {
        case morning, noon, afternoon, evening, overnight

        func contains(_ hour: Int) -> Bool {
            switch self {
            case .morning: (5..<12).contains(hour)
            case .noon: (11...14).contains(hour)
            case .afternoon: (12..<19).contains(hour)
            case .evening: (17...23).contains(hour)
            case .overnight: (0..<6).contains(hour)
            }
        }
    }

    struct Context: Codable, Equatable, Sendable {
        let app: String
        let thread: String
        let kind: String
        let observedAt: Date
        /// A relative phrase on an old screen is only a clue for matching, never a date to schedule.
        let dayHint: Date?
        let placeKey: String?
        let timeZone: String
        let period: Period?
        let hour: Int?
        let minute: Int?
        // Preserve Vietnamese accents and punctuation. Older contexts have only
        // the folded thread name, so an old record can still match its own source.
        var threadLabel: String? = nil

        func sameConversation(as other: Context) -> Bool {
            guard app == other.app, thread == other.thread else { return false }
            if let threadLabel, let otherLabel = other.threadLabel { return threadLabel == otherLabel }
            return true
        }

        func matches(_ other: Context) -> Bool {
            guard sameConversation(as: other), kind == other.kind, timeZone == other.timeZone,
                  abs(observedAt.timeIntervalSince(other.observedAt)) < 12 * 3_600 else { return false }
            if let dayHint, let otherDay = other.dayHint, dayHint != otherDay { return false }
            if let placeKey, let otherPlace = other.placeKey, placeKey != otherPlace { return false }
            if let hour, let otherHour = other.hour, (hour != otherHour || minute != other.minute) { return false }
            if let period, let otherHour = other.hour, !period.contains(otherHour) { return false }
            if let otherPeriod = other.period, let hour, !otherPeriod.contains(hour) { return false }
            if let period, let otherPeriod = other.period, hour == nil, other.hour == nil, period != otherPeriod { return false }
            if dayHint != nil, other.dayHint != nil { return true }
            let sameVenue = placeKey != nil && placeKey == other.placeKey
            let samePeriod = period != nil && period == other.period
            let clockFitsPeriod = (period != nil && other.hour != nil) || (other.period != nil && hour != nil)
            return sameVenue || samePeriod || clockFitsPeriod
        }

        func exactTime(on day: Date) -> Date? {
            guard let hour, let minute, let zone = TimeZone(identifier: timeZone) else { return nil }
            var calendar = Calendar.current
            calendar.timeZone = zone
            return XiaInvitation.exactDate(on: day, hour: hour, minute: minute, calendar: calendar)
        }
    }

    static let chatApps: Set<String> = ["com.tencent.xin", "vn.com.vng.zingalo"]

    private static let meal = #"一起吃饭|约(?:个|你|上你)?饭|聚餐|吃[早午晚]?饭|吃(?:早餐|午餐|晚餐)|(?:ăn|đi ăn)\s+(?:cơm|sáng|trưa|tối)|dùng bữa"#
    private static let meeting = #"碰面|见个面|见面|会面|开会|面谈|gặp(?: mặt| nhau| bạn)?|hẹn(?: gặp)?|họp"#
    private static let settled = #"就这么定|就这样定|已经约好|已约好|已经确认|已确认|时间地点都定了|说好了|已经定好|已经订好|约好了|定好了|đã chốt|đã hẹn|đã thống nhất|thống nhất rồi"#
    private static let unsettled = #"(?<!已)(?:暂定|待定|待确认)|还没(?:确定|定好|确认)|没(?:有)?(?:确认|约好|定好)|不确定|可能|或者|改期|改到|推迟|取消|不过去了|不去了|几点|哪天|哪里|要不要|能不能|行不行|可以吗|可以么|[吗嘛么][？?]?$|chưa chốt|chưa xác nhận|hủy|huỷ|dời|đổi (?:lịch|giờ|sang)|hay là|được không|(?:không|nhé)\s*[?？]?$"#
    private static let invalid = #"取消|不过去了|不去了|不见了|不约了|改期|改到|推迟|已结束|hủy|huỷ|không đi|dời|đổi (?:lịch|giờ|sang)"#
    private static let explicitDay = #"(?<![A-Za-z\d/])(?:(\d{4})[-/.])?(\d{1,2})[-/.](\d{1,2})(?![\d/])|(?:(\d{4})年)?\s*(\d{1,2})月\s*(\d{1,2})[日号]|(?:ngày\s+)?(\d{1,2})\s*tháng\s*(\d{1,2})(?:\s*năm\s*(\d{4}))?"#
    private static let relativeDay = #"今天|今晚|明天|明晚|后天|後天|hôm nay|tối nay|ngày mai|tối mai|ngày kia"#
    private static let weekday = #"(?:星期|礼拜|禮拜|周|週)([一二三四五六日天])|\bthứ\s+(hai|ba|tư|năm|sáu|bảy)\b|\b(chủ nhật)\b"#
    private static let period = #"凌晨|早上|上午|中午|下午|傍晚|晚上|今晚|明晚|(?<!\p{L})(?:buổi\s+)?(?:sáng|trưa|chiều|tối)(?!\p{L})"#
    private static let clock = #"(?<![\d/A-Za-z])([0-9]{1,2}|[零〇一二两兩三四五六七八九十]{1,3})\s*(?:([:：])\s*([0-9]{2})(?!\d)|(?:点|點|时|時|giờ|h)\s*([0-9]{1,2}|半)?(?:\s*分)?)(?![\d/])"#
    private static let placeStart = #"地\s*点\s*(?:[：:]|是|为)?\s*|餐厅\s*[：:]\s*|在\s*|去\s*|(?<!\p{L})(?:địa điểm\s*(?:[：:]|là)?\s*|(?:ở|tại)\s+)"#
    private static let addressStart = #"地址\s*(?:[：:]|是|为)\s*|(?<!\p{L})địa chỉ\s*(?:[：:]|là)\s*"#
    private static let placeEnd = #"[\n，,。！？!?；;]|(?:一起)?吃[早午晚]?[饭飯]|吃(?:早餐|午餐|晚餐)|见面|碰面|集合|等你|吧\s*$|行吗|可以吗|好吗|可以么|\s+(?:ăn\s+(?:cơm|sáng|trưa|tối)|gặp|nhé|nha|được không|đã chốt)\b|就这么定|就这样定|已经约好|已约好|已经确认|已确认|(?:时间|地点|地址)\s*[：:]|\s+(?:địa điểm|địa chỉ|thời gian)\s*[：:]"#

    static func mayContainInvite(in text: String) -> Bool {
        has(meal, in: text) || has(meeting, in: text)
    }

    struct Summary: Equatable, Sendable {
        let kind: String
        let place: String?
        let address: String?
        let timeText: String
        let dueAt: Date?
        let day: Date?
    }

    private struct Observed {
        let summary: Summary
        let dayText: String
        let dayHint: Date?
        let period: Period?
        let hour: Int?
        let minute: Int?
        let clockKey: String
        let accepted: Bool
    }

    static func summaries(title: String, text: String, observedAt: Date, fromNotification: Bool,
                          reliableRelativeDate: Bool, calendar: Calendar = .current) -> [Summary] {
        observed(title: title, text: text, at: observedAt, notification: fromNotification,
                 reliableRelativeDate: reliableRelativeDate, calendar: calendar).map(\.summary)
    }

    static func manualSchedule(in title: String, now: Date = .now, calendar: Calendar = .current) -> (day: Date?, text: String?) {
        let day = statedDay(in: title, anchor: now, reliableRelativeDate: true, calendar: calendar)
        guard !day.invalid else { return (nil, nil) }
        let clock = statedClock(in: title)
        let phrase = periodPhrase(in: title)
        let text = statedTimeText(day: day.text, clock: clock?.text ?? phrase ?? "", leadingPeriod: clock?.leadingPeriod ?? phrase)
        return (day.date.map { calendar.startOfDay(for: $0) } ?? (phrase == nil ? nil : calendar.startOfDay(for: now)),
                text.isEmpty ? nil : text)
    }

    static func read(_ entry: HistoryEntry, now: Date, calendar: Calendar = .current) -> [Self] {
        let notification = entry.source == "notification"
        let reliableRelativeDate = notification && entry.notification?.timeBasis == .systemReported
        let sourceName = displayName(entry, isNotification: notification)
        let app = entry.app.lowercased()
        let thread = sourceName.map(normalize)
        let threadLabel = sourceName.map {
            $0.folding(options: [.caseInsensitive, .widthInsensitive], locale: nil)
                .precomposedStringWithCanonicalMapping.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
        // Length prefix keeps even a literal "|" in a chat name unambiguous.
        let conversation = threadLabel.map { "chat:\($0.utf8.count):\($0)" } ?? "record:\(entry.source):\(entry.id)"
        let evidence: XiaTodayEvidence = notification
            ? .notification(entryID: entry.id, appBundleID: entry.app, at: entry.at)
            : .history(entryID: entry.id, appBundleID: entry.app, at: entry.at)
        return observed(title: entry.title, text: entry.text, at: entry.at, notification: notification,
                        reliableRelativeDate: reliableRelativeDate, calendar: calendar).compactMap { observation in
            let summary = observation.summary
            let duration: TimeInterval = 86_400
            if let dueAt = summary.dueAt {
                guard dueAt > now, dueAt.timeIntervalSince(now) < 90 * duration else { return nil }
            } else if let day = summary.day {
                guard (calendar.dateInterval(of: .day, for: day)?.end ?? day) > now,
                      day.timeIntervalSince(now) < 90 * duration else { return nil }
            } else {
                guard now.timeIntervalSince(entry.at) < 2 * duration else { return nil }
            }
            let placeKey = normalize(summary.place ?? summary.address ?? "")
            let scope = "\(summary.kind)|\(app)|\(conversation)|\(placeKey)"
            let legacyScope = placeKey.isEmpty ? app + "|" + (thread ?? "") : placeKey
            let event = summary.dueAt.map { String(Int($0.timeIntervalSince1970 / 60)) }
                ?? "\(observation.clockKey)|\(calendar.startOfDay(for: summary.day ?? entry.at).timeIntervalSince1970)|\(normalize(observation.dayText))"
            let matchKey = "\(scope)|\(observation.clockKey)"
            let id = "\(scope)|\(event)"
            let legacyID = "\(summary.kind)|\(legacyScope)|\(event)"
            // A preview or a page with no identifiable chat needs the owner's review.
            let confirmed = observation.accepted && entry.notification?.preview != true && sourceName != nil
            let title = sourceName.map { "和\($0)\(summary.kind)" } ?? summary.kind
            let dayEnd = summary.day.flatMap { calendar.dateInterval(of: .day, for: $0)?.end }
            let context = thread.map { name in
                Context(app: app, thread: name, kind: summary.kind, observedAt: entry.at,
                        dayHint: observation.dayHint, placeKey: placeKey.isEmpty ? nil : placeKey,
                        timeZone: calendar.timeZone.identifier, period: observation.period,
                        hour: observation.hour, minute: observation.minute, threadLabel: threadLabel)
            }
            return Self(id: id, matchKey: matchKey, title: title, place: summary.place, address: summary.address,
                        scheduleDay: summary.day, context: context, timeText: summary.timeText,
                        dueAt: summary.dueAt, observedAt: entry.at, expiresAt: summary.dueAt ?? dayEnd ?? entry.at.addingTimeInterval(2 * duration),
                        evidence: evidence, confirmed: confirmed, legacyID: legacyID)
        }
    }

    private static func observed(title: String, text rawText: String, at: Date, notification: Bool,
                                 reliableRelativeDate: Bool, calendar: Calendar) -> [Observed] {
        let text = String(rawText.prefix(8_192)).precomposedStringWithCanonicalMapping.folding(options: .widthInsensitive, locale: nil)
        guard mayContainInvite(in: text), !XiaHistoryPolicy.containsCredentials([title, text]) else { return [] }
        let screenHasChange = !notification && has(invalid, in: text)
        return messageSegments(text, notification: notification).compactMap { message in
            guard mayContainInvite(in: message), !has(invalid, in: message) else { return nil }
            let time = statedClock(in: message)
            if time == nil && has(clock, in: message) { return nil } // Multiple or malformed exact times.
            let day = statedDay(in: message, anchor: at, reliableRelativeDate: reliableRelativeDate, calendar: calendar)
            guard !day.invalid else { return nil }
            let phrase = periodPhrase(in: message)
            guard !day.text.isEmpty || time != nil || phrase != nil else { return nil }
            let dueAt = day.date.flatMap { date in
                guard let time, let hour = time.hour else { return nil as Date? }
                return exactDate(on: date, hour: hour, minute: time.minute, calendar: calendar)
            }
            let kind = has(meal, in: message) ? "吃饭" : "见面"
            let timeText = statedTimeText(day: day.text, clock: time?.text ?? phrase ?? "", leadingPeriod: time?.leadingPeriod ?? phrase)
            let summary = Summary(kind: kind, place: explicitPlace(in: message), address: explicitAddress(in: message),
                                  timeText: timeText, dueAt: dueAt, day: day.date.map { calendar.startOfDay(for: $0) })
            let accepted = !screenHasChange && !has(unsettled, in: message) && has(settled, in: message)
            let dayHint = day.date ?? statedDay(in: message, anchor: at, reliableRelativeDate: true, calendar: calendar).date
            let period = periodKind(phrase)
            let clockKey = time.map { "\($0.hour ?? $0.statedHour):\($0.minute)" } ?? period?.rawValue ?? normalize(day.text)
            return Observed(summary: summary, dayText: day.text, dayHint: dayHint.map { calendar.startOfDay(for: $0) },
                            period: period, hour: time?.hour, minute: time?.minute, clockKey: clockKey, accepted: accepted)
        }
    }

    private static func messageSegments(_ text: String, notification: Bool) -> [String] {
        let lines = text.split(whereSeparator: \.isNewline).map { String($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if notification || lines.count == 1 { return [String(text.prefix(1_600))] }
        // Keep each visible chat message separate. Only join clearly labelled field lines.
        return lines.indices.compactMap { index in
            let line = lines[index]
            guard mayContainInvite(in: line) else { return nil }
            let fields = lines.dropFirst(index + 1).prefix(3).prefix {
                has(#"^(?:时间|地点|地址|餐厅|thời gian|địa điểm|địa chỉ)\s*[：:]"#, in: $0)
            }
            return ([line] + Array(fields)).joined(separator: "\n")
        }
    }

    private static func explicitPlace(in text: String) -> String? {
        let starts = matches(placeStart, in: text)
        let choices: [String] = starts.compactMap { start in
            guard let startRange = Range(start.range, in: text) else { return nil }
            let tail = String(text[startRange.upperBound...])
            let end = matches(placeEnd, in: tail).first.flatMap { Range($0.range, in: tail)?.lowerBound } ?? tail.endIndex
            let place = String(tail[..<end]).trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "《》「」『』\"' .:")))
            let generic = ["那里", "那边", "这里", "这边", "老地方", "餐厅", "饭店", "附近", "公司附近", "家里", "nhà hàng", "quán", "chỗ cũ", "ở đó", "đó", "đây"]
            guard (2...80).contains(place.count), place.contains(where: \.isLetter),
                  !generic.contains(place.lowercased()), !has(clock, in: place),
                  !place.hasPrefix("哪"), !place.hasPrefix("什么") else { return nil }
            return place
        }
        guard let first = choices.first, choices.allSatisfy({ normalize($0) == normalize(first) }) else { return nil }
        return first
    }

    private static func explicitAddress(in text: String) -> String? {
        let candidates = matches(addressStart, in: text).compactMap { match -> String? in
            guard let range = Range(match.range, in: text) else { return nil }
            let tail = String(text[range.upperBound...])
            let end = matches(placeEnd, in: tail).first.flatMap { Range($0.range, in: tail)?.lowerBound } ?? tail.endIndex
            let address = String(tail[..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
            return (2...180).contains(address.count) ? address : nil
        }
        guard let first = candidates.first, candidates.allSatisfy({ normalize($0) == normalize(first) }) else { return nil }
        return first
    }

    private static func periodPhrase(in text: String) -> String? {
        let options = matches(period, in: text).compactMap { match -> String? in
            guard let range = Range(match.range, in: text) else { return nil }
            let before = String(text[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            // Vietnamese "ăn tối" describes dinner. A separate "tối nay" is a stated time.
            guard before != "ăn", !before.hasSuffix(" ăn") else { return nil }
            return String(text[range])
        }
        guard let first = options.first, options.allSatisfy({ periodKind($0) == periodKind(first) }) else { return nil }
        return first
    }

    private static func periodKind(_ value: String?) -> Period? {
        guard let value = value?.lowercased() else { return nil }
        if value.contains("凌晨") { return .overnight }
        if ["早上", "上午", "sáng"].contains(where: { value.contains($0) }) { return .morning }
        if ["中午", "trưa"].contains(where: { value.contains($0) }) { return .noon }
        if ["下午", "chiều"].contains(where: { value.contains($0) }) { return .afternoon }
        if ["傍晚", "晚上", "今晚", "明晚", "tối"].contains(where: { value.contains($0) }) { return .evening }
        return nil
    }

    private static func statedTimeText(day: String, clock: String, leadingPeriod: String?) -> String {
        let day = day.trimmingCharacters(in: .whitespacesAndNewlines)
        let clock = clock.trimmingCharacters(in: .whitespacesAndNewlines)
        if clock.isEmpty { return day }
        guard !day.isEmpty, !clock.localizedCaseInsensitiveContains(day) else { return clock }
        let repeatedPrefix = leadingPeriod.flatMap { period in
            day.localizedCaseInsensitiveContains(period) ? clock.range(of: period, options: [.anchored, .caseInsensitive]) : nil
        }
        let rest = repeatedPrefix.map { String(clock[$0.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines) } ?? clock
        return rest.isEmpty ? day : "\(day) \(rest)"
    }

    private static func statedClock(in text: String) -> (hour: Int?, statedHour: Int, minute: Int, text: String, leadingPeriod: String?)? {
        let readings = matches(clock, in: text).compactMap { match -> (Int?, Int, Int, String, String?)? in
            guard let range = Range(match.range, in: text), let raw = group(match, 1, in: text), let hour = number(raw), (0...23).contains(hour) else { return nil }
            let minuteText = group(match, 3, in: text) ?? group(match, 4, in: text)
            let minute = minuteText == "半" ? 30 : minuteText.flatMap(Int.init) ?? 0
            guard (0...59).contains(minute) else { return nil }
            let prefix = String(text[..<range.lowerBound].suffix(12))
            let suffix = String(text[range.upperBound...].prefix(9))
            let before = matches(period, in: prefix).last.flatMap { Range($0.range, in: prefix).map { String(prefix[$0]) } }
            let after = matches(#"^\s*(?:sáng|trưa|chiều|tối)(?!\p{L})"#, in: suffix).first
                .flatMap { Range($0.range, in: suffix).map { String(suffix[$0]).trimmingCharacters(in: .whitespaces) } }
            let period = (after ?? before)?.lowercased()
            let afternoon = period.map { part in ["下午", "傍晚", "晚上", "今晚", "明晚", "chiều", "tối"].contains { part.contains($0) } } ?? false
            let morning = period.map { part in ["凌晨", "早上", "上午", "sáng"].contains { part.contains($0) } } ?? false
            let noon = period.map { part in ["中午", "trưa"].contains { part.contains($0) } } ?? false
            let definite = hour > 12 || hour == 0 || raw.hasPrefix("0") || group(match, 2, in: text) != nil && raw.count == 2
            var resolved: Int?
            if afternoon, (1...12).contains(hour) { resolved = hour % 12 + 12 }
            else if morning, (1...12).contains(hour) { resolved = hour % 12 }
            else if noon, hour == 12 || hour == 1 { resolved = hour == 12 ? 12 : 13 }
            else if definite, !morning { resolved = hour }
            let phrase = [before, String(text[range]), after].compactMap { $0 }.joined(separator: " ")
            return (resolved, hour, minute, phrase, before)
        }
        guard let first = readings.first, readings.allSatisfy({ $0.0 == first.0 && $0.1 == first.1 && $0.2 == first.2 }) else { return nil }
        return first
    }

    private static func statedDay(in text: String, anchor: Date, reliableRelativeDate: Bool,
                                  calendar: Calendar) -> (date: Date?, text: String, invalid: Bool) {
        let dates = matches(explicitDay, in: text)
        let relative = matches(relativeDay, in: text).compactMap { Range($0.range, in: text).map { String(text[$0]) } }
        let weekdays = matches(weekday, in: text)
        guard dates.count <= 1, Set(relative.map { $0.lowercased() }).count <= 1, weekdays.count <= 1, dates.isEmpty || relative.isEmpty else { return (nil, "", true) }

        if let match = dates.first, let range = Range(match.range, in: text) {
            let parsedMonth: Int?
            let parsedDay: Int?
            let parsedYear: Int?
            if let first = group(match, 2, in: text).flatMap(Int.init), let second = group(match, 3, in: text).flatMap(Int.init) {
                parsedYear = group(match, 1, in: text).flatMap(Int.init)
                let slashDate = parsedYear == nil && text[range].contains("/")
                parsedMonth = slashDate ? second : first
                parsedDay = slashDate ? first : second
            } else {
                parsedYear = (group(match, 4, in: text) ?? group(match, 9, in: text)).flatMap(Int.init)
                parsedMonth = (group(match, 5, in: text) ?? group(match, 8, in: text)).flatMap(Int.init)
                parsedDay = (group(match, 6, in: text) ?? group(match, 7, in: text)).flatMap(Int.init)
            }
            guard let month = parsedMonth, let day = parsedDay, (1...12).contains(month), (1...31).contains(day) else { return (nil, "", true) }
            let year = parsedYear ?? calendar.component(.year, from: anchor)
            func date(in year: Int) -> Date? {
                guard let date = calendar.date(from: DateComponents(year: year, month: month, day: day)),
                      calendar.component(.month, from: date) == month, calendar.component(.day, from: date) == day else { return nil }
                return date
            }
            var dated = date(in: year)
            if parsedYear == nil, let value = dated, value < calendar.startOfDay(for: anchor),
               month < calendar.component(.month, from: anchor), calendar.component(.month, from: anchor) >= 11, month <= 2 {
                dated = date(in: year + 1)
            }
            if let value = dated, let explicitWeekday = weekdays.first.flatMap({ weekdayValue($0, in: text) }),
               calendar.component(.weekday, from: value) != explicitWeekday { return (nil, "", true) }
            return (dated, String(text[range]), dated == nil)
        }

        if let phrase = relative.first {
            let word = phrase.lowercased()
            let tomorrow = ["明天", "明晚", "ngày mai", "tối mai"]
            let dayAfter = ["后天", "後天", "ngày kia"]
            let offset = tomorrow.contains(word) ? 1 : dayAfter.contains(word) ? 2 : 0
            let date = reliableRelativeDate ? calendar.date(byAdding: .day, value: offset, to: anchor) : nil
            if let date, let explicitWeekday = weekdays.first.flatMap({ weekdayValue($0, in: text) }),
               calendar.component(.weekday, from: date) != explicitWeekday { return (nil, "", true) }
            return (date, phrase, false)
        }
        if let match = weekdays.first, let range = Range(match.range, in: text), let target = weekdayValue(match, in: text) {
            let elapsed = (target - calendar.component(.weekday, from: anchor) + 7) % 7
            let date = reliableRelativeDate ? calendar.date(byAdding: .day, value: elapsed, to: anchor) : nil
            return (date, String(text[range]), false)
        }
        return (nil, "", false)
    }

    private static func weekdayValue(_ match: NSTextCheckingResult, in text: String) -> Int? {
        let values = ["日": 1, "天": 1, "chủ nhật": 1, "一": 2, "hai": 2, "二": 3, "ba": 3, "三": 4, "tư": 4,
                      "四": 5, "năm": 5, "五": 6, "sáu": 6, "六": 7, "bảy": 7]
        return (group(match, 1, in: text) ?? group(match, 2, in: text) ?? group(match, 3, in: text))
            .flatMap { values[$0.lowercased()] }
    }

    private static func exactDate(on day: Date, hour: Int, minute: Int, calendar: Calendar) -> Date? {
        guard let value = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day, matchingPolicy: .strict),
              calendar.isDate(day, inSameDayAs: value), calendar.component(.hour, from: value) == hour,
              calendar.component(.minute, from: value) == minute else { return nil }
        return value
    }

    private static func displayName(_ entry: HistoryEntry, isNotification: Bool) -> String? {
        let candidates: [String?] = isNotification
            ? [entry.notification?.conversation, entry.notification?.sender, entry.title] : [entry.title]
        let appLabels = ["zalo", "wechat", "weixin", "微信", "聊天", "chat", "消息", "tin nhắn"]
        for case let raw? in candidates {
            let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if (1...32).contains(value.count), !appLabels.contains(value.lowercased()),
               !mayContainInvite(in: value), !has(clock, in: value) { return value }
        }
        return nil
    }

    private static func number(_ text: String) -> Int? {
        if let integer = Int(text) { return integer }
        let values: [Character: Int] = ["零": 0, "〇": 0, "一": 1, "二": 2, "两": 2, "兩": 2, "三": 3, "四": 4,
                                          "五": 5, "六": 6, "七": 7, "八": 8, "九": 9]
        if let tens = text.firstIndex(of: "十") {
            let tensDigit = tens == text.startIndex ? 1 : values[text[text.index(before: tens)]]
            let rest = text.index(after: tens)
            let onesDigit = rest == text.endIndex ? 0 : values[text[rest]]
            guard let tensDigit, let onesDigit else { return nil }
            return tensDigit * 10 + onesDigit
        }
        return text.count == 1 ? text.first.flatMap { values[$0] } : nil
    }

    private static func has(_ pattern: String, in text: String) -> Bool {
        text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    private static func matches(_ pattern: String, in text: String) -> [NSTextCheckingResult] {
        (try? NSRegularExpression(pattern: pattern, options: .caseInsensitive))?
            .matches(in: text, range: NSRange(text.startIndex..., in: text)) ?? []
    }

    private static func group(_ match: NSTextCheckingResult, _ index: Int, in text: String) -> String? {
        Range(match.range(at: index), in: text).map { String(text[$0]) }
    }

    private static func normalize(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .filter { $0.isLetter || $0.isNumber }
    }
}
