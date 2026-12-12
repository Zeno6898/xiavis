import Foundation
import PokiCore
import UIKit

@MainActor
enum XiaRemoteTodos {
    nonisolated static let permissionKey = "xia.remoteTodoCreate"
    nonisolated static let readPermissionKey = "xia.remoteTodoRead"

    static var allowed: Bool {
        PokiStorage.live.defaults.bool(forKey: permissionKey) && UIApplication.shared.isProtectedDataAvailable
    }

    static var canRead: Bool {
        PokiStorage.live.defaults.bool(forKey: readPermissionKey) && UIApplication.shared.isProtectedDataAvailable
    }

    static func create(_ arguments: JSON) async throws -> JSON {
        guard allowed else { throw XiaTodoMCPError.accessDenied }
        guard let title = arguments["title"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines),
              !title.isEmpty, title.count <= 240,
              let requestID = arguments["idempotency_key"]?.string, !requestID.isEmpty, requestID.utf8.count <= 128 else {
            throw RequestError("请提供 1–240 字的标题与请求编号。")
        }
        let dueAt: Date?
        if let value = arguments["due_at"], !value.isNull {
            guard let date = value.string.flatMap(parseDate) else {
                throw RequestError("时间需要使用带时区的 ISO 8601 格式。")
            }
            dueAt = date
        } else { dueAt = nil }

        let placeID: UUID?
        if let value = arguments["place_id"], !value.isNull {
            guard let value = value.string, let id = UUID(uuidString: value) else {
                throw RequestError("请输入手机上已有的地点编号。")
            }
            placeID = id
        } else { placeID = nil }
        let evidence: XiaTodayEvidence?
        if let id = arguments["source_id"]?.string {
            evidence = try await XiaHistoryMCP.todoEvidence(sourceID: id)
        } else { evidence = nil }
        try Task.checkCancellation()
        guard allowed else { throw XiaTodoMCPError.accessDenied }
        let store = XiaTodayStore.shared
        let item: XiaTodayItem
        do {
            item = try store.add(title: title, dueAt: dueAt, placeID: placeID, evidence: evidence,
                                 requestID: "nora:\(requestID)")
        } catch XiaTodayError.conflictingRequest {
            throw XiaTodoMCPError.idempotencyConflict
        }
        XiaTodayLifecycle.shared.refreshReminders()
        var response = json(item)
        response["saved_on_device"] = true
        return .object(response)
    }

    static func today(_ arguments: JSON) throws -> JSON {
        guard canRead else { throw XiaTodoMCPError.accessDenied }
        let store = XiaTodayStore.shared
        store.reloadIfNeeded()
        if let error = store.loadError { throw RequestError(error) }
        let now = Date()
        let calendar = Calendar.current
        let tomorrow = calendar.dateInterval(of: .day, for: now)?.end ?? now
        let items = store.items.filter { item in
            if item.invitationID != nil, item.evidence == nil { return false }
            // Proposals, local quotations and waiting on someone else are not owner tasks.
            guard !item.needsReview, !item.inactive(at: now), !item.cancelled, !item.awaitingProgress,
                  item.follow?.kind != .other, item.follow?.containsExcerpt != true, item.follow?.priorStage != .waiting else { return false }
            for source in item.allEvidence {
                guard XiaInvitationRefresh.collectionAllowed(source), XiaHistoryMCP.summaryRevision() != nil,
                      XiaHistoryPolicy.allows(.summary, app: source.record.app) else { return false }
            }
            if let ended = item.completedAt { return calendar.isDate(ended, inSameDayAs: now) }
            return item.placementDate.map { $0 < tomorrow } ?? true
        }.sorted { lhs, rhs in
            if lhs.createdAt == rhs.createdAt { return lhs.id.uuidString < rhs.id.uuidString }
            return lhs.createdAt > rhs.createdAt
        }
        let start: Int
        if let cursor = arguments["cursor"]?.string {
            guard let id = UUID(uuidString: cursor), let index = items.firstIndex(where: { $0.id == id }) else {
                throw XiaTodoMCPError.staleCursor
            }
            start = index + 1
        } else { start = 0 }
        let count = arguments["limit"]?.double ?? 10
        guard (1...50).contains(count), count.rounded() == count else { throw RequestError("每页可查询 1–50 条待办。") }
        let limit = Int(count)
        var rows: [JSON] = []
        for item in items.dropFirst(start).prefix(limit) {
            let row = JSON.object(json(item))
            if !rows.isEmpty && JSON.array(rows + [row]).data().count > 3_000 { break }
            rows.append(row)
        }
        let end = start + rows.count
        let next = end < items.count && end > start ? JSON.string(items[end - 1].id.uuidString) : .null
        return ["todos": .array(rows), "next_cursor": next]
    }

    private static func json(_ item: XiaTodayItem) -> [String: JSON] {
        var row: [String: JSON] = ["id": .string(item.id.uuidString), "title": .string(item.title),
                                   "completed": .bool(item.isCompleted)]
        if let dueAt = item.dueAt { row["due_at"] = .string(ISO8601DateFormatter().string(from: dueAt)) }
        if let day = item.scheduleDay {
            let date = Calendar.current.dateComponents([.year, .month, .day], from: day)
            if let year = date.year, let month = date.month, let day = date.day {
                row["schedule_day"] = .string(String(format: "%04d-%02d-%02d", year, month, day))
            }
        }
        if let text = item.scheduleText {
            row["schedule_text"] = .string(text)
            row["schedule_date_unverified"] = .bool(item.scheduleDateUnverified)
        }
        if let status = item.invitationStatus { row["invitation_status"] = .string(status.rawValue) }
        if let place = item.invitationPlace { row["venue"] = .string(place) }
        if let address = item.address { row["address"] = .string(address) }
        if let placeID = item.placeID,
           let place = XiaTodayStore.shared.places.first(where: { $0.id == placeID }) {
            row["place_id"] = .string(place.id.uuidString)
            row["place"] = .string(place.label)
        }
        return row
    }

    private static func parseDate(_ value: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: value) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: value)
    }

    private struct RequestError: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }
}
