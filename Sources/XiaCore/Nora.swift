import Foundation

public struct NoraQuery: Decodable, Sendable {
    public enum Operation: String, Decodable, Sendable {
        case search, originals, conversation
    }

    public let operation: Operation
    public var sourceID: String?
    public var from: Date?
    public var through: Date?
    public var contact: String?
    public var keyword: String?
    public var item: String?
    public var limit: Int?
    public var recordIDs: [UUID]?
    public var conversation: String?

    public init(operation: Operation) {
        self.operation = operation
    }
}

public enum NoraQueryError: LocalizedError, Sendable {
    case missingRecordIDs, missingConversation, invalidDateRange

    public var errorDescription: String? {
        switch self {
        case .missingRecordIDs: "请选择 1–50 条记录。"
        case .missingConversation: "请输入来源 App 和会话。"
        case .invalidDateRange: "结束时间须晚于开始时间。"
        }
    }
}

public struct NoraReadOnly: Sendable {
    public let store: RecordStore

    public init(store: RecordStore) {
        self.store = store
    }

    public func search(_ query: RecordQuery = .init()) async throws -> [RecordSummary] {
        try await store.search(query)
    }

    public func originals(recordIDs: [UUID]) async throws -> [OriginalRecord] {
        guard (1...50).contains(recordIDs.count) else { throw NoraQueryError.missingRecordIDs }
        return try await store.originals(recordIDs: recordIDs)
    }

    public func response(to query: NoraQuery) async throws -> String {
        if let from = query.from, let through = query.through, through < from {
            throw NoraQueryError.invalidDateRange
        }
        switch query.operation {
        case .search:
            let records = try await search(.init(
                sourceID: query.sourceID, from: query.from, through: query.through,
                contact: query.contact, keyword: query.keyword, item: query.item,
                limit: max(1, min(100, query.limit ?? 30))
            ))
            return try Self.makeJSON(SearchResponse(records: records))
        case .originals:
            let records = try await originals(recordIDs: query.recordIDs ?? [])
            let available = Set(records.map(\.record.id))
            let unavailable = (query.recordIDs ?? []).filter { !available.contains($0) }
            return try Self.makeJSON(OriginalsResponse(records: records, unavailableRecordIDs: unavailable))
        case .conversation:
            guard let sourceID = query.sourceID, !sourceID.isEmpty,
                  let name = query.conversation, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw NoraQueryError.missingConversation
            }
            let original = try await store.conversation(sourceID: sourceID, conversation: name,
                                                        from: query.from, through: query.through)
            return try Self.makeJSON(ConversationResponse(result: original))
        }
    }

    public static func decode(_ data: Data) throws -> NoraQuery {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(NoraQuery.self, from: data)
    }

    private static func makeJSON(_ value: some Encodable) throws -> String {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try encoder.encode(value), as: UTF8.self)
    }
}

private struct SearchResponse: Encodable {
    let schemaVersion = 1
    let records: [RecordSummary]
}

private struct OriginalsResponse: Encodable {
    let schemaVersion = 1
    let records: [OriginalRecord]
    let unavailableRecordIDs: [UUID]
}

private struct ConversationResponse: Encodable {
    let schemaVersion = 1
    let result: ConversationOriginal?

    var available: Bool { result != nil }

    enum CodingKeys: String, CodingKey { case schemaVersion, result, available }

    func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(schemaVersion, forKey: .schemaVersion)
        try values.encode(result, forKey: .result)
        try values.encode(available, forKey: .available)
    }
}
