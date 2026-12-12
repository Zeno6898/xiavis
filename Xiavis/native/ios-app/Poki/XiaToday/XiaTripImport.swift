import Foundation
import CryptoKit

/// Only these ticket fields leave the history database. No passenger name, order number or raw page.
struct XiaTripFields: Codable, Equatable, Sendable {
    var origin: String?
    var destination: String?
    var dayKey: String?
    var departureText: String?
    var destinationText: String?
    var zoneID: String?
    var destinationZoneID: String?
    var firstSeen: Date
    var sourceTimes: Set<Date>

    init(_ observation: XiaTicketObservation) {
        origin = observation.origin
        destination = observation.destination
        dayKey = observation.dayKey
        departureText = observation.departureText
        destinationText = observation.destinationText
        zoneID = observation.zoneID
        destinationZoneID = observation.destinationZoneID
        firstSeen = observation.ticket.capturedAt
        sourceTimes = [observation.ticket.capturedAt]
    }

    static func day(of date: Date, zone: String?) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone.flatMap { TimeZone(identifier: $0) } ?? .current
        let d = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", d.year ?? 0, d.month ?? 0, d.day ?? 0)
    }

    var route: String? {
        if let origin, let destination { return origin + " → " + destination }
        if let origin { return origin + " 出发" }
        if let destination { return "前往 " + destination }
        return nil
    }

    static func normalize(_ name: String) -> String {
        let text = name.lowercased().filter { !$0.isWhitespace }
        return text.hasSuffix("站") && text.count > 2 ? String(text.dropLast()) : text
    }
}

extension XiaTravelTicket {
    var evidence: XiaTodayEvidence {
        source == "screen" ? .history(entryID: id, appBundleID: app, at: capturedAt)
            : .notification(entryID: id, appBundleID: app, at: capturedAt)
    }
}

extension XiaTravelPlan {
    var nextTripChange: Date? {
        if let destinationAt { return destinationAt.addingTimeInterval(6 * 3600 + 1) }
        if let departureAt { return departureAt }
        if let day = itinerary?.dayKey {
            let parts = day.split(separator: "-").compactMap { Int($0) }
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = itinerary?.zoneID.flatMap { TimeZone(identifier: $0) } ?? .current
            if parts.count == 3, let start = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) {
                return calendar.date(byAdding: .day, value: 1, to: start)
            }
        }
        return ticket.capturedAt.addingTimeInterval(48 * 3600 + 1)
    }

    var departureSummary: String {
        if automatic, let fields = itinerary {
            var parts = [fields.dayKey ?? "日期待识别", fields.departureText ?? "时间待识别"]
            if fields.departureText != nil {
                switch fields.zoneID {
                case "Asia/Shanghai": parts.append("北京时间")
                case "Asia/Ho_Chi_Minh": parts.append("越南时间")
                case nil: parts.append("票面时间 · 时区待确认")
                default: parts.append("出发地时间")
                }
            }
            return parts.joined(separator: " ")
        }
        guard let departureAt else { return "出发时间待识别" }
        return departureAt.formatted(.dateTime.month().day().hour().minute().timeZone())
    }

    var directions: String? {
        let fields: [String?] = [
            ticket.terminal.map { "航站楼 " + $0 },
            ticket.floor.map { "楼层 " + $0 },
            ticket.checkInCounter.map { "值机柜台 " + $0 },
            ticket.gate.map { (ticket.kind == .rail ? "检票口 " : "登机口 ") + $0 },
            ticket.platform.map { "站台 " + $0 },
            ticket.coach.map { $0 + " 车" },
            ticket.seat.map { "座位 " + $0 }
        ]
        let details = fields.compactMap { $0 }
        return details.isEmpty ? nil : details.joined(separator: " · ")
    }

    var tripSummary: String {
        [ticket.service, itinerary?.route, departureSummary, directions].compactMap { $0 }.joined(separator: " · ")
    }

    func sameReceipt(_ other: XiaTravelTicket) -> Bool {
        ticket.id == other.id && ticket.app == other.app && ticket.source == other.source &&
            ticket.capturedAt == other.capturedAt && ticket.kind == other.kind && ticket.service == other.service
    }

    func represents(_ other: Self) -> Bool {
        if sameReceipt(other.ticket) { return true }
        guard ticket.kind == other.ticket.kind, ticket.service == other.ticket.service,
              let departureAt, departureAt == other.departureAt else { return false }
        return ticket.seat == nil || other.ticket.seat == nil || ticket.seat == other.ticket.seat
    }

    var exclusionKeys: Set<String> {
        let prefix = [ticket.app.lowercased(), ticket.kind.rawValue, ticket.service].joined(separator: "|")
        var keys = ["\(prefix)|\(ticket.source)|\(ticket.id)|\(ticket.capturedAt.timeIntervalSince1970)"]
        if let fields = itinerary {
            for time in fields.sourceTimes {
                keys.append("\(prefix)|seen|\(time.timeIntervalSince1970)")
            }
        }
        if let date = itinerary?.dayKey {
            keys.append("\(prefix)|\(date)|\(ticket.seat ?? "")")
        } else if itinerary != nil {
            let seen = XiaTripFields.day(of: ticket.capturedAt, zone: "UTC")
            keys.append("\(prefix)|partial|\(seen)|\(ticket.seat ?? "")")
        } else if let departureAt {
            keys.append("\(prefix)|\(departureAt.timeIntervalSince1970)")
        }
        return Set(keys.map { Data(SHA256.hash(data: Data($0.utf8))).base64EncodedString() })
    }
}

enum XiaTripImport {
    static func apply(_ entries: [XiaTicketObservation], to plans: inout [XiaTravelPlan],
                      places: [XiaTodayPlace], ignored: Set<String>, now: Date) {
        let sorted = entries.sorted {
            ($0.ticket.capturedAt, $0.ticket.id) < ($1.ticket.capturedAt, $1.ticket.id)
        }
        for entry in sorted {
            let ticket = entry.ticket
            guard ticket.capturedAt <= now.addingTimeInterval(60) else { continue }
            var incoming = XiaTravelPlan(ticket: ticket, departurePlaceID: nil, departureAt: entry.departureAt,
                                         destinationPlaceID: nil, destinationAt: entry.destinationAt)
            incoming.itinerary = XiaTripFields(entry)
            let matches = plans.indices.filter { matchesEntry(entry, plan: plans[$0]) }
            if entry.isCancelled {
                // A generic "cancelled" or an undated service number cannot identify a specific run.
                guard entry.dayKey != nil, matches.count == 1, let index = matches.first,
                      plans[index].automatic, plans[index].itinerary?.dayKey == entry.dayKey,
                      plans[index].ticket.capturedAt <= ticket.capturedAt, plans[index].cancelledAt == nil else { continue }
                plans[index].cancelledAt = ticket.capturedAt
                continue
            }
            guard ignored.isDisjoint(with: incoming.exclusionKeys), !incoming.isPast(at: now) else { continue }
            if matches.isEmpty {
                if !plans.contains(where: { $0.represents(incoming) }) { plans.append(incoming) }
                continue
            }
            guard matches.count == 1, let index = matches.first else { continue }
            let old = plans[index]
            guard old.automatic, old.cancelledAt == nil, !old.sameReceipt(ticket),
                  (old.ticket.capturedAt, old.ticket.id) < (ticket.capturedAt, ticket.id) else { continue }
            // Never mix fields across independent screen and notification grants. Prefer the
            // fuller receipt when the same trip was seen on both channels.
            if ticket.source != old.ticket.source {
                guard score(incoming) > score(old) else { continue }
            } else {
                preserveDetails(of: old, in: &incoming)
            }
            // Re-reading the same fields should not write a new file or wake location monitoring.
            if let fields = incoming.itinerary, let prior = old.itinerary,
               fields.origin == prior.origin, fields.destination == prior.destination,
               fields.dayKey == prior.dayKey, fields.departureText == prior.departureText,
               fields.destinationText == prior.destinationText, fields.zoneID == prior.zoneID,
               fields.destinationZoneID == prior.destinationZoneID,
               old.departureAt == incoming.departureAt, old.destinationAt == incoming.destinationAt,
               old.directions == incoming.directions { continue }
            // Do not replace a resolved run with a more recent, undated look at its clock.
            if old.departureAt != nil, incoming.departureAt == nil { continue }
            plans[index].ticket = incoming.ticket
            plans[index].itinerary = incoming.itinerary
            plans[index].departureAt = incoming.departureAt
            plans[index].destinationAt = incoming.destinationAt
        }
        for i in plans.indices where plans[i].automatic && !plans[i].isPast(at: now) {
            let fields = plans[i].itinerary
            let from = uniquePlace(fields?.origin, in: places)
            let to = uniquePlace(fields?.destination, in: places)
            plans[i].departurePlaceID = from
            plans[i].destinationPlaceID = from == to ? nil : to
        }
        plans.removeAll { $0.automatic && $0.isPast(at: now.addingTimeInterval(-31 * 86_400)) &&
            now.timeIntervalSince($0.cancelledAt ?? $0.ticket.capturedAt) > 31 * 86_400 }
    }

    private static func score(_ plan: XiaTravelPlan) -> Int {
        let row = plan.ticket
        let fields = [row.seat, row.gate, row.terminal, row.coach, row.floor, row.platform, row.checkInCounter,
                      plan.itinerary?.origin, plan.itinerary?.destination, plan.itinerary?.departureText]
        var value = fields.compactMap { $0 }.count
        if plan.itinerary?.dayKey != nil { value += 12 }
        if plan.departureAt != nil { value += 12 }
        if plan.destinationAt != nil { value += 3 }
        return value
    }

    private static func matchesEntry(_ entry: XiaTicketObservation, plan: XiaTravelPlan) -> Bool {
        let other = entry.ticket
        if plan.sameReceipt(other) { return true }
        guard plan.ticket.service == other.service, plan.ticket.kind == other.kind,
              plan.ticket.app.lowercased() == other.app.lowercased() else { return false }
        if let a = plan.ticket.seat, let b = other.seat, a != b { return false }
        if let a = plan.ticket.coach, let b = other.coach, a != b { return false }
        let fields = plan.itinerary
        for (a,b) in [(fields?.origin, entry.origin), (fields?.destination, entry.destination)] {
            if let a, let b, XiaTripFields.normalize(a) != XiaTripFields.normalize(b) { return false }
        }
        if let a = fields?.dayKey, let b = entry.dayKey { return a == b }
        if let a = plan.departureAt, let b = entry.departureAt { return a == b }
        // A partial receipt can be filled from a nearby observation, never another day's service.
        return abs((fields?.firstSeen ?? plan.ticket.capturedAt).timeIntervalSince(other.capturedAt)) <= 2 * 3_600
    }

    private static func uniquePlace(_ name: String?, in places: [XiaTodayPlace]) -> UUID? {
        guard let name else { return nil }
        let key = XiaTripFields.normalize(name)
        let matches = places.filter { XiaTripFields.normalize($0.label) == key }
        return !key.isEmpty && matches.count == 1 ? matches.first?.id : nil
    }

    private static func preserveDetails(of old: XiaTravelPlan, in new: inout XiaTravelPlan) {
        guard var fields = new.itinerary, let prior = old.itinerary else { return }
        fields.firstSeen = prior.firstSeen
        fields.sourceTimes.formUnion(prior.sourceTimes)
        fields.origin = fields.origin ?? prior.origin
        fields.destination = fields.destination ?? prior.destination
        fields.dayKey = fields.dayKey ?? prior.dayKey
        if fields.departureText == nil || fields.departureText == prior.departureText {
            fields.departureText = fields.departureText ?? prior.departureText
            fields.zoneID = fields.zoneID ?? prior.zoneID
            new.departureAt = new.departureAt ?? old.departureAt
        }
        if new.departureAt == old.departureAt,
           fields.destinationText == nil || fields.destinationText == prior.destinationText {
            fields.destinationText = fields.destinationText ?? prior.destinationText
            fields.destinationZoneID = fields.destinationZoneID ?? prior.destinationZoneID
            new.destinationAt = new.destinationAt ?? old.destinationAt
        }
        new.itinerary = fields
        let a = new.ticket
        let b = old.ticket
        new.ticket = XiaTravelTicket(id: a.id, capturedAt: a.capturedAt, app: a.app, source: a.source,
            kind: a.kind, service: a.service, gate: a.gate ?? b.gate, floor: a.floor ?? b.floor,
            terminal: a.terminal ?? b.terminal, checkInCounter: a.checkInCounter ?? b.checkInCounter,
            platform: a.platform ?? b.platform, coach: a.coach ?? b.coach, seat: a.seat ?? b.seat)
    }
}
