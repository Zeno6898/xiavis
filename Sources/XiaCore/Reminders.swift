import Foundation

public struct SavedPlace: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let label: String
}

public enum VisitKind: String, Codable, Equatable, Sendable {
    case arrival
    case departure
}

public struct VisitEvent: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public fileprivate(set) var placeID: UUID
    public let kind: VisitKind
    public let at: Date
    public let isHistorical: Bool
}

public enum ReminderStatus: String, Codable, Equatable, Sendable {
    case waiting
    case queued
    case scheduled
    case skipped
    case disabled
}

public struct TaskCompletion: Codable, Equatable, Sendable {
    public let at: Date
    public let evidenceRecordID: UUID?
}

public struct FollowUpTask: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let title: String
    public let placeID: UUID
    public let evidenceRecordID: UUID
    public let createdAt: Date
    public fileprivate(set) var reminderStatus: ReminderStatus = .waiting
    public fileprivate(set) var reminderVisitID: UUID?
    public fileprivate(set) var completion: TaskCompletion?
}

public struct ArrivalReminder: Equatable, Identifiable, Sendable {
    public var id: UUID { taskID }
    public let taskID: UUID
    public let title: String
    public let placeLabel: String
    public let visitID: UUID
}

public struct VisitResult: Equatable, Sendable {
    public let visit: VisitEvent
    public let reminders: [ArrivalReminder]
    public let recorded: Bool
}

public struct ReminderSnapshot: Codable, Equatable, Sendable {
    public fileprivate(set) var places: [SavedPlace] = []
    public fileprivate(set) var visits: [VisitEvent] = []
    public fileprivate(set) var tasks: [FollowUpTask] = []
}

public enum ReminderStoreError: LocalizedError, Equatable, Sendable {
    case emptyLabel
    case emptyTaskTitle
    case placeNotFound
    case taskNotFound
    case visitNotFound
    case reminderNotQueued
    case reminderNotIssued

    public var errorDescription: String? {
        switch self {
        case .emptyLabel: "请输入地点名称。"
        case .emptyTaskTitle: "请输入待办标题。"
        case .placeNotFound: "找不到已确认的地点。"
        case .taskNotFound: "找不到待办。"
        case .visitNotFound: "找不到这条地点记录。"
        case .reminderNotQueued: "这条提醒还未进入待发送状态。"
        case .reminderNotIssued: "这件待办还没有触发提醒。"
        }
    }
}

public actor ReminderStore {
    private let url: URL
    private var state: ReminderSnapshot

    public init(url: URL) throws {
        self.url = url
        do {
            let bytes = try Data(contentsOf: url)
            state = try JSONDecoder().decode(ReminderSnapshot.self, from: bytes)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            state = ReminderSnapshot()
        }
    }

    public func snapshot() -> ReminderSnapshot {
        state
    }

    @discardableResult
    public func addPlace(label: String) throws -> SavedPlace {
        let label = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !label.isEmpty else { throw ReminderStoreError.emptyLabel }
        if let existing = state.places.first(where: { $0.label.caseInsensitiveCompare(label) == .orderedSame }) {
            return existing
        }

        let place = SavedPlace(id: UUID(), label: label)
        var next = state
        next.places.append(place)
        try save(next)
        return place
    }

    @discardableResult
    public func addTask(
        title: String,
        placeID: UUID,
        evidenceRecordID: UUID,
        at: Date = Date()
    ) throws -> FollowUpTask {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw ReminderStoreError.emptyTaskTitle }
        guard state.places.contains(where: { $0.id == placeID }) else {
            throw ReminderStoreError.placeNotFound
        }
        if let existing = state.tasks.first(where: {
            $0.title == title && $0.placeID == placeID &&
            $0.evidenceRecordID == evidenceRecordID && $0.completion == nil
        }) {
            return existing
        }

        let task = FollowUpTask(
            id: UUID(), title: title, placeID: placeID, evidenceRecordID: evidenceRecordID, createdAt: at
        )
        var next = state
        next.tasks.append(task)
        try save(next)
        return task
    }

    @discardableResult
    public func recordVisit(
        placeID: UUID,
        kind: VisitKind,
        at: Date = Date(),
        triggerReminders: Bool = true
    ) throws -> VisitResult {
        guard let place = state.places.first(where: { $0.id == placeID }) else {
            throw ReminderStoreError.placeNotFound
        }
        let latest = state.visits.last { $0.placeID == placeID }
        if let latest, latest.kind == kind, latest.at <= at, !latest.isHistorical || !triggerReminders {
            return VisitResult(visit: latest, reminders: [], recorded: false)
        }
        if let repeated = state.visits.last(where: {
            $0.placeID == placeID && $0.kind == kind && $0.at == at && (!$0.isHistorical || !triggerReminders)
        }) {
            return VisitResult(visit: repeated, reminders: [], recorded: false)
        }

        let visit = VisitEvent(id: UUID(), placeID: placeID, kind: kind, at: at, isHistorical: !triggerReminders)
        var next = state
        let insertion = next.visits.firstIndex { $0.at > at } ?? next.visits.endIndex
        next.visits.insert(visit, at: insertion)

        var reminders: [ArrivalReminder] = []
        if triggerReminders, kind == .arrival, latest.map({ $0.at <= at }) ?? true {
            for index in next.tasks.indices {
                let task = next.tasks[index]
                guard task.placeID == placeID, task.createdAt <= at,
                      task.completion == nil, task.reminderStatus == .waiting else { continue }
                next.tasks[index].reminderStatus = .queued
                next.tasks[index].reminderVisitID = visit.id
                reminders.append(ArrivalReminder(taskID: task.id, title: task.title, placeLabel: place.label, visitID: visit.id))
            }
        }
        try save(next)
        return VisitResult(visit: visit, reminders: reminders, recorded: true)
    }

    public func pendingReminders() -> [ArrivalReminder] {
        state.tasks.compactMap { task in
            guard task.completion == nil, task.reminderStatus == .queued,
                  let visitID = task.reminderVisitID,
                  let place = state.places.first(where: { $0.id == task.placeID }) else { return nil }
            return ArrivalReminder(taskID: task.id, title: task.title, placeLabel: place.label, visitID: visitID)
        }
    }

    public func markReminderScheduled(id: UUID) throws {
        let index = try taskIndex(id)
        switch state.tasks[index].reminderStatus {
        case .queued:
            var next = state
            next.tasks[index].reminderStatus = .scheduled
            try save(next)
        case .scheduled, .skipped, .disabled:
            return
        case .waiting:
            throw ReminderStoreError.reminderNotQueued
        }
    }

    public func completeTask(id: UUID, evidenceRecordID: UUID? = nil, at: Date = Date()) throws {
        let index = try taskIndex(id)
        guard state.tasks[index].completion == nil else { return }
        var next = state
        next.tasks[index].completion = TaskCompletion(at: at, evidenceRecordID: evidenceRecordID)
        try save(next)
    }

    public func skipReminder(id: UUID) throws {
        let index = try taskIndex(id)
        switch state.tasks[index].reminderStatus {
        case .queued, .scheduled:
            var next = state
            next.tasks[index].reminderStatus = .skipped
            try save(next)
        case .waiting:
            throw ReminderStoreError.reminderNotIssued
        case .skipped, .disabled:
            return
        }
    }

    public func disableReminder(id: UUID) throws {
        let index = try taskIndex(id)
        guard state.tasks[index].reminderStatus != .disabled else { return }
        var next = state
        next.tasks[index].reminderStatus = .disabled
        try save(next)
    }

    public func correctVisit(id: UUID, to placeID: UUID?) throws {
        if let placeID, !state.places.contains(where: { $0.id == placeID }) {
            throw ReminderStoreError.placeNotFound
        }
        guard let index = state.visits.firstIndex(where: { $0.id == id }) else {
            throw ReminderStoreError.visitNotFound
        }
        guard placeID != state.visits[index].placeID else { return }
        var next = state
        if let placeID {
            next.visits[index].placeID = placeID
        } else {
            next.visits.remove(at: index)
        }
        for index in next.tasks.indices where next.tasks[index].reminderVisitID == id {
            if next.tasks[index].reminderStatus == .queued {
                next.tasks[index].reminderStatus = .waiting
                next.tasks[index].reminderVisitID = nil
            } else if placeID == nil {
                next.tasks[index].reminderVisitID = nil
            }
        }
        try save(next)
    }

    private func taskIndex(_ id: UUID) throws -> Int {
        guard let index = state.tasks.firstIndex(where: { $0.id == id }) else {
            throw ReminderStoreError.taskNotFound
        }
        return index
    }

    private func save(_ next: ReminderSnapshot) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let bytes = try encoder.encode(next)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        #if os(iOS) || os(tvOS) || os(watchOS) || os(visionOS)
        try bytes.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try bytes.write(to: url, options: .atomic)
        #endif
        state = next
    }
}
