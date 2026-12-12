import Foundation
import Observation

enum XiaTodayEvidence: Codable, Equatable, Sendable {
    case history(entryID: Int64, appBundleID: String, at: Date)
    case notification(entryID: Int64, appBundleID: String, at: Date)

    var record: (id: Int64, app: String, at: Date, kind: String) {
        switch self {
        case let .history(id, app, at): (id, app, at, "screen")
        case let .notification(id, app, at): (id, app, at, "notification")
        }
    }

    func matches(_ entry: HistoryEntry) -> Bool {
        let row = record
        return entry.id == row.id && entry.app == row.app && entry.source == row.kind && entry.at == row.at
    }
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

enum XiaInvitationStatus: String, Codable, Equatable, Sendable {
    case tentative, confirmed
}

struct XiaTodayCoordinates: Codable, Equatable, Sendable {
    let latitude: Double
    let longitude: Double

    var valid: Bool { latitude.isFinite && longitude.isFinite && (-90.0...90.0).contains(latitude) && (-180.0...180.0).contains(longitude) }
}

struct XiaTodayDetails: Codable, Equatable, Sendable {
    var scheduleDay: Date? = nil
    var scheduleText: String? = nil
    var invitationPlace: String? = nil
    var address: String? = nil
    var coordinates: XiaTodayCoordinates? = nil
    var note: String? = nil
}

struct XiaTodayItem: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    var title: String
    let createdAt: Date
    var dueAt: Date?
    var placeID: UUID?
    let evidence: XiaTodayEvidence?
    var completedAt: Date?
    var invitationID: String? = nil
    var invitationPlace: String? = nil
    var invitationMatchKey: String? = nil
    var invitationStatus: XiaInvitationStatus? = nil
    var scheduleDay: Date? = nil
    var scheduleText: String? = nil
    var address: String? = nil
    var coordinates: XiaTodayCoordinates? = nil
    var note: String? = nil
    fileprivate var invitationContext: XiaInvitation.Context? = nil
    // Only an exact pointer. Never copy captured text into the task's JSON file.
    fileprivate(set) var refinementEvidence: XiaTodayEvidence? = nil
    fileprivate var invitationAliases: [String]? = nil
    fileprivate var userEditedSchedule: Bool? = nil
    fileprivate var userEditedVenue: Bool? = nil
    fileprivate var reminder: Reminder = .idle

    var placementDate: Date? { dueAt ?? scheduleDay }
    var scheduleDateUnverified: Bool { placementDate == nil && scheduleText != nil }
    var isCompleted: Bool { completedAt != nil }
    var reminderEnabled: Bool { reminder.phase != .disabled && reminder.phase != .issued }
    var reminderStopped: Bool { reminder.phase == .disabled }

    func references(_ source: XiaTodayEvidence) -> Bool {
        evidence == source || refinementEvidence == source
    }

    /// A screen may show an old conversation. Only offer this date as an explicit choice.
    var suggestedDay: Date? {
        guard scheduleDateUnverified, userEditedSchedule != true else { return nil }
        return invitationContext?.dayHint
    }

    var suggestedClock: Date? {
        guard let suggestedDay else { return nil }
        return invitationContext?.exactTime(on: suggestedDay)
    }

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
    case emptyTitle, missingPlace, missingItem, invalidRequest, conflictingRequest, missingVisit, missingInvitation, invalidDetails

    var errorDescription: String? {
        switch self {
        case .emptyTitle: "请输入 1 到 280 个字的待办标题。"
        case .missingPlace: "找不到这个地点。"
        case .missingItem: "找不到这件待办。"
        case .invalidRequest: "无法识别这次添加请求。"
        case .conflictingRequest: "这次添加请求已用于另一件待办。"
        case .missingVisit: "找不到这条到访记录。"
        case .missingInvitation: "这条邀约已经处理、过期或来源权限已变更。"
        case .invalidDetails: "时间、地点或备注格式无效，或内容太长。"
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
        var originalRequests: [String: Request]?
        var invitations: [XiaInvitation]?
        var invitationDecisions: [String: Date]?
    }

    private struct Request: Codable, Equatable {
        let title: String
        let dueAt: Date?
        let placeID: UUID?
        let evidence: XiaTodayEvidence?
        let details: XiaTodayDetails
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
        dueAt suppliedDueAt: Date? = nil,
        placeID: UUID? = nil,
        evidence: XiaTodayEvidence? = nil,
        requestID: String? = nil,
        details: XiaTodayDetails? = nil
    ) throws -> XiaTodayItem {
        let title = try Self.validTitle(title)
        var dueAt = suppliedDueAt
        var values = details ?? XiaTodayDetails()
        if details == nil, requestID == nil, evidence == nil, dueAt == nil {
            let now = Date.now
            let inferred = XiaInvitation.manualSchedule(in: title, now: now)
            dueAt = XiaInvitation.manualDueDate(in: title, now: now)
            values.scheduleDay = inferred.day
            values.scheduleText = inferred.text
        }
        values = try Self.normalizedDetails(values, dueAt: dueAt)
        var next = try load()
        let request = Request(title: title, dueAt: dueAt, placeID: placeID, evidence: evidence, details: values)
        let key = requestID?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let key {
            guard (1...200).contains(key.count) else { throw XiaTodayError.invalidRequest }
            if let id = next.requests[key], let item = next.items.first(where: { $0.id == id }) {
                let original = next.originalRequests?[id.uuidString]
                    ?? Self.request(for: item, title: next.originalRequestTitles?[id.uuidString])
                guard original == request else { throw XiaTodayError.conflictingRequest }
                return item
            }
        }
        if let placeID, !next.places.contains(where: { $0.id == placeID }) { throw XiaTodayError.missingPlace }
        var item = XiaTodayItem(id: UUID(), title: title, createdAt: .now, dueAt: dueAt, placeID: placeID,
                                evidence: evidence, completedAt: nil)
        Self.apply(values, to: &item)
        next.items.append(item)
        if let key {
            next.requests[key] = item.id
            var originals = next.originalRequests ?? [:]
            originals[item.id.uuidString] = request
            next.originalRequests = originals
        }
        try save(next)
        return item
    }

    /// Imports or refines one item per event without using its vague time to start a timer.
    @discardableResult
    func importInvitations(_ found: [XiaInvitation], removing removed: Set<String> = [], at now: Date) throws -> Bool {
        var next = try load()
        let previous = next.invitations ?? []
        let previousDecisions = next.invitationDecisions ?? [:]
        var pending = previous.filter { $0.expiresAt > now && !removed.contains($0.id) }
        let decisions = previousDecisions.filter { $0.value > now }
        var itemsChanged = false

        // Restore accents from the original record before comparing any other
        // chat. The order of the new messages must not decide a legacy name.
        for index in next.items.indices {
            let item = next.items[index]
            guard let id = item.invitationID, let context = item.invitationContext, context.threadLabel == nil,
                  let source = found.first(where: { $0.evidence == item.evidence && $0.legacyID == id }),
                  let label = source.context?.threadLabel else { continue }
            next.items[index].invitationContext?.threadLabel = label
            itemsChanged = true
        }
        for index in pending.indices where pending[index].legacyID == nil {
            let old = pending[index]
            if let source = found.first(where: { $0.evidence == old.evidence && $0.legacyID == old.id }) {
                pending[index] = source
            }
        }

        for invitation in found where invitation.expiresAt > now {
            guard decisions[invitation.id] == nil else { continue }
            // Older dismissals for a venue carry no chat identity. Don't silently
            // suppress another chat or auto-create a previously dismissed reminder.
            let legacyDismissed = invitation.legacyID.flatMap { decisions[$0] } != nil
            if legacyDismissed, invitation.context?.placeKey == nil, invitation.context != nil { continue }
            let mayConfirm = invitation.confirmed && !legacyDismissed
            let known = next.items.indices.filter { Self.matches(invitation, item: next.items[$0]) }
            let matchingPending = pending.indices.filter { Self.matches(invitation, proposal: pending[$0]) }
            if known.count == 1, let index = known.first {
                if mayConfirm, Self.refine(&next.items[index], with: invitation, at: now) { itemsChanged = true }
                if matchingPending.count == 1, let index = matchingPending.first { pending.remove(at: index) }
                continue
            }
            // Multiple plausible items are kept separate. The owner can review the new proposal.
            if mayConfirm, known.isEmpty, matchingPending.count <= 1 {
                let prior = matchingPending.first.map { pending.remove(at: $0) }
                let details = XiaTodayDetails(scheduleDay: invitation.scheduleDay ?? prior?.scheduleDay,
                                              scheduleText: invitation.timeText, invitationPlace: invitation.place ?? prior?.place,
                                              address: invitation.address ?? prior?.address)
                var item = Self.invitationItem(invitation, proposal: details, title: invitation.title,
                                               dueAt: invitation.dueAt, placeID: nil, createdAt: now)
                if let prior, prior.id != invitation.id { item.invitationAliases = [prior.id] }
                next.items.append(item)
                itemsChanged = true
            } else if matchingPending.count == 1, let index = matchingPending.first {
                let prior = pending[index]
                let isMorePrecise = prior.dueAt == nil && invitation.dueAt != nil ||
                    prior.scheduleDay == nil && invitation.scheduleDay != nil || prior.place == nil && invitation.place != nil
                if isMorePrecise || prior.id == invitation.legacyID { pending[index] = invitation }
            } else if !pending.contains(where: { $0.id == invitation.id }) {
                pending.append(invitation)
            }
        }
        pending = Array(pending.sorted { $0.observedAt > $1.observedAt }.prefix(30))
        if !itemsChanged, pending == previous, decisions == previousDecisions { return false }
        next.invitations = pending
        next.invitationDecisions = decisions
        try save(next)
        return itemsChanged
    }

    func confirmInvitation(id: String, title: String, dueAt: Date?, placeID: UUID? = nil,
                           details: XiaTodayDetails? = nil, at now: Date = .now) throws {
        let title = try Self.validTitle(title)
        var next = try load()
        guard let invitation = next.invitations?.first(where: { $0.id == id && $0.expiresAt > now }),
              !next.items.contains(where: { Self.matches(invitation, item: $0) }) else { throw XiaTodayError.missingInvitation }
        if let placeID, !next.places.contains(where: { $0.id == placeID }) { throw XiaTodayError.missingPlace }
        let values = try details.map { try Self.normalizedDetails($0, dueAt: dueAt) }
        var item = Self.invitationItem(invitation, proposal: values, title: title, dueAt: dueAt, placeID: placeID, createdAt: now)
        if let values {
            if values.scheduleDay != invitation.scheduleDay || values.scheduleText != invitation.timeText || dueAt != invitation.dueAt {
                item.userEditedSchedule = true
            }
            if values.invitationPlace != invitation.place || values.address != invitation.address ||
                values.coordinates != nil || placeID != nil { item.userEditedVenue = true }
        }
        next.items.append(item)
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

    func acceptSuggestedDay(id: UUID, expectedDay: Date, expectedClock: Date?, now: Date = .now,
                            calendar: Calendar = .current) throws {
        var next = try load()
        guard let index = next.items.firstIndex(where: { $0.id == id }) else { throw XiaTodayError.missingItem }
        var item = next.items[index]
        guard !item.isCompleted, item.suggestedDay == expectedDay, item.suggestedClock == expectedClock,
              expectedDay >= calendar.startOfDay(for: now), expectedClock.map({ $0 > now }) ?? true else {
            throw XiaTodayError.invalidDetails
        }
        item.scheduleDay = expectedDay
        item.dueAt = expectedClock
        // A confirmed day can still receive a later precise time for the same event.
        if expectedClock != nil {
            item.userEditedSchedule = true
            if item.reminder.phase != .disabled { item.reminder = .idle }
        }
        next.items[index] = item
        try save(next)
    }

    func updateItem(id: UUID, title: String, dueAt: Date?, scheduleDay: Date?, scheduleText: String?,
                    invitationPlace: String?, address: String?, coordinates: XiaTodayCoordinates?, note: String?,
                    placeID: UUID?, confirmInvitation: Bool = false) throws {
        let title = try Self.validTitle(title)
        let proposed = XiaTodayDetails(scheduleDay: scheduleDay, scheduleText: scheduleText, invitationPlace: invitationPlace,
                                       address: address, coordinates: coordinates, note: note)
        let values = try Self.normalizedDetails(proposed, dueAt: dueAt)
        var next = try load()
        guard let index = next.items.firstIndex(where: { $0.id == id }) else { throw XiaTodayError.missingItem }
        if let placeID, !next.places.contains(where: { $0.id == placeID }) { throw XiaTodayError.missingPlace }
        let old = next.items[index]
        var item = old
        if old.dueAt != dueAt || old.scheduleDay != values.scheduleDay || old.scheduleText != values.scheduleText {
            if old.invitationID != nil { item.userEditedSchedule = true }
        }
        if old.invitationPlace != values.invitationPlace || old.address != values.address ||
            old.coordinates != values.coordinates || old.placeID != placeID {
            if old.invitationID != nil { item.userEditedVenue = true }
        }
        if (old.dueAt != dueAt || old.placeID != placeID), item.reminder.phase != .disabled { item.reminder = .idle }
        item.title = title
        item.dueAt = dueAt
        item.placeID = placeID
        Self.apply(values, to: &item)
        if confirmInvitation, item.invitationStatus == .tentative { item.invitationStatus = .confirmed }
        guard item != old else { return }
        Self.rememberOriginalRequest(old, in: &next)
        next.items[index] = item
        try save(next)
    }

    func rename(id: UUID, title: String) throws {
        let title = try Self.validTitle(title)
        var next = try load()
        guard let index = next.items.firstIndex(where: { $0.id == id }) else { throw XiaTodayError.missingItem }
        let old = next.items[index]
        guard old.title != title else { return }
        Self.rememberOriginalRequest(old, in: &next)
        next.items[index].title = title
        try save(next)
    }

    private static func invitationItem(_ invitation: XiaInvitation, proposal: XiaTodayDetails?, title: String,
                                       dueAt: Date?, placeID: UUID?, createdAt: Date) -> XiaTodayItem {
        var item = XiaTodayItem(id: UUID(), title: title, createdAt: createdAt, dueAt: dueAt, placeID: placeID,
                               evidence: invitation.evidence, completedAt: nil, invitationID: invitation.id,
                               invitationMatchKey: invitation.matchKey, invitationStatus: .confirmed,
                               invitationContext: invitation.context)
        let details = proposal ?? XiaTodayDetails(scheduleDay: invitation.scheduleDay, scheduleText: invitation.timeText,
                                                  invitationPlace: invitation.place, address: invitation.address)
        apply(details, to: &item)
        return item
    }

    private static func matches(_ invitation: XiaInvitation, item: XiaTodayItem) -> Bool {
        guard let id = item.invitationID else { return false }
        let exact = id == invitation.id || item.invitationAliases?.contains(invitation.id) == true
        guard let context = item.invitationContext, let incoming = invitation.context else {
            return item.evidence == invitation.evidence && (exact || id == invitation.legacyID)
        }
        guard context.sameConversation(as: incoming) else { return false }
        return exact || id == invitation.legacyID || context.matches(incoming)
    }

    private static func matches(_ invitation: XiaInvitation, proposal: XiaInvitation) -> Bool {
        let exact = invitation.id == proposal.id || proposal.id == invitation.legacyID
        guard let incoming = invitation.context, let prior = proposal.context else {
            return proposal.evidence == invitation.evidence && exact
        }
        guard prior.sameConversation(as: incoming) else { return false }
        return exact || prior.matches(incoming)
    }

    private static func refine(_ item: inout XiaTodayItem, with invitation: XiaInvitation, at now: Date) -> Bool {
        let before = item
        if item.invitationID != invitation.id, item.invitationAliases?.contains(invitation.id) != true {
            item.invitationAliases = Array(((item.invitationAliases ?? []) + [invitation.id]).suffix(24))
        }
        guard !item.isCompleted else { return item != before }
        let incoming = invitation.context
        if item.userEditedSchedule != true {
            let knownDay = invitation.scheduleDay ?? item.scheduleDay
            let exact = invitation.dueAt ?? knownDay.flatMap { day in
                incoming?.exactTime(on: day) ?? item.invitationContext?.exactTime(on: day)
            }
            let isNewClock = incoming?.hour != nil && item.invitationContext?.hour == nil
            if item.dueAt == nil, let exact, exact > now {
                item.dueAt = exact
                if item.reminder.phase != .disabled { item.reminder = .idle }
            }
            if item.scheduleDay == nil { item.scheduleDay = invitation.scheduleDay }
            if isNewClock || item.scheduleText == nil {
                if invitation.scheduleDay == nil, let original = item.scheduleText,
                   !invitation.timeText.localizedCaseInsensitiveContains(original) {
                    item.scheduleText = "\(original) \(invitation.timeText)"
                } else {
                    item.scheduleText = invitation.timeText
                }
            }
        }
        if item.userEditedVenue != true {
            if item.invitationPlace == nil { item.invitationPlace = invitation.place }
            if item.address == nil { item.address = invitation.address }
        }
        if let prior = item.invitationContext, let incoming, prior.matches(incoming) {
            // A later place-only clarification must not erase the known clock, or vice versa.
            item.invitationContext = XiaInvitation.Context(
                app: prior.app, thread: prior.thread, kind: prior.kind, observedAt: prior.observedAt,
                dayHint: prior.dayHint ?? incoming.dayHint, placeKey: prior.placeKey ?? incoming.placeKey,
                timeZone: prior.timeZone, period: prior.period ?? incoming.period,
                hour: prior.hour ?? incoming.hour, minute: prior.minute ?? incoming.minute,
                threadLabel: prior.threadLabel ?? incoming.threadLabel
            )
        } else if item.invitationContext == nil {
            item.invitationContext = incoming
        }
        if item.evidence != invitation.evidence,
           item.dueAt != before.dueAt || item.scheduleDay != before.scheduleDay || item.scheduleText != before.scheduleText ||
           item.invitationPlace != before.invitationPlace || item.address != before.address {
            item.refinementEvidence = invitation.evidence
        }
        if item.invitationStatus == nil { item.invitationStatus = .confirmed }
        return item != before
    }

    private static func validTitle(_ value: String) throws -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...280).contains(trimmed.count) else { throw XiaTodayError.emptyTitle }
        return trimmed
    }

    private static func normalizedDetails(_ details: XiaTodayDetails, dueAt: Date?) throws -> XiaTodayDetails {
        func normalized(_ value: String?, limit: Int) throws -> String? {
            guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
            guard trimmed.count <= limit else { throw XiaTodayError.invalidDetails }
            return trimmed
        }
        guard dueAt?.timeIntervalSinceReferenceDate.isFinite != false,
              details.scheduleDay?.timeIntervalSinceReferenceDate.isFinite != false,
              details.coordinates?.valid != false else { throw XiaTodayError.invalidDetails }
        return try XiaTodayDetails(scheduleDay: details.scheduleDay, scheduleText: normalized(details.scheduleText, limit: 160),
                                    invitationPlace: normalized(details.invitationPlace, limit: 120),
                                    address: normalized(details.address, limit: 280), coordinates: details.coordinates,
                                    note: normalized(details.note, limit: 2_000))
    }

    private static func apply(_ details: XiaTodayDetails, to item: inout XiaTodayItem) {
        item.scheduleDay = details.scheduleDay
        item.scheduleText = details.scheduleText
        item.invitationPlace = details.invitationPlace
        item.address = details.address
        item.coordinates = details.coordinates
        item.note = details.note
    }

    private static func request(for item: XiaTodayItem, title: String? = nil) -> Request {
        Request(title: title ?? item.title, dueAt: item.dueAt, placeID: item.placeID, evidence: item.evidence,
                details: XiaTodayDetails(scheduleDay: item.scheduleDay, scheduleText: item.scheduleText,
                                         invitationPlace: item.invitationPlace, address: item.address,
                                         coordinates: item.coordinates, note: item.note))
    }

    private static func rememberOriginalRequest(_ item: XiaTodayItem, in state: inout State) {
        guard state.requests.values.contains(item.id), state.originalRequests?[item.id.uuidString] == nil else { return }
        var originals = state.originalRequests ?? [:]
        originals[item.id.uuidString] = request(for: item, title: state.originalRequestTitles?[item.id.uuidString])
        state.originalRequests = originals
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

    func resumeReminding(id: UUID, now: Date = .now) throws {
        var next = try load()
        guard let index = next.items.firstIndex(where: { $0.id == id }) else { throw XiaTodayError.missingItem }
        let item = next.items[index]
        guard item.reminderStopped, !item.isCompleted, item.placeID != nil || (item.dueAt ?? .distantPast) > now else {
            throw XiaTodayError.invalidDetails
        }
        next.items[index].reminder = .idle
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
