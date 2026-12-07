import Foundation
import Observation

struct XiaTravelTicket: Codable, Equatable, Identifiable, Sendable {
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
    let platform: String?
    let coach: String?
    let seat: String?

    static func read(_ entry: HistoryEntry) -> Self? {
        let body = [entry.title, entry.notification?.subtitle ?? "", entry.text].joined(separator: "\n")
        guard !XiaHistoryPolicy.containsCredentials([body]) else { return nil }
        guard matches(#"出票成功|已出票|订票成功|预订成功|订座确认|机票已确认|购票成功|购票.{0,20}成功|booking confirmed|ticket (?:issued|confirmed)|confirmed (?:booking|ticket)|vé đã xuất|đặt vé thành công"#, in: body),
              !matches(#"出票失败|购票失败|订单取消|行程取消|航班取消|已取消|已退票|退票成功|待付款|booking (?:cancelled|canceled)|flight (?:cancelled|canceled)|ticket (?:refunded|cancelled|canceled)|đã hủy"#, in: body) else {
            return nil
        }

        let flight = field(#"(?:航班(?:号码|号)?|flight(?: number)?|chuyến bay)\#(fieldSeparator)((?:[A-Z]{2}|[A-Z]\d|\d[A-Z])\s?\d{2,4})(?![A-Z0-9])"#, in: body)
        let rail = field(#"(?:车次|列车|train(?: number)?|mã tàu)\#(fieldSeparator)([A-Z]{0,2}\d{1,5})(?![A-Z0-9])"#, in: body)
        let railFromNumber = matches(#"铁路|高铁|动车|检票口|12306"#, in: body)
            ? field(#"(?<![A-Z0-9])([GDCKTZ]\d{1,5})(?![A-Z0-9])"#, in: body) : nil
        guard flight == nil || (rail == nil && railFromNumber == nil),
              let service = flight ?? rail ?? railFromNumber else { return nil }
        let kind: Kind = flight == nil ? .rail : .flight
        let gate = field(#"(?:检票口|登机口|gate|cửa ra máy bay)\#(fieldSeparator)([A-Z0-9]{1,7}(?:[-/][A-Z0-9]{1,7})?)(?![A-Z0-9/-])"#, in: body)
        let floor = field(#"(?:楼层|所在楼层|floor|tầng)\#(fieldSeparator)((?:B|F|L)?\d{1,2}(?:F|楼|层)?)(?![A-Z0-9])"#, in: body)
        let terminal = field(#"(?:航站楼|terminal|nhà ga)\#(fieldSeparator)(T?\d{1,3})(?![A-Z0-9])"#, in: body)
        let platform = field(#"(?:站台(?:号)?|月台|platform)\#(fieldSeparator)([A-Z]?\d{1,3}[A-Z]?)(?![A-Z0-9])"#, in: body)
        let coach = field(#"(?:车厢(?:号)?|coach|toa)\#(fieldSeparator)(\d{1,3})(?![A-Z0-9])"#, in: body)
        let seat = field(#"(?:座位(?:号)?|座号|seat|ghế)\#(fieldSeparator)(\d{1,3}[A-Z]{0,2})(?![A-Z0-9])"#, in: body)
        return Self(id: entry.id, capturedAt: entry.at, app: entry.app, source: entry.source,
                    kind: kind, service: service, gate: gate, floor: floor, terminal: terminal,
                    platform: platform, coach: coach, seat: seat)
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

    private static func matches(_ pattern: String, in text: String) -> Bool {
        text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    private static func field(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        // A message that gives two different values cannot safely supply one of them.
        let values = Set(regex.matches(in: text, range: range).compactMap { match -> String? in
            guard let group = Range(match.range(at: 1), in: text) else { return nil }
            return text[group].trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        })
        return values.count == 1 ? values.first : nil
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
    let ticket: XiaTravelTicket
    let departurePlaceID: UUID
    let departureAt: Date
    let destinationPlaceID: UUID?
    let destinationAt: Date?
    private(set) var boardingSeenAt: Date?
    private(set) var destinationSeenAt: Date?

    init(id: UUID = UUID(), ticket: XiaTravelTicket, departurePlaceID: UUID, departureAt: Date,
         destinationPlaceID: UUID?, destinationAt: Date?) {
        self.id = id
        self.ticket = ticket
        self.departurePlaceID = departurePlaceID
        self.departureAt = departureAt
        self.destinationPlaceID = destinationPlaceID
        self.destinationAt = destinationAt
    }

    func eligiblePhase(at placeID: UUID, observedAt: Date) -> Phase? {
        if placeID == departurePlaceID, boardingSeenAt == nil,
           observedAt >= departureAt.addingTimeInterval(-ticket.kind.departureLead), observedAt < departureAt {
            return .boarding
        }
        if let destinationPlaceID, let destinationAt, placeID == destinationPlaceID, destinationSeenAt == nil,
           observedAt >= destinationAt.addingTimeInterval(-45 * 60),
           observedAt <= destinationAt.addingTimeInterval(6 * 3_600) {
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
    private var stored: [XiaTravelPlan]?
    private(set) var loadError: String?

    var plans: [XiaTravelPlan] { stored ?? [] }

    init(fileURL: URL) { self.fileURL = fileURL }

    func reloadIfNeeded() {
        guard stored == nil else { return }
        do { _ = try load() } catch { loadError = error.localizedDescription }
    }

    func add(_ plan: XiaTravelPlan) async throws {
        guard plan.departureAt > .now else { throw Issue.unconfirmed }
        if let destination = plan.destinationPlaceID {
            guard destination != plan.departurePlaceID, let time = plan.destinationAt,
                  time > plan.departureAt else { throw Issue.invalidRoute }
        }
        guard await sourceAvailable(plan.ticket) else { throw Issue.sourceUnavailable }
        var next = try load()
        guard !next.contains(where: { $0.ticket.id == plan.ticket.id ||
            ($0.ticket.kind == plan.ticket.kind && $0.ticket.service == plan.ticket.service &&
             $0.departurePlaceID == plan.departurePlaceID && abs($0.departureAt.timeIntervalSince(plan.departureAt)) < 60) })
        else { throw Issue.duplicate }
        next.append(plan)
        try save(next)
    }

    func remove(_ id: UUID) throws {
        try save(load().filter { $0.id != id })
    }

    func recordArrival(placeID: UUID, observedAt: Date) throws -> [(UUID, XiaTravelPlan.Phase)] {
        // A saved, owner-confirmed ticket carries only the displayed fields. Use those fields to
        // match a region while locked without reopening the protected screen-history database.
        var next = try load()
        var alerts: [(UUID, XiaTravelPlan.Phase)] = []
        for index in next.indices where next[index].ticket.sourceAllowed {
            guard let phase = next[index].eligiblePhase(at: placeID, observedAt: observedAt) else { continue }
            next[index].record(phase, at: observedAt)
            alerts.append((next[index].id, phase))
        }
        if !alerts.isEmpty { try save(next) }
        return alerts
    }

    func sourceAvailable(_ ticket: XiaTravelTicket) async -> Bool {
        guard ticket.sourceAllowed, let entry = await HistoryStore.shared.xiaEvidence(id: ticket.id) else { return false }
        return ticket.sourceAllowed && entry.app == ticket.app && entry.source == ticket.source && entry.at == ticket.capturedAt
    }

    private func load() throws -> [XiaTravelPlan] {
        if let stored { return stored }
        let contents: [XiaTravelPlan]
        do { contents = try JSONDecoder().decode([XiaTravelPlan].self, from: Data(contentsOf: fileURL)) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { contents = [] }
        stored = contents
        loadError = nil
        return contents
    }

    private func save(_ next: [XiaTravelPlan]) throws {
        var folder = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        let data = try JSONEncoder().encode(next)
        try data.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        stored = next
    }
}
