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
    case emptyTitle, missingPlace, missingItem, invalidRequest, conflictingRequest, missingVisit

    var errorDescription: String? {
        switch self {
        case .emptyTitle: "请输入 1 到 280 个字的待办标题。"
        case .missingPlace: "找不到这个地点。"
        case .missingItem: "找不到这件待办。"
        case .invalidRequest: "无法识别这次添加请求。"
        case .conflictingRequest: "这次添加请求已用于另一件待办。"
        case .missingVisit: "找不到这条到访记录。"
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
