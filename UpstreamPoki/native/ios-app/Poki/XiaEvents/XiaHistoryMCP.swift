import Foundation
import PokiCore
import UIKit

/// Hosts the read-only queries inside the already paired and permission-checked MCP connection.
@MainActor
enum XiaHistoryMCP {
    private static let responseBytes = 3_500

    static func summaryRevision() -> UInt64? {
        guard UIApplication.shared.isProtectedDataAvailable, !XiaHistoryPolicy.allowedApps(.summary).isEmpty else { return nil }
        return HistoryCapture.summaryAccessRevision
    }

    static func originalRevision() -> UInt64? {
        guard UIApplication.shared.isProtectedDataAvailable, !HistoryCapture.shared.screenOff, !originalApps().isEmpty else { return nil }
        return HistoryCapture.summaryAccessRevision
    }

    static func summaries(_ arguments: JSON) async throws -> JSON {
        guard let revision = summaryRevision() else { throw XiaTodoMCPError.accessDenied }
        let now = Date()
        let allowed = XiaHistoryPolicy.allowedApps(.summary)
        let app = arguments["app_bundle_id"]?.string?.lowercased()
        let apps = app.map { allowed.intersection([$0]) } ?? allowed
        let start = try date(arguments["start"]) ?? Calendar.current.startOfDay(for: now)
        let end = try date(arguments["end"]) ?? now.addingTimeInterval(1)
        guard start < end else { throw XiaTodoMCPError.invalidArguments }
        let before = try arguments["cursor"].map { value in
            guard let string = value.string, let parsed = Int64(string), parsed > 0 else { throw XiaTodoMCPError.invalidArguments }
            return parsed
        } ?? Int64.max
        let limit = try limit(arguments["limit"], allowed: 1...50, defaultsTo: 12)
        let query = String((arguments["query"]?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(160))
        await XiaNotificationInbox.shared.drain()
        let rows = await HistoryStore.shared.indexedHistory(from: start, to: end, before: before, apps: apps,
                                                             query: XiaHistoryFacts.normalizedQuery(query), limit: 512)
        guard summaryRevision() == revision else { throw XiaTodoMCPError.accessDenied }
        let rowsAllowed = rows.filter { canShare($0.app, source: $0.source, rule: .summary) }
        var response: [JSON] = []
        var last: Int64?
        var more = false
        for row in rowsAllowed {
            let value = summary(row)
            let withRow = packet("summaries", response + [value], cursor: String(row.id))
            if response.count >= limit || withRow.data().count > responseBytes {
                more = true
                break
            }
            response.append(value)
            last = row.id
        }
        // Pages can contain many locally indexed records of a capture source that has since been
        // turned off. The scan cursor still advances without returning their identifiers as evidence.
        if !more, rows.count == 512 { more = true; last = rows.last?.id }
        return packet("summaries", response, cursor: more ? last.map(String.init) : nil)
    }

    static func originals(_ arguments: JSON) async throws -> JSON {
        guard let revision = originalRevision() else { throw XiaTodoMCPError.accessDenied }
        guard let rawIDs = arguments["source_ids"]?.array, (1...20).contains(rawIDs.count) else { throw XiaTodoMCPError.invalidArguments }
        let ids = try Set(rawIDs.map { value -> SourceID in
            guard let string = value.string, let id = SourceID(string) else { throw XiaTodoMCPError.invalidArguments }
            return id
        })
        let count = try limit(arguments["limit"], allowed: 1...20, defaultsTo: 6)
        let cursor = try arguments["cursor"].map { value in
            guard let string = value.string, let parsed = RawCursor(string) else { throw XiaTodoMCPError.invalidArguments }
            return parsed
        }
        let apps = originalApps()
        let candidates = await HistoryStore.shared.xiaOriginals(ids: Set(ids.map(\.number)), apps: apps)
        guard originalRevision() == revision, originalApps() == apps else { throw XiaTodoMCPError.accessDenied }
        let rows = candidates.filter {
            apps.contains($0.app.lowercased()) && ids.contains(SourceID(number: $0.id, kind: $0.source))
                && canShare($0.app, source: $0.source, rule: .original)
        }
        let startRow = try cursor.map { position in
            guard let index = rows.firstIndex(where: { $0.id == position.id }) else { throw XiaTodoMCPError.staleCursor }
            return index
        } ?? 0
        var output: [JSON] = []
        for index in rows.indices.dropFirst(startRow) {
            let row = rows[index]
            let fields = rawFields(row)
            let startField = index == startRow ? cursor?.field ?? 0 : 0
            if cursor != nil, index == startRow, !fields.indices.contains(startField) {
                throw XiaTodoMCPError.staleCursor
            }
            for field in fields.indices.dropFirst(startField) {
                let part = fields[field]
                var offset = index == startRow && field == startField ? cursor?.offset ?? 0 : 0
                let scalars = part.text.unicodeScalars
                guard offset < scalars.count else { throw XiaTodoMCPError.staleCursor }
                var remaining = scalars.dropFirst(offset)
                while !remaining.isEmpty {
                    let piece = remaining.prefix(220)
                    let position = RawCursor(id: row.id, field: field, offset: offset)
                    let previous = index > 0 ? rows[index - 1] : nil
                    let item = raw(row, label: part.label, text: String(String.UnicodeScalarView(piece)), offset: offset,
                                   previous: previous)
                    let candidate = packet("originals", output + [item], cursor: position.value)
                    if output.count >= count || candidate.data().count > responseBytes {
                        guard originalRevision() == revision, originalApps() == apps else { throw XiaTodoMCPError.accessDenied }
                        return packet("originals", output, cursor: position.value)
                    }
                    output.append(item)
                    offset += piece.count
                    remaining = remaining.dropFirst(piece.count)
                }
            }
        }
        guard originalRevision() == revision, originalApps() == apps else { throw XiaTodoMCPError.accessDenied }
        return packet("originals", output, cursor: nil)
    }

    static func todoEvidence(sourceID: String) async throws -> XiaTodayEvidence {
        guard let revision = summaryRevision() else { throw XiaTodoMCPError.accessDenied }
        guard let id = SourceID(sourceID) else { throw XiaTodoMCPError.invalidArguments }
        guard let row = await HistoryStore.shared.xiaEvidence(id: id.number), row.source == id.kind,
              summaryRevision() == revision, canShare(row.app, source: row.source, rule: .summary) else {
            throw XiaTodoMCPError.accessDenied
        }
        return row.source == "notification"
            ? .notification(entryID: id.number, appBundleID: row.app, at: row.at)
            : .history(entryID: id.number, appBundleID: row.app, at: row.at)
    }

    private static func canShare(_ app: String, source: String, rule: XiaHistorySharing) -> Bool {
        guard XiaHistoryPolicy.allows(rule, app: app) else { return false }
        if source == "notification" { return XiaHistoryPolicy.allows(.notification, app: app) }
        return source == "screen" && HistoryCapture.shared.enabled && HistoryCapture.shared.keeps(app)
    }

    private static func originalApps() -> Set<String> {
        if HistoryCapture.agentQueryRevision != nil, UIApplication.shared.applicationState != .background {
            return XiaHistoryPolicy.allowedApps(.original)
        }
        return XiaOriginalAccess.shared.activeApp.map { [$0] } ?? []
    }

    private static func summary(_ row: XiaIndexedHistory) -> JSON {
        var value = metadata(id: row.id, app: row.app, at: row.at, source: row.source, preview: row.preview)
        value["topics"] = .array(row.facts.topics.map(JSON.string))
        value["fields"] = .array(row.facts.fields.map { ["kind": .string($0.kind), "value": .string($0.value)] })
        value["understood_leads"] = .array(row.facts.leads.map(JSON.string))
        return .object(value)
    }

    private static func raw(_ row: HistoryEntry, label: String, text: String, offset: Int, previous: HistoryEntry?) -> JSON {
        var value = metadata(id: row.id, app: row.app, at: row.at, source: row.source, preview: row.notification?.preview ?? true)
        value["field"] = .string(label)
        value["text"] = .string(text)
        value["scalar_offset"] = .number(Double(offset))
        if let notice = row.notification { value["time_basis"] = .string(notice.timeBasis.rawValue) }
        if label == "body", offset == 0, row.source == "screen", let previous {
            let overlap = leadingOverlap(previous, row)
            value["continuity"] = .string(overlap > 0 ? "matching_boundary" : "gap_or_boundary_unconfirmed")
            if overlap > 0 { value["overlap_leading_lines"] = .number(Double(overlap)) }
        }
        return .object(value)
    }

    private static func leadingOverlap(_ previous: HistoryEntry, _ current: HistoryEntry) -> Int {
        guard previous.source == "screen", previous.app.caseInsensitiveCompare(current.app) == .orderedSame,
              current.at.timeIntervalSince(previous.at) <= 300 else { return 0 }
        let prior = previous.text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
        let next = current.text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
        let limit = min(prior.count, next.count, 40)
        guard limit >= 2 else { return 0 }
        return (2...limit).reversed().first { count in
            let prefix = next.prefix(count)
            return prior.suffix(count).elementsEqual(prefix) && prefix.filter { $0.count >= 12 }.count >= 2
        } ?? 0
    }

    private static func rawFields(_ row: HistoryEntry) -> [(label: String, text: String)] {
        let fields = [("title", row.title), ("subtitle", row.notification?.subtitle ?? ""),
                      ("sender", row.notification?.sender ?? ""), ("conversation", row.notification?.conversation ?? ""),
                      ("body", row.text)]
        return fields.compactMap { $0.1.isEmpty ? nil : (label: $0.0, text: $0.1) }
    }

    private static func metadata(id: Int64, app: String, at: Date, source: String, preview: Bool) -> [String: JSON] {
        ["source_id": .string("\(source):\(id)"), "app_bundle_id": .string(app),
         "at": .string(at.ISO8601Format()), "source": .string(source == "screen" ? "accessibility" : "notification"),
         "scope": .string(source == "screen" ? "observed_page" : preview ? "notification_preview" : "system_payload")]
    }

    private static func packet(_ field: String, _ content: [JSON], cursor: String?) -> JSON {
        var object: [String: JSON] = [field: .array(content)]
        if let cursor { object["next_cursor"] = .string(cursor) }
        return .object(object)
    }

    private static func date(_ value: JSON?) throws -> Date? {
        guard let value else { return nil }
        guard let text = value.string else { throw XiaTodoMCPError.invalidArguments }
        let parser = ISO8601DateFormatter()
        if let result = parser.date(from: text) { return result }
        parser.formatOptions.insert(.withFractionalSeconds)
        guard let result = parser.date(from: text) else { throw XiaTodoMCPError.invalidArguments }
        return result
    }

    private static func limit(_ value: JSON?, allowed: ClosedRange<Int>, defaultsTo: Int) throws -> Int {
        guard let value else { return defaultsTo }
        guard let count = value.double, count.rounded() == count, count >= Double(allowed.lowerBound),
              count <= Double(allowed.upperBound) else { throw XiaTodoMCPError.invalidArguments }
        return Int(count)
    }

    private struct SourceID: Hashable {
        let number: Int64
        let kind: String

        init(number: Int64, kind: String) { self.number = number; self.kind = kind }

        init?(_ value: String) {
            let parts = value.split(separator: ":", maxSplits: 1)
            guard parts.count == 2, parts[0] == "screen" || parts[0] == "notification",
                  let number = Int64(parts[1]), number > 0 else { return nil }
            self.init(number: number, kind: String(parts[0]))
        }
    }

    private struct RawCursor {
        let id: Int64
        let field: Int
        let offset: Int
        var value: String { "\(id):\(field):\(offset)" }

        init(id: Int64, field: Int, offset: Int) { self.id = id; self.field = field; self.offset = offset }

        init?(_ value: String) {
            let parts = value.split(separator: ":", maxSplits: 2)
            guard parts.count == 3, let id = Int64(parts[0]), let field = Int(parts[1]),
                  let offset = Int(parts[2]), id > 0, field >= 0, offset >= 0 else { return nil }
            self.init(id: id, field: field, offset: offset)
        }
    }
}
