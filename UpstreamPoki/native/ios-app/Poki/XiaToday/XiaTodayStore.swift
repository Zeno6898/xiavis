import Foundation
import Observation

enum XiaTodayEvidence: Codable, Equatable, Sendable {
    case history(entryID: Int64, appBundleID: String, at: Date)
    case notification(entryID: Int64, appBundleID: String, at: Date)
}

struct XiaTodayPlace: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let label: String
}

enum XiaTodayVisitKind: String, Codable, Sendable {
    case arrival, departure

    var label: String { self == .arrival ? "到达" : "离开" }
}

struct XiaTodayVisit: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    var placeID: UUID
    let kind: XiaTodayVisitKind
    let at: Date
    let historical: Bool
}

struct XiaTodayItem: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    var title: String
    let createdAt: Date
    let dueAt: Date?
    let placeID: UUID?
    let evidence: XiaTodayEvidence?
    var completedAt: Date?
    var invitationID: String? = nil
    var invitationPlace: String? = nil
    var invitationMatchKey: String? = nil
    fileprivate var reminder: Reminder = .idle

    var isCompleted: Bool { completedAt != nil }
    var reminderEnabled: Bool { reminder.phase != .disabled && reminder.phase != .issued }

    fileprivate struct Reminder: Codable, Equatable, Sendable {
        enum Phase: String, Codable, Sendable {
            case waiting, arrivalQueued, issued, disabled
        }

        static let idle = Reminder(phase: .waiting, timerAccepted: false, visitID: nil)
        var phase: Phase
        var timerAccepted: Bool
        var visitID: UUID?
    }
}

enum XiaTodayError: LocalizedError {
    case emptyTitle, missingPlace, missingItem, invalidRequest, conflictingRequest, missingVisit, missingInvitation

    var errorDescription: String? {
        switch self {
        case .emptyTitle: "请输入 1 到 280 个字的待办标题。"
        case .missingPlace: "找不到这个地点。"
        case .missingItem: "找不到这件待办。"
        case .invalidRequest: "无法识别这次添加请求。"
        case .conflictingRequest: "这次添加请求已用于另一件待办。"
        case .missingVisit: "找不到这条到访记录。"
        case .missingInvitation: "这条邀约已经处理、过期或来源权限已变更。"
        }
    }
}

@MainActor
@Observable
final class XiaTodayStore {
    static let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("XiaToday", isDirectory: true)
    static let shared = XiaTodayStore(fileURL: directory.appending(path: "today.json"))

    private struct State: Codable {
        var items: [XiaTodayItem] = []
        var places: [XiaTodayPlace] = []
        var visits: [XiaTodayVisit] = []
        var requests: [String: UUID] = [:]
        var originalRequestTitles: [String: String]?
        var invitations: [XiaInvitation]?
        var invitationDecisions: [String: Date]?
    }

    struct PendingReminder: Equatable, Sendable {
        let itemID: UUID
        let at: Date?
    }

    private let fileURL: URL
    private var stored: State?
    private(set) var loadError: String?

    var items: [XiaTodayItem] { stored?.items ?? [] }
    var places: [XiaTodayPlace] { stored?.places ?? [] }
    var visits: [XiaTodayVisit] { stored?.visits ?? [] }
    var invitations: [XiaInvitation] { stored?.invitations ?? [] }

    init(fileURL: URL) {
        self.fileURL = fileURL
        reloadIfNeeded()
    }

    func reloadIfNeeded() {
        guard stored == nil else { return }
        do { _ = try load() }
        catch { loadError = error.localizedDescription }
    }

    @discardableResult
    func add(
        title: String,
        dueAt: Date? = nil,
        placeID: UUID? = nil,
        evidence: XiaTodayEvidence? = nil,
        requestID: String? = nil
    ) throws -> XiaTodayItem {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...280).contains(title.count) else { throw XiaTodayError.emptyTitle }
        var next = try load()
        let key = requestID?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let key {
            guard (1...200).contains(key.count) else { throw XiaTodayError.invalidRequest }
            if let id = next.requests[key], let item = next.items.first(where: { $0.id == id }) {
                let originalTitle = next.originalRequestTitles?[id.uuidString] ?? item.title
                guard originalTitle == title, item.dueAt == dueAt, item.placeID == placeID, item.evidence == evidence else {
                    throw XiaTodayError.conflictingRequest
                }
                return item
            }
        }
        if let placeID, !next.places.contains(where: { $0.id == placeID }) { throw XiaTodayError.missingPlace }
        let item = XiaTodayItem(id: UUID(), title: title, createdAt: .now, dueAt: dueAt, placeID: placeID,
                                evidence: evidence, completedAt: nil)
        next.items.append(item)
        if let key { next.requests[key] = item.id }
        try save(next)
        return item
    }


    /// Each refresh saves pending invitations and promoted todos in the same transaction.
    @discardableResult
    func importInvitations(_ found: [XiaInvitation], removing removed: Set<String> = [], at now: Date) throws -> Bool {
        var next = try load()
        let previous = next.invitations ?? []
        let previousDecisions = next.invitationDecisions ?? [:]
        var pending = previous.filter { $0.expiresAt > now && !removed.contains($0.id) }
        let decisions = previousDecisions.filter { $0.value > now }
        var itemIDs = Set(next.items.compactMap(\.invitationID))
        var promoted = false

        for invitation in found where invitation.expiresAt > now {
            guard decisions[invitation.id] == nil, !itemIDs.contains(invitation.id) else { continue }
            if next.items.contains(where: { item in
                guard item.invitationMatchKey == invitation.matchKey else { return false }
                if let due = invitation.dueAt { return item.dueAt.map { abs($0.timeIntervalSince(due)) < 60 } ?? false }
                return abs(item.createdAt.timeIntervalSince(invitation.observedAt)) < 12 * 3_600
            }) { continue }
            let nearbyUnanchored = pending.firstIndex {
                $0.matchKey == invitation.matchKey && ($0.dueAt == nil || invitation.dueAt == nil)
                    && abs($0.observedAt.timeIntervalSince(invitation.observedAt)) < 12 * 3_600
            }
            if let nearbyUnanchored {
                let earlier = pending[nearbyUnanchored]
                if invitation.dueAt == nil || earlier.dueAt != nil { continue }
                pending.remove(at: nearbyUnanchored)
            }
            if invitation.confirmed, invitation.dueAt != nil {
                pending.removeAll { $0.id == invitation.id }
                next.items.append(Self.invitationItem(invitation, title: invitation.title, dueAt: invitation.dueAt, placeID: nil, createdAt: now))
                itemIDs.insert(invitation.id)
                promoted = true
            } else if !pending.contains(where: { $0.id == invitation.id }) {
                pending.append(invitation)
            }
        }
        pending = Array(pending.sorted { $0.observedAt > $1.observedAt }.prefix(30))
        if !promoted, pending == previous, decisions == previousDecisions { return false }
        next.invitations = pending
        next.invitationDecisions = decisions
        try save(next)
        return promoted
    }

    func confirmInvitation(id: String, title: String, dueAt: Date?, placeID: UUID? = nil, at now: Date = .now) throws {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...280).contains(title.count) else { throw XiaTodayError.emptyTitle }
        var next = try load()
        guard let invitation = next.invitations?.first(where: { $0.id == id && $0.expiresAt > now }),
              !next.items.contains(where: { $0.invitationID == id }) else { throw XiaTodayError.missingInvitation }
        if let placeID, !next.places.contains(where: { $0.id == placeID }) { throw XiaTodayError.missingPlace }
        next.items.append(Self.invitationItem(invitation, title: title, dueAt: dueAt, placeID: placeID, createdAt: now))
        next.invitations?.removeAll { $0.id == id }
        try save(next)
    }

    func dismissInvitation(id: String) throws {
        var next = try load()
        guard let invitation = next.invitations?.first(where: { $0.id == id }) else { return }
        next.invitations?.removeAll { $0.id == id }
        var decisions = next.invitationDecisions ?? [:]
        decisions[id] = invitation.expiresAt
        next.invitationDecisions = decisions
        try save(next)
    }

    private static func invitationItem(_ invitation: XiaInvitation, title: String, dueAt: Date?, placeID: UUID?,
                                       createdAt: Date) -> XiaTodayItem {
        XiaTodayItem(id: UUID(), title: title, createdAt: createdAt, dueAt: dueAt, placeID: placeID,
                     evidence: invitation.evidence, completedAt: nil, invitationID: invitation.id,
                     invitationPlace: invitation.place, invitationMatchKey: invitation.matchKey)
    }

    func rename(id: UUID, title: String) throws {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...280).contains(title.count) else { throw XiaTodayError.emptyTitle }
        var next = try load()
        guard let index = next.items.firstIndex(where: { $0.id == id }) else { throw XiaTodayError.missingItem }
        guard next.items[index].title != title else { return }
        if next.requests.values.contains(id) {
            var originals = next.originalRequestTitles ?? [:]
            if originals[id.uuidString] == nil { originals[id.uuidString] = next.items[index].title }
            next.originalRequestTitles = originals
        }
        next.items[index].title = title
        try save(next)
    }

    func complete(id: UUID) throws {
        try setCompleted(id: id, completed: true)
    }

    func setCompleted(id: UUID, completed: Bool) throws {
        var next = try load()
        guard let index = next.items.firstIndex(where: { $0.id == id }) else { throw XiaTodayError.missingItem }
        guard next.items[index].isCompleted != completed else { return }
        next.items[index].completedAt = completed ? .now : nil
        if completed {
            if next.items[index].reminder.phase == .arrivalQueued {
                next.items[index].reminder.phase = .waiting
                next.items[index].reminder.visitID = nil
            }
            let timerFired = next.items[index].reminder.timerAccepted && (next.items[index].dueAt ?? .distantFuture) <= .now
            if timerFired { next.items[index].reminder.phase = .issued }
            next.items[index].reminder.timerAccepted = false
        }
        try save(next)
    }

    func stopReminding(id: UUID) throws {
        var next = try load()
        guard let index = next.items.firstIndex(where: { $0.id == id }) else { throw XiaTodayError.missingItem }
        next.items[index].reminder = .init(phase: .disabled, timerAccepted: false, visitID: nil)
        try save(next)
    }

    @discardableResult
    func addPlace(label: String) throws -> XiaTodayPlace {
        let label = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...80).contains(label.count) else { throw XiaTodayError.missingPlace }
        var next = try load()
        if let existing = next.places.first(where: { $0.label.caseInsensitiveCompare(label) == .orderedSame }) {
            return existing
        }
        let place = XiaTodayPlace(id: UUID(), label: label)
        next.places.append(place)
        try save(next)
        return place
    }

    func recordVisit(placeID: UUID, kind: XiaTodayVisitKind, at: Date = .now, historical: Bool = false) throws {
        var next = try load()
        guard next.places.contains(where: { $0.id == placeID }) else { throw XiaTodayError.missingPlace }
        let latest = next.visits.last { $0.placeID == placeID && (!$0.historical || historical) }
        if let latest, latest.kind == kind, latest.at <= at { return }
        if next.visits.contains(where: { $0.placeID == placeID && $0.kind == kind && $0.at == at && $0.historical == historical }) {
            return
        }
        let visit = XiaTodayVisit(id: UUID(), placeID: placeID, kind: kind, at: at, historical: historical)
        next.visits.insert(visit, at: next.visits.firstIndex { $0.at > at } ?? next.visits.endIndex)
        if kind == .arrival, !historical, latest.map({ $0.at <= at }) ?? true {
            for index in next.items.indices {
                let item = next.items[index]
                guard !item.isCompleted, item.placeID == placeID, item.createdAt <= at, item.reminder.phase == .waiting else { continue }
                if item.reminder.timerAccepted && (item.dueAt ?? .distantFuture) <= at {
                    next.items[index].reminder.phase = .issued
                } else {
                    next.items[index].reminder.phase = .arrivalQueued
                    next.items[index].reminder.visitID = visit.id
                }
            }
        }
        try save(next)
    }

    func correctVisit(id: UUID, to placeID: UUID?) throws {
        var next = try load()
        if let placeID, !next.places.contains(where: { $0.id == placeID }) { throw XiaTodayError.missingPlace }
        guard let index = next.visits.firstIndex(where: { $0.id == id }) else { throw XiaTodayError.missingVisit }
        guard next.visits[index].placeID != placeID else { return }
        if let placeID { next.visits[index].placeID = placeID }
        else { next.visits.remove(at: index) }
        for index in next.items.indices where next.items[index].reminder.visitID == id {
            next.items[index].reminder.visitID = nil
            if next.items[index].reminder.phase == .arrivalQueued { next.items[index].reminder.phase = .waiting }
        }
        try save(next)
    }

    func pendingReminders(at now: Date) -> [PendingReminder] {
        items.compactMap { item in
            guard !item.isCompleted else { return nil }
            switch item.reminder.phase {
            case .arrivalQueued: return PendingReminder(itemID: item.id, at: nil)
            case .waiting:
                guard let due = item.dueAt, due > now else { return nil }
                return PendingReminder(itemID: item.id, at: due)
            case .issued, .disabled: return nil
            }
        }
    }

    func acceptReminder(_ request: PendingReminder, delivered: Bool = false) throws {
        var next = try load()
        guard let index = next.items.firstIndex(where: { $0.id == request.itemID }) else { return }
        let item = next.items[index]
        guard !item.isCompleted else { return }
        if delivered, item.reminder.phase == .waiting || item.reminder.phase == .arrivalQueued {
            next.items[index].reminder.phase = .issued
        } else if request.at == nil, item.reminder.phase == .arrivalQueued {
            next.items[index].reminder.phase = .issued
        } else if let at = request.at, at == item.dueAt, item.reminder.phase == .waiting, !item.reminder.timerAccepted {
            next.items[index].reminder.timerAccepted = true
        } else { return }
        try save(next)
    }

    func finishElapsedTimers(at now: Date) throws {
        var next = try load()
        var changed = false
        for index in next.items.indices {
            let item = next.items[index]
            if item.reminder.phase == .waiting, item.reminder.timerAccepted, let due = item.dueAt, due <= now {
                next.items[index].reminder.phase = .issued
                changed = true
            }
        }
        if changed { try save(next) }
    }

    private func load() throws -> State {
        if let stored { return stored }
        let next: State
        do { next = try JSONDecoder().decode(State.self, from: Data(contentsOf: fileURL)) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { next = State() }
        stored = next
        loadError = nil
        return next
    }

    private func save(_ next: State) throws {
        let data = try JSONEncoder().encode(next)
        let folder = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        #if os(iOS)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var protectedFolder = folder
        try protectedFolder.setResourceValues(values)
        try data.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: fileURL, options: .atomic)
        #endif
        stored = next
    }
}
