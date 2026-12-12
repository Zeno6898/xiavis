import Foundation
import CryptoKit

/// Short-lived observation. Raw matching keys (including order numbers) never enter today.json.
struct XiaFollowSignal: Sendable, Equatable {
    enum Kind: String, Codable, Sendable {
        case commitment, request, deadline, waiting, parcel, pickup, hotel, appointment, aftercare, other

        var label: String {
            switch self {
            case .commitment: "我的承诺"
            case .request: "收到的请求"
            case .deadline: "截止事项"
            case .waiting: "等回复"
            case .parcel: "待取件"
            case .pickup: "待取餐"
            case .hotel: "住宿"
            case .appointment: "预约"
            case .aftercare: "售后"
            case .other: "可能需要跟进"
            }
        }

        var isWork: Bool {
            switch self {
            case .commitment, .request, .deadline, .waiting: true
            default: false
            }
        }
    }

    enum Stage: String, Codable, Sendable {
        case action, waiting, review, finished, cancelled, changed
    }

    struct Direction: Codable, Equatable, Sendable {
        let actionKey: String
        let actionTitle: String
        let waitingKey: String
        let waitingTitle: String
    }

    var direction: Direction?
    var containsExcerpt = false
    let evidence: XiaTodayEvidence
    let kind: Kind
    let stage: Stage
    let title: String
    let identity: String?
    private let looseKey: String
    let timeText: String?
    let day: Date?
    let dueAt: Date?
    let place: String?
    let expiresAt: Date?

    init(_ entry: HistoryEntry, kind: Kind, stage: Stage, title: String, identity: String?,
         timeText: String? = nil, day: Date? = nil, dueAt: Date? = nil, place: String? = nil, expiresAt: Date? = nil) {
        evidence = entry.source == "screen" ? .history(entryID: entry.id, appBundleID: entry.app, at: entry.at)
            : .notification(entryID: entry.id, appBundleID: entry.app, at: entry.at)
        self.kind = kind
        self.stage = stage
        self.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.identity = identity?.trimmingCharacters(in: .whitespacesAndNewlines)
        looseKey = Self.digest([entry.source, entry.title, kind.rawValue, title, timeText ?? "", place ?? ""].joined(separator: "\n"))
        self.timeText = timeText
        self.day = day
        self.dueAt = dueAt
        self.place = place
        self.expiresAt = expiresAt
    }

    var identified: Bool { identity?.isEmpty == false }

    var key: String {
        let row = evidence.record
        let scope = identified ? (identity ?? looseKey) : "loose|" + looseKey
        return Self.scopedKey(app: row.app, identity: scope)
    }

    static func scopedKey(app: String, identity: String) -> String {
        digest(app.lowercased() + "\n" + identity.precomposedStringWithCanonicalMapping)
    }

    static func digest(_ value: String) -> String {
        Data(SHA256.hash(data: Data(value.utf8))).base64EncodedString()
    }

    // Re-reading the same line in a different snapshot isn't a change of plans.
    var fingerprint: String {
        var parts = [stage.rawValue, kind.rawValue, title, timeText ?? "", place ?? ""]
        for date in [day, dueAt] { parts.append(date.map { String($0.timeIntervalSince1970) } ?? "-") }
        return Self.digest(parts.joined(separator: "\n"))
    }
}

struct XiaFollowState: Codable, Equatable, Sendable {
    let key: String
    var kind: XiaFollowSignal.Kind
    var stage: XiaFollowSignal.Stage
    var expiresAt: Date?
    var sources: [XiaTodayEvidence]
    var fingerprints: [String]
    var revised = false
    var ownerKept = false
    var ownerReopened = false
    var ownerRenamed = false
    var priorStage: XiaFollowSignal.Stage?
    var direction: XiaFollowSignal.Direction?
    var selectedKey: String?
    var containsExcerpt: Bool?

    func matches(_ value: String) -> Bool { value == key || value == selectedKey }

    mutating func select(waiting: Bool) -> String? {
        stage = waiting ? .waiting : .action
        ownerKept = true
        guard let direction else { return nil }
        selectedKey = waiting ? direction.waitingKey : direction.actionKey
        kind = waiting ? .waiting : .commitment
        return waiting ? direction.waitingTitle : direction.actionTitle
    }

    init(_ signal: XiaFollowSignal, stage: XiaFollowSignal.Stage) {
        key = signal.key
        direction = signal.direction
        containsExcerpt = signal.containsExcerpt
        kind = signal.kind
        self.stage = stage
        expiresAt = signal.expiresAt
        sources = [signal.evidence]
        fingerprints = [signal.fingerprint]
    }

    var status: String {
        switch stage {
        case .finished: "已根据后续记录收起"
        case .cancelled: "已取消"
        case .review: "待确认"
        case .waiting: "等进展"
        default: revised ? "安排已更新" : kind.label
        }
    }

    func expired(at now: Date) -> Bool {
        guard !ownerKept, !ownerReopened, let expiresAt else { return false }
        return expiresAt <= now
    }
}

extension XiaTodayItem {
    var allEvidence: [XiaTodayEvidence] {
        follow?.sources ?? [evidence, refinementEvidence].compactMap { $0 }
    }

    @MainActor var reminderSourceEnabled: Bool {
        follow == nil || allEvidence.allSatisfy { XiaInvitationRefresh.sourceEnabled($0) }
    }

    var needsReview: Bool { follow?.stage == .review && !isCompleted }
    var awaitingProgress: Bool { follow?.stage == .waiting && !isCompleted }
    var cancelled: Bool { follow?.stage == .cancelled }
    func inactive(at now: Date) -> Bool {
        !isCompleted && follow?.expired(at: now) == true
    }

    // Keep the other person's ETA out of the owner's notification schedule.
    func expectedProgress(calendar: Calendar = .current) -> Date? {
        guard awaitingProgress, follow?.kind == .waiting else { return nil }
        if let dueAt { return dueAt }
        guard let day = scheduleDay else { return nil }
        return calendar.dateInterval(of: .day, for: day)?.end
    }

    var historyTitle: String {
        guard let follow else { return title }
        return (isCompleted && !cancelled ? "已完成" : follow.status) + " · " + title
    }

    @MainActor var followCaption: String? {
        guard let follow else { return nil }
        var parts = [isCompleted && follow.ownerKept && !cancelled && follow.stage != .finished ? "已完成" : follow.status]
        if let venue = invitationPlace, !title.contains(venue) { parts.append(venue) }
        if let source = evidence { parts.append(HistoryNames.app(source.record.app)) }
        return parts.joined(separator: " · ")
    }
}
