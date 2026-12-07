import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

public actor RecordStore {
    private let fileURL: URL
    private let lockURL: URL

    public init(fileURL: URL) throws {
        let parent = fileURL.deletingLastPathComponent()
        let fileManager = FileManager.default
        if !fileManager.fileExists(atPath: parent.path) {
            var attributes: [FileAttributeKey: Any] = [.posixPermissions: 0o700]
            #if os(iOS)
            attributes[.protectionKey] = FileProtectionType.completeUntilFirstUserAuthentication
            #endif
            try fileManager.createDirectory(at: parent, withIntermediateDirectories: true, attributes: attributes)
        }
        self.fileURL = fileURL
        self.lockURL = fileURL.appendingPathExtension("lock")
    }

    public func sources() throws -> [AppSource] {
        try withFileLock {
            try load().sources.values.sorted { ($0.name, $0.id) < ($1.name, $1.id) }
        }
    }

    public func lastInventorySync() throws -> Date? {
        try withFileLock { try load().lastInventorySync }
    }

    public func syncInstalledApps(_ apps: [InstalledApp], at: Date = .now) throws {
        let inventory = try apps.map { app in
            InstalledApp(id: app.id, name: try Self.validatedName(id: app.id, name: app.name))
        }
        try withFileLock {
            var state = try load()
            if let previousSync = state.lastInventorySync, at < previousSync { return }
            let installedIDs = Set(inventory.map(\.id))
            for source in state.sources.values where source.isInstalled == true && !installedIDs.contains(source.id) {
                state.sources[source.id]?.isInstalled = false
            }
            for app in inventory {
                var source = state.sources[app.id] ?? AppSource(
                    id: app.id, name: app.name, confirmedAt: at, permissions: .init(), isInstalled: true
                )
                source.name = app.name
                source.confirmedAt = at
                source.isInstalled = true
                state.sources[app.id] = source
            }
            state.lastInventorySync = at
            try save(state)
        }
    }

    public func confirmSource(id: String, name: String, at: Date = .now) throws {
        let name = try Self.validatedName(id: id, name: name)
        try withFileLock {
            var state = try load()
            let existing = state.sources[id]
            state.sources[id] = AppSource(
                id: id, name: name, confirmedAt: at, permissions: existing?.permissions ?? .init(),
                isInstalled: existing?.isInstalled
            )
            try save(state)
        }
    }

    public func setPermissions(_ permissions: SourcePermissions, for sourceID: String) throws {
        try withFileLock {
            var state = try load()
            guard let current = state.sources[sourceID] else { throw RecordStoreError.unconfirmedSource }
            guard current.permissions != permissions else { return }
            state.sources[sourceID]?.permissions = permissions
            try save(state)
        }
    }

    public func setPermission(_ permission: SourcePermission, enabled: Bool, for sourceID: String) throws {
        try withFileLock {
            var state = try load()
            guard var source = state.sources[sourceID] else { throw RecordStoreError.unconfirmedSource }
            let before = source.permissions
            switch permission {
            case .readPages: source.permissions.readPages = enabled
            case .receiveNotifications: source.permissions.receiveNotifications = enabled
            case .allowOriginals: source.permissions.allowOriginals = enabled
            }
            guard source.permissions != before else { return }
            state.sources[sourceID] = source
            try save(state)
        }
    }

    public func ingest(_ draft: CaptureDraft) throws -> IngestResult {
        try withFileLock {
            var state = try load()
            guard let source = state.sources[draft.sourceID], source.isInstalled != false else {
                return .ignored(.unconfirmedSource)
            }
            guard source.permissions.allows(draft.kind) else { return .ignored(.permissionDisabled) }
            guard draft.scope.matches(draft.kind) else { return .ignored(.inconsistentScope) }
            if let rejection = RecordProcessing.rejection(for: draft) { return .ignored(rejection) }

            let capture = StoredCapture(draft: draft)
            if let externalID = capture.externalID,
               let existing = state.records.first(where: {
                   $0.sourceID == draft.sourceID && $0.kind == draft.kind && $0.externalID == externalID
               }) {
                return .duplicate(existing.id)
            }
            state.records.append(capture)
            try save(state)
            return .saved(capture.id)
        }
    }

    public func search(_ query: RecordQuery = .init()) throws -> [RecordSummary] {
        try withFileLock {
            let state = try load()
            return Array(state.records.reversed().filter { $0.matches(query) }
                .sorted { $0.capturedAt > $1.capturedAt }
                .lazy.compactMap { capture in
                    state.source(for: capture).map { capture.summary(sourceName: $0.name) }
                }.prefix(max(0, query.limit)))
        }
    }

    public func originals(recordIDs: [UUID]) throws -> [OriginalRecord] {
        try withFileLock {
            let state = try load()
            let requested = Set(recordIDs)
            var originals: [UUID: OriginalRecord] = [:]
            for capture in state.records where requested.contains(capture.id) {
                guard let source = state.source(for: capture), source.permissions.allowOriginals else { continue }
                originals[capture.id] = capture.original(sourceName: source.name)
            }
            return recordIDs.compactMap { originals.removeValue(forKey: $0) }
        }
    }

    /// For the owner's on-device interface after the caller authenticates the owner.
    public func localOriginal(recordID: UUID) throws -> OriginalRecord? {
        try withFileLock {
            let state = try load()
            guard let capture = state.records.first(where: { $0.id == recordID }),
                  let source = state.sources[capture.sourceID] else { return nil }
            return capture.original(sourceName: source.name)
        }
    }

    public func conversation(
        sourceID: String, conversation: String, from: Date? = nil, through: Date? = nil
    ) throws -> ConversationOriginal? {
        try withFileLock {
            let state = try load()
            guard let source = state.sources[sourceID], source.permissions.allowOriginals else { return nil }
            let captures = state.records.filter {
                $0.sourceID == sourceID && $0.conversation == conversation && $0.kind != .notification
                    && source.permissions.allows($0.kind) && $0.isWithin(from: from, through: through)
            }.sorted { $0.capturedAt < $1.capturedAt }
            guard !captures.isEmpty else { return nil }
            return ConversationOriginal(
                sourceID: sourceID, conversation: conversation, segments: RecordProcessing.merge(captures)
            )
        }
    }

    @discardableResult
    public func delete(_ scope: DeletionScope) throws -> Int {
        try withFileLock {
            var state = try load()
            let initialCount = state.records.count
            state.records.removeAll { capture in
                switch scope {
                case .app(let id): capture.sourceID == id
                case .conversation(let sourceID, let conversation):
                    capture.sourceID == sourceID && capture.conversation == conversation
                case .time(let from, let through): capture.isWithin(from: from, through: through)
                }
            }
            let deleted = initialCount - state.records.count
            if deleted > 0 { try save(state) }
            return deleted
        }
    }

    private static func validatedName(id: String, name: String) throws -> String {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard id.range(of: #"^[A-Za-z0-9][A-Za-z0-9._-]{0,199}$"#, options: .regularExpression) != nil,
              !name.isEmpty, name.utf8.count <= 256 else { throw RecordStoreError.invalidSource }
        return name
    }

    private func withFileLock<T>(_ operation: () throws -> T) throws -> T {
        // App Intents and the foreground app can open the same store independently.
        let descriptor = open(lockURL.path, O_CREAT | O_RDWR, S_IRUSR | S_IWUSR)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { _ = close(descriptor) }
        while flock(descriptor, LOCK_EX) != 0 {
            if errno != EINTR { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        }
        defer { _ = flock(descriptor, LOCK_UN) }
        return try operation()
    }

    private func load() throws -> RecordStoreState {
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return RecordStoreState()
        }
        let state = try JSONDecoder().decode(RecordStoreState.self, from: data)
        guard state.version == 1 else { throw RecordStoreError.unsupportedStoreVersion }
        return state
    }

    private func save(_ state: RecordStoreState) throws {
        let data = try JSONEncoder().encode(state)
        #if os(iOS)
        try data.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: fileURL, options: .atomic)
        #endif
    }
}

private struct RecordStoreState: Codable {
    var version = 1
    var sources: [String: AppSource] = [:]
    var lastInventorySync: Date?
    var records: [StoredCapture] = []

    func source(for capture: StoredCapture) -> AppSource? {
        guard let source = sources[capture.sourceID], source.permissions.allows(capture.kind) else { return nil }
        return source
    }
}
