import Foundation
import Observation

struct XiaTravelTicket: Codable, Hashable, Identifiable, Sendable {
    enum Kind: String, Codable, Sendable {
        case rail, flight

        var label: String { self == .rail ? "列车" : "航班" }
        var departureLead: TimeInterval { self == .rail ? 3 * 3_600 : 6 * 3_600 }
    }

    let id: Int64
    let capturedAt: Date
    let app: String
    let source: String
    let kind: Kind
    let service: String
    let gate: String?
    let floor: String?
    let terminal: String?
    let checkInCounter: String?
    let platform: String?
    let coach: String?
    let seat: String?

    static func read(_ entry: HistoryEntry) -> Self? {
        guard let parsed = parse(entry), !parsed.cancelled else { return nil }
        return parsed.ticket
    }

    // A cancellation is evidence for matching a previous journey only. It must never appear
    // in the confirmed ticket picker or the shared history index.
    static func parse(_ entry: HistoryEntry) -> (ticket: Self, cancelled: Bool, body: String)? {
        let body = [entry.title, entry.notification?.subtitle ?? "", entry.text].joined(separator: "\n")
            .precomposedStringWithCanonicalMapping.folding(options: .widthInsensitive, locale: nil)
        guard let journey = parseJourney(in: body) else { return nil }
        let floor = field(#"(?:楼层|所在楼层|floor|tầng)\#(fieldSeparator)((?:B|F|L)?\d{1,2}(?:F|楼|层)?)(?![A-Z0-9])"#, in: body)
        let platform = field(#"(?:站台(?:号)?|月台|platform)\#(fieldSeparator)([A-Z]?\d{1,3}[A-Z]?)(?![A-Z0-9])"#, in: body)
        var coaches = values(#"(?:车厢(?:号)?|coach|toa)\#(fieldSeparator)(\d{1,3})(?![A-Z0-9])"#, in: body)
        var seats = values(#"(?:座位(?:号)?|座号|seat|ghế)\#(fieldSeparator)(\d{1,3}[A-Z]{0,2})(?![A-Z0-9])"#, in: body)
        if journey.kind == .rail {
            coaches.formUnion(values(#"(?<![A-Z0-9])(\d{1,2})\s*车(?:厢)?\s*(?=\d{1,3}\s*[A-F])"#, in: body))
            seats.formUnion(values(#"(?<![A-Z0-9])\d{1,2}\s*车(?:厢)?\s*(\d{1,3}\s*[A-F])(?![A-Z0-9])"#, in: body))
        }
        let coach = coaches.count == 1 ? coaches.first : nil
        let seat = seats.count == 1 ? seats.first : nil
        let ticket = Self(id: entry.id, capturedAt: entry.at, app: entry.app, source: entry.source,
                    kind: journey.kind, service: journey.service, gate: journey.gate, floor: floor,
                    terminal: journey.terminal, checkInCounter: journey.checkInCounter,
                    platform: platform, coach: coach, seat: seat)
        return (ticket, journey.cancelled, body)
    }

    // The history index needs only public-facing wayfinding fields from one confirmed record.
    // Names, booking references, seats and the original message stay out of this projection.
    struct Journey {
        let kind: Kind
        let service: String
        let gate: String?
        let terminal: String?
        let checkInCounter: String?
        var cancelled = false
    }

    static func journey(in body: String) -> Journey? {
        guard let result = parseJourney(in: body), !result.cancelled else { return nil }
        return result
    }

    private static func parseJourney(in body: String) -> Journey? {
        let issued = matches(#"出票成功|已出票|订票成功|预订成功|订座确认|机票已确认|购票成功|改签成功|购票.{0,16}(?:已成功|成功出票)|\b(?:booking (?:is )?confirmed|ticket (?:issued|confirmed)|confirmed (?:booking|ticket))\b|vé đã xuất|đã xuất vé|đặt vé thành công"#, in: body)
        let cancelled = matches(#"已(?:成功)?(?:退票|退订|取消)|(?:退票|退订|取消订单|取消行程)成功|(?:航班|行程|订单)(?:已被|已|被)?取消|列车(?:已)?停运|\b(?:cancelled|canceled|refunded)\b|đã (?:hủy|huỷ|hoàn vé)"#, in: body)
        guard issued || cancelled else { return nil }
        // A fare rule or a button isn't a change of order status.
        let status = body.replacingOccurrences(
            of: #"退票(?:政策|须知|规则|说明|规定|费率)|(?:支持|可以?|不可|免费|申请)退票|(?:可|免费)取消|退改签(?:须知|政策|规则)?|\brefund policy\b|chính sách hoàn vé"#,
            with: " ", options: [.caseInsensitive, .regularExpression])
        guard !matches(#"失败|未出票|未确认|待确认|未付款|未支付|待付款|待支付|订单未支付|待出票|出票中|改签中|待改签|改签申请|候补中|候补待|未候补成功|候补订单|候补购票|抢票中|取消中|退票中|退款中|不可取消|未取消|未退票|未成功|(?:出票|购票|预订|订票)成功(?:率|后可|后将|即可|有礼|后请|后不)|(?:若|如|如果|保证|祝您?|确保|请问是否|是否)(?:已出票|出票成功|购票成功|退票成功)|\b(?:pending|unpaid|unconfirmed|not (?:yet )?(?:confirmed|issued|cancelled|canceled|refunded)|awaiting payment|failed|sample ticket)\b|chưa (?:xuất|xác nhận|thanh toán|hủy|huỷ)|chờ (?:xác nhận|thanh toán)"#, in: status),
              !XiaHistoryPolicy.containsCredentials([body]) else { return nil }
        if !cancelled, matches(#"取消|退款|\brefund\b|hoàn vé"#, in: status) { return nil }

        let flights = values(#"(?:航班(?:号码|号)?|\bflight(?:\s+(?:number|no\.?))?|\bchuyến bay(?: số)?)\#(fieldSeparator)((?:[A-Z]{2}|[A-Z][0-9]|[0-9][A-Z])\s?[0-9]{2,4})(?![A-Z0-9])"#, in: body)
        let rail = values(#"(?:车次|列车|\btrain(?: number)?|mã tàu)\#(fieldSeparator)([A-Z]{0,2}\d{1,5})(?![A-Z0-9])"#, in: body)
        // Exclude labelled wayfinding values: "检票口 G2" and "Gate AB12" are not new segments.
        let numbers = body.replacingOccurrences(
            of: #"(?:检票口|登机口|值机柜台|站台|航站楼|车厢|座位|gate|terminal|platform|counter|seat|quầy làm thủ tục|cửa ra máy bay|nhà ga|订单(?:号|编号)|预订编号|票号|order (?:number|id)|booking (?:number|reference)|PNR)\#(fieldSeparator)[A-Z]{0,2}[0-9]{1,5}[A-Z]?(?:[-/][A-Z]{0,2}[0-9]{1,3}[A-Z]?)?"#,
            with: " ", options: [.regularExpression, .caseInsensitive])
        var flightIDs = flights
        if !flights.isEmpty || matches(#"机票|航班|登机口|起飞|航站楼|\bflight\b|chuyến bay|sân bay"#, in: body) {
            flightIDs.formUnion(values(#"(?<![A-Z0-9])([A-Z]{2}[0-9]{2,4})(?![A-Z0-9])"#, in: numbers))
        }
        var trains = rail
        if !rail.isEmpty || matches(#"铁路|高铁|动车|检票口|12306|车次|[GDCKTZ]\d{1,5}次|\d{1,2}车(?:厢)?\s*\d{1,3}[A-F]"#, in: body) {
            trains.formUnion(values(#"(?<![A-Z0-9])([GDCKTZ]\d{1,5})(?![A-Z0-9])"#, in: numbers))
        }
        guard flightIDs.count + trains.count == 1, let service = flightIDs.first ?? trains.first else { return nil }
        let kind: Kind = flightIDs.isEmpty ? .rail : .flight
        if kind == .flight, matches(#"(?:[A-Z]{2}|[A-Z]\d|\d[A-Z])\s?\d{2,4}\s*(?:/|、|,|，|and|và)\s*(?:[A-Z]{2}|[A-Z]\d|\d[A-Z])\s?\d{2,4}\b"#, in: body) { return nil }

        let gate = field(#"(?:检票口|登机口|\bgate\b|cửa (?:ra|lên) máy bay)\#(fieldSeparator)([A-Z]{0,2}[0-9]{1,3}[A-Z]?(?:[-/][A-Z]{0,2}[0-9]{1,3}[A-Z]?)?|[A-Z]{1,2}[-/][0-9]{1,3}[A-Z]?)\#(codeEnd)"#, in: body)
        let terminal = field(#"(?:航站楼|\bterminal\b|nhà ga)\#(fieldSeparator)(T?\d{1,3}[A-Z]?)\#(codeEnd)"#, in: body)
        let counter = kind == .flight
            ? field(#"(?:值机柜台|办理登机柜台|\bcheck[ -]?in (?:counters?|desks?)\b|quầy (?:làm thủ tục|check[ -]?in))\#(fieldSeparator)([A-Z]{0,2}[0-9]{1,3}(?:[-/][A-Z]{0,2}[0-9]{1,3})?|[A-Z])\#(codeEnd)"#, in: body)
            : nil
        return Journey(kind: kind, service: service, gate: gate,
                       terminal: terminal, checkInCounter: counter, cancelled: cancelled)
    }

    @MainActor
    var sourceAllowed: Bool {
        switch source {
        case "notification": XiaHistoryPolicy.allows(.notification, app: app)
        case "screen": HistoryCapture.shared.enabled && HistoryCapture.shared.keeps(app)
        default: false
        }
    }

    // Tolerate the separators screen readers and notifications insert between a label and its value.
    // Apply them only at that boundary so punctuation inside the captured ticket field survives.
    private static let fieldSeparator = #"\s*[:：,，=＝·#＃]?\s*"#

    private static let codeEnd = #"(?![A-Z0-9/-]|[ \t]+[-/][ \t]*[A-Z0-9])"#

    private static func matches(_ pattern: String, in text: String) -> Bool {
        text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    private static func field(_ pattern: String, in text: String) -> String? {
        guard !matches(pattern + #"\s*(?:→|->|改为|变更|更改|changed to|now\b|đổi thành)"#, in: text) else { return nil }
        let options = values(pattern, in: text)
        return options.count == 1 ? options.first : nil
    }

    private static func values(_ pattern: String, in text: String) -> Set<String> {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return [] }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        // A message that gives two different values cannot safely supply one of them.
        return Set(regex.matches(in: text, range: range).compactMap { match -> String? in
            guard let group = Range(match.range(at: 1), in: text) else { return nil }
            return text[group].filter { !$0.isWhitespace }.uppercased()
        })
    }
}

struct XiaTravelPlan: Codable, Equatable, Identifiable, Sendable {
    enum Phase: String, Codable, Sendable {
        case boarding, destination

        var notificationTitle: String {
            switch self {
            case .boarding: "行程信息已就绪"
            case .destination: "到达目的地附近"
            }
        }

        func notificationBody(at time: Date, calendar: Calendar = .current) -> String {
            switch self {
            case .boarding:
                return "打开 xiavis 核对这趟行程的票面信息。"
            case .destination:
                let hour = calendar.component(.hour, from: time)
                if hour >= 22 || hour < 6 {
                    return "这么晚还在路上，辛苦了。先确认接驳和随身物品，到了住处早点休息。"
                }
                return "辛苦了。可以先补水，确认随身物品，再安排接下来的路程。"
            }
        }
    }

    let id: UUID
    var ticket: XiaTravelTicket
    var departurePlaceID: UUID?
    var departureAt: Date?
    var destinationPlaceID: UUID?
    var destinationAt: Date?
    var itinerary: XiaTripFields?
    var cancelledAt: Date?
    var edited: Bool?
    var automatic: Bool { itinerary != nil && edited != true }
    private(set) var boardingSeenAt: Date?
    private(set) var destinationSeenAt: Date?

    init(id: UUID = UUID(), ticket: XiaTravelTicket, departurePlaceID: UUID?, departureAt: Date?,
         destinationPlaceID: UUID?, destinationAt: Date?) {
        self.id = id
        self.ticket = ticket
        self.departurePlaceID = departurePlaceID
        self.departureAt = departureAt
        self.destinationPlaceID = destinationPlaceID
        self.destinationAt = destinationAt
    }

    private var destinationDeadline: Date? { destinationAt?.addingTimeInterval(6 * 3_600) }

    func isPast(at now: Date) -> Bool {
        if cancelledAt != nil { return true }
        if let deadline = destinationDeadline { return now > deadline }
        if let departureAt { return now >= departureAt }
        if let day = itinerary?.dayKey {
            return day < XiaTripFields.day(of: now, zone: itinerary?.zoneID)
        }
        return now.timeIntervalSince(ticket.capturedAt) > 48 * 3_600
    }

    func pendingPlaceIDs(at now: Date) -> [UUID] {
        guard let departureAt, destinationSeenAt == nil, !isPast(at: now) else { return [] }
        var ids: [UUID] = []
        if let departurePlaceID, boardingSeenAt == nil, now < departureAt { ids.append(departurePlaceID) }
        if let destinationPlaceID, destinationAt != nil { ids.append(destinationPlaceID) }
        return ids
    }

    func eligiblePhase(at placeID: UUID, observedAt: Date) -> Phase? {
        guard let departureAt, cancelledAt == nil else { return nil }
        if placeID == departurePlaceID, boardingSeenAt == nil, destinationSeenAt == nil,
           observedAt >= departureAt.addingTimeInterval(-ticket.kind.departureLead), observedAt < departureAt {
            return .boarding
        }
        if let destinationPlaceID, let destinationAt, let deadline = destinationDeadline,
           placeID == destinationPlaceID, destinationSeenAt == nil, observedAt >= departureAt,
           observedAt >= destinationAt.addingTimeInterval(-45 * 60), observedAt <= deadline {
            return .destination
        }
        return nil
    }

    mutating func record(_ phase: Phase, at time: Date) {
        switch phase {
        case .boarding: boardingSeenAt = time
        case .destination: destinationSeenAt = time
        }
    }
}

@MainActor
@Observable
final class XiaTravelStore {
    static let shared = XiaTravelStore(fileURL: XiaTodayStore.directory.appending(path: "travel.json"))

    enum Issue: LocalizedError {
        case unconfirmed, invalidRoute, duplicate, sourceUnavailable

        var errorDescription: String? {
            switch self {
            case .unconfirmed: "请核对票据上的出发日期、时间与时区。"
            case .invalidRoute: "预计抵达时间需晚于出发时间，且出发与目的地不能是同一地点。"
            case .duplicate: "这趟行程已经添加。"
            case .sourceUnavailable: "这条票据的来源已删除或关闭采集权限。"
            }
        }
    }

    private let fileURL: URL
    private struct Archive: Codable {
        var plans: [XiaTravelPlan]
        var ignored: [String: Date]
    }

    private var stored: [XiaTravelPlan]?
    private var ignored: [String: Date] = [:]
    private(set) var loadError: String?

    var plans: [XiaTravelPlan] { stored ?? [] }

    static func upcoming(_ plans: [XiaTravelPlan], now: Date) -> [XiaTravelPlan] {
        active(plans, now: now).filter { ($0.departureAt ?? .distantFuture) > now }
    }

    static func active(_ plans: [XiaTravelPlan], now: Date) -> [XiaTravelPlan] {
        plans.filter {
            $0.ticket.sourceAllowed && $0.destinationSeenAt == nil && !$0.isPast(at: now)
        }.sorted {
            let a = $0.departureAt ?? $0.nextTripChange ?? .distantFuture
            let b = $1.departureAt ?? $1.nextTripChange ?? .distantFuture
            return a == b ? $0.ticket.capturedAt > $1.ticket.capturedAt : a < b
        }
    }

    init(fileURL: URL) { self.fileURL = fileURL }

    func reloadIfNeeded() {
        guard stored == nil else { return }
        do { _ = try load() } catch { loadError = error.localizedDescription }
    }

    nonisolated static func validate(_ plan: XiaTravelPlan, now: Date) throws {
        guard let departure = plan.departureAt, departure > now else { throw Issue.unconfirmed }
        if let destination = plan.destinationPlaceID {
            guard destination != plan.departurePlaceID, let time = plan.destinationAt,
                  time > departure else { throw Issue.invalidRoute }
        } else if plan.destinationAt != nil { throw Issue.invalidRoute }
    }

    func add(_ plan: XiaTravelPlan) async throws {
        try Self.validate(plan, now: .now)
        guard await sourceAvailable(plan.ticket) else { throw Issue.sourceUnavailable }
        var next = try load()
        guard !next.contains(where: { $0.cancelledAt == nil && $0.represents(plan) }) else { throw Issue.duplicate }
        next.append(plan)
        try save(next)
    }

    func amend(_ plan: XiaTravelPlan, original: XiaTravelPlan) throws {
        try Self.validate(plan, now: .now)
        var next = try load()
        guard plan.id == original.id, plan.ticket.sourceAllowed, original.cancelledAt == nil,
              let index = next.firstIndex(where: { $0.id == original.id }),
              next[index].cancelledAt == nil, next[index].ticket.sourceAllowed else { throw Issue.sourceUnavailable }
        guard !next.contains(where: { $0.id != plan.id && $0.cancelledAt == nil && $0.represents(plan) }) else { throw Issue.duplicate }
        // A new page, arrival event or saved map point can appear while the sheet is open.
        // Keep that information and only change the schedule and places from this form.
        var updated = next[index]
        updated.departurePlaceID = plan.departurePlaceID
        updated.departureAt = plan.departureAt
        updated.destinationPlaceID = plan.destinationPlaceID
        updated.destinationAt = plan.destinationAt
        if plan.destinationPlaceID == nil, original.destinationPlaceID == nil,
           let arrival = original.destinationAt, arrival > (plan.departureAt ?? .distantFuture) {
            updated.destinationAt = arrival
        }
        updated.edited = true
        next[index] = updated
        try save(next)
    }

    func remove(_ id: UUID, now: Date = .now) throws {
        let current = try load()
        guard let plan = current.first(where: { $0.id == id }) else { return }
        var removed = ignored
        // A rescan of the same receipt should not bring back a discarded trip.
        for key in plan.exclusionKeys {
            removed[key] = max(now.addingTimeInterval(31 * 86_400),
                               plan.departureAt?.addingTimeInterval(86_400) ?? .distantPast)
        }
        try save(current.filter { $0.id != id }, ignored: removed)
    }

    @discardableResult
    func importTickets(_ observations: [XiaTicketObservation], places: [XiaTodayPlace], now: Date) throws -> Bool {
        let current = try load()
        var next = current
        let remembered = ignored.filter { $0.value > now }
        XiaTripImport.apply(observations, to: &next, places: places, ignored: Set(remembered.keys), now: now)
        guard next != current || remembered != ignored else { return false }
        try save(next, ignored: remembered)
        return true
    }

    /// A manual itinerary belongs to the owner. An automatic copy follows explicit source deletion.
    func forgetAutomatic(where matches: (String, Date) -> Bool) {
        do {
            let old = try load()
            let removed = old.filter { plan in
                guard plan.automatic else { return false }
                if matches(plan.ticket.app, plan.ticket.capturedAt) { return true }
                return plan.itinerary?.sourceTimes.contains(where: { matches(plan.ticket.app, $0) }) == true
            }
            guard !removed.isEmpty else { return }
            let ids = Set(removed.map(\.id))
            try save(old.filter { !ids.contains($0.id) })
            for id in ids { XiaTodayLifecycle.shared.removeTravelNotifications(id) }
        } catch { loadError = error.localizedDescription }
    }

    // A disabled notification permission or a failed OS request must not consume an arrival.
    func arrivalCandidates(placeID: UUID, observedAt: Date) throws -> [(UUID, XiaTravelPlan.Phase)] {
        try load().compactMap { plan in
            guard plan.ticket.sourceAllowed,
                  let phase = plan.eligiblePhase(at: placeID, observedAt: observedAt) else { return nil }
            return (plan.id, phase)
        }
    }

    func acceptArrival(id: UUID, phase: XiaTravelPlan.Phase, placeID: UUID, observedAt: Date) throws -> Bool {
        var next = try load()
        guard let index = next.firstIndex(where: { $0.id == id }),
              next[index].ticket.sourceAllowed,
              next[index].eligiblePhase(at: placeID, observedAt: observedAt) == phase else { return false }
        next[index].record(phase, at: observedAt)
        try save(next)
        return true
    }

    func sourceAvailable(_ ticket: XiaTravelTicket) async -> Bool {
        guard ticket.sourceAllowed, let entry = await HistoryStore.shared.xiaEvidence(id: ticket.id) else { return false }
        return ticket.sourceAllowed && entry.app == ticket.app && entry.source == ticket.source && entry.at == ticket.capturedAt
    }

    private func load() throws -> [XiaTravelPlan] {
        if let stored { return stored }
        let contents: [XiaTravelPlan]
        do {
            let data = try Data(contentsOf: fileURL)
            if let archive = try? JSONDecoder().decode(Archive.self, from: data) {
                contents = archive.plans
                ignored = archive.ignored
            } else {
                contents = try JSONDecoder().decode([XiaTravelPlan].self, from: data)
            }
        }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { contents = [] }
        stored = contents
        loadError = nil
        return contents
    }

    private func save(_ next: [XiaTravelPlan], ignored updated: [String: Date]? = nil) throws {
        var folder = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        let archive = Archive(plans: next, ignored: updated ?? ignored)
        let data = try JSONEncoder().encode(archive)
        try data.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        stored = next
        ignored = archive.ignored
        loadError = nil
    }
}
