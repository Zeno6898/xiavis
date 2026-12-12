import Foundation
import PokiCore
import SQLite3

/// One kept read of the screen: when, which app, the screen's title where the tree gave one, and
/// the screen's text.
struct HistoryEntry: Identifiable, Hashable, Sendable {
    let id: Int64
    let at: Date
    let app: String
    let title: String
    let text: String
    /// Who did it. nil: the owner, read off the screen. "": Poki, for its own chat. Otherwise the
    /// outside agent Poki worked for (BacktapeActivity).
    var by: String? = nil
    var source: String = "screen"
    var notification: XiaNotificationMetadata?
}

struct XiaNotificationMetadata: Codable, Hashable, Sendable {
    let subtitle: String?
    let sender: String?
    let conversation: String?
    let timeBasis: XiaNotification.TimeBasis
    let preview: Bool
}

struct XiaIndexedHistory: Sendable {
    let id: Int64
    let at: Date
    let app: String
    let source: String
    let preview: Bool
    let facts: XiaHistoryFacts
}

/// One line of the observing record: when reading was on, paused, blocked or left an app out.
struct HistoryRecord: Identifiable, Hashable {
    let id: Int64
    let at: Date
    let kind: String
    let detail: String
}

/// iPhone History's record (issue 356): text in one database in Poki's own container.
///
/// The file is unreadable while the iPhone is locked (complete file protection) and is left out of
/// iCloud and device backups. Nothing in it leaves the phone. Every call runs on one serial queue.
final class HistoryStore: @unchecked Sendable {
    static let shared: HistoryStore = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return HistoryStore(folder: base.appendingPathComponent("History", isDirectory: true), tripRecordKept: { id in
            Task { @MainActor in XiaTripRefresh.shared.schedule(id: id) }
        }, followRecordKept: { id in
            Task { @MainActor in XiaFollowRefresh.shared.schedule(id: id) }
        }) { app, text in
            HistoryStore.refreshInvitations(app: app, text: text)
        }
    }()

    private let queue = DispatchQueue(label: "nz.zheha.poki.history-store", qos: .utility)
    private var db: OpaquePointer?
    private var generation = UUID()
    private let folder: URL
    private let file: URL
    private let followRecordKept: (@Sendable (Int64) -> Void)?
    private let tripRecordKept: (@Sendable (Int64) -> Void)?
    private let invitationRecordKept: @Sendable (String, String) -> Void
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    convenience init(folder: URL, invitationRecordKept: @escaping @Sendable (String, String) -> Void = { _, _ in }) {
        self.init(folder: folder, tripRecordKept: nil, invitationRecordKept: invitationRecordKept)
    }

    init(folder: URL, tripRecordKept: (@Sendable (Int64) -> Void)?,
         followRecordKept: (@Sendable (Int64) -> Void)? = nil,
         invitationRecordKept: @escaping @Sendable (String, String) -> Void = { _, _ in }) {
        self.folder = folder
        self.file = folder.appendingPathComponent("history.sqlite")
        self.followRecordKept = followRecordKept
        self.tripRecordKept = tripRecordKept
        self.invitationRecordKept = invitationRecordKept
    }

    // MARK: Opening

    /// Opens the database when it is not open. Fails while the phone is locked, and is tried again
    /// at the next call.
    private func open() -> Bool {
        if db != nil { return true }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var marked = folder
        try? marked.setResourceValues(values)
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX | SQLITE_OPEN_FILEPROTECTION_COMPLETE
        guard sqlite3_open_v2(file.path, &handle, flags, nil) == SQLITE_OK, let handle else {
            if let handle { sqlite3_close(handle) }
            return false
        }
        let schema = """
        CREATE TABLE IF NOT EXISTS entries (id INTEGER PRIMARY KEY AUTOINCREMENT, at REAL NOT NULL, app TEXT NOT NULL, title TEXT NOT NULL, text TEXT NOT NULL);
        CREATE INDEX IF NOT EXISTS entries_at ON entries (at);
        CREATE TABLE IF NOT EXISTS record (id INTEGER PRIMARY KEY AUTOINCREMENT, at REAL NOT NULL, kind TEXT NOT NULL, detail TEXT NOT NULL);
        CREATE INDEX IF NOT EXISTS record_at ON record (at);
        CREATE TABLE IF NOT EXISTS notes (start REAL PRIMARY KEY, title TEXT NOT NULL, body TEXT NOT NULL);
        """
        guard sqlite3_exec(handle, schema, nil, nil, nil) == SQLITE_OK else {
            sqlite3_close(handle)
            return false
        }
        // The screen's tree beside its text (the owner, 2026-11-15). Fails once the column is there.
        sqlite3_exec(handle, "ALTER TABLE entries ADD COLUMN tree BLOB", nil, nil, nil)
        sqlite3_exec(handle, "ALTER TABLE entries ADD COLUMN source TEXT NOT NULL DEFAULT 'screen'", nil, nil, nil)
        sqlite3_exec(handle, "ALTER TABLE entries ADD COLUMN notification_key TEXT", nil, nil, nil)
        sqlite3_exec(handle, "ALTER TABLE entries ADD COLUMN notification_meta TEXT", nil, nil, nil)
        sqlite3_exec(handle, "ALTER TABLE entries ADD COLUMN xia_facts TEXT NOT NULL DEFAULT ''", nil, nil, nil)
        sqlite3_exec(handle, "ALTER TABLE entries ADD COLUMN notification_preview INTEGER NOT NULL DEFAULT 0", nil, nil, nil)
        guard sqlite3_exec(handle, "CREATE UNIQUE INDEX IF NOT EXISTS entries_notification_key ON entries (notification_key)", nil, nil, nil) == SQLITE_OK else {
            sqlite3_close(handle)
            return false
        }
        db = handle
        return true
    }

    /// Closes the file, as when the phone locks: an open file stays readable under file protection.
    func close() {
        queue.async {
            if let db = self.db { sqlite3_close(db) }
            self.db = nil
        }
    }

    // MARK: Statements

    private enum Bound {
        case text(String)
        case real(Double)
        case integer(Int64)
        case blob(Data?)
    }

    @discardableResult
    private func run(_ sql: String, _ values: [Bound] = []) -> Bool {
        guard open() else { return false }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return false }
        defer { sqlite3_finalize(statement) }
        bind(statement, values)
        return sqlite3_step(statement) == SQLITE_DONE
    }

    private func bind(_ statement: OpaquePointer?, _ values: [Bound]) {
        for (offset, value) in values.enumerated() {
            let index = Int32(offset + 1)
            switch value {
            case .text(let text): sqlite3_bind_text(statement, index, text, -1, Self.transient)
            case .real(let number): sqlite3_bind_double(statement, index, number)
            case .integer(let number): sqlite3_bind_int64(statement, index, number)
            case .blob(let data):
                if let data, !data.isEmpty {
                    _ = data.withUnsafeBytes { sqlite3_bind_blob(statement, index, $0.baseAddress, Int32(data.count), Self.transient) }
                } else {
                    sqlite3_bind_null(statement, index)
                }
            }
        }
    }

    private func rows<Row>(_ sql: String, _ values: [Bound] = [], _ make: (OpaquePointer) -> Row) -> [Row] {
        guard open() else { return [] }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return [] }
        defer { sqlite3_finalize(statement) }
        bind(statement, values)
        var found: [Row] = []
        while sqlite3_step(statement) == SQLITE_ROW { found.append(make(statement)) }
        return found
    }

    private static func string(_ statement: OpaquePointer, _ column: Int32) -> String {
        sqlite3_column_text(statement, column).map { String(cString: $0) } ?? ""
    }

    private static func entry(_ statement: OpaquePointer) -> HistoryEntry {
        entry(statement, text: string(statement, 4))
    }

    private static func entry(_ statement: OpaquePointer, text: String) -> HistoryEntry {
        let metadata = string(statement, 6)
        let notification = metadata.isEmpty ? nil : try? JSONDecoder().decode(XiaNotificationMetadata.self, from: Data(metadata.utf8))
        return HistoryEntry(id: sqlite3_column_int64(statement, 0), at: Date(timeIntervalSince1970: sqlite3_column_double(statement, 1)),
                            app: string(statement, 2), title: string(statement, 3), text: text,
                            source: string(statement, 5), notification: notification)
    }

    // MARK: Writing

    /// `tree` is the launcher's compact tree as JSON; it is kept compressed.
    /// Only publish a save after SQLite accepts it. The owner may stop capture while this
    /// work is queued or while a large accessibility tree is being compressed.
    func add(at: Date, app: String, title: String, text: String, tree: Data? = nil,
             canWrite: @escaping @Sendable () -> Bool = { true }, onSaved: (@Sendable () -> Void)? = nil) {
        queue.async {
            guard canWrite() else { return }
            let packed = tree.flatMap { try? ($0 as NSData).compressed(using: .zlib) as Data }
            let facts = Self.encoded(Self.facts(at: at, app: app, title: title, text: text)) ?? ""
            guard canWrite(),
                  self.run("INSERT INTO entries (at, app, title, text, tree, xia_facts) VALUES (?, ?, ?, ?, ?, ?)",
                           [.real(at.timeIntervalSince1970), .text(app), .text(title), .text(text), .blob(packed), .text(facts)])
            else { return }
            if let db = self.db, Self.ticketHint(title + " " + text) {
                self.tripRecordKept?(sqlite3_last_insert_rowid(db))
            }
            if let db = self.db, let follow = self.followRecordKept,
               XiaFollowReader.mayContainAction(title + "\n" + text) {
                follow(sqlite3_last_insert_rowid(db))
            }
            onSaved?()
            self.invitationRecordKept(app, text)
        }
    }

    func addNotification(_ receipt: XiaNotification) async -> Bool {
        await fetch {
            guard XiaHistoryPolicy.allows(.notification, app: receipt.app) else { return false }
            let metadata = XiaNotificationMetadata(subtitle: receipt.subtitle, sender: receipt.sender,
                                                   conversation: receipt.conversation, timeBasis: receipt.timeBasis,
                                                   preview: receipt.preview)
            let facts = Self.facts(at: receipt.at, app: receipt.app, title: receipt.title ?? "", text: receipt.body ?? "",
                                   subtitle: receipt.subtitle, notificationTime: receipt.timeBasis)
            guard let meta = Self.encoded(metadata), let index = Self.encoded(facts),
                  XiaHistoryPolicy.allows(.notification, app: receipt.app) else { return false }
            let kept = self.run("""
                INSERT INTO entries (at, app, title, text, source, notification_key, notification_meta, xia_facts, notification_preview)
                VALUES (?, ?, ?, ?, 'notification', ?, ?, ?, ?) ON CONFLICT(notification_key) DO NOTHING
                """, [.real(receipt.at.timeIntervalSince1970), .text(receipt.app), .text(receipt.title ?? ""),
                      .text(receipt.body ?? ""), .text(receipt.id.uuidString), .text(meta), .text(index),
                      .integer(receipt.preview ? 1 : 0)])
            // A duplicate UUID is acknowledged so the inbox can retire the file, but it did
            // not create a new source and must not schedule another extraction.
            if kept, let db = self.db, sqlite3_changes(db) > 0 {
                if !receipt.preview, Self.ticketHint([receipt.title, receipt.subtitle, receipt.body].compactMap { $0 }.joined(separator: " ")) {
                    self.tripRecordKept?(sqlite3_last_insert_rowid(db))
                }
                if !receipt.preview, let follow = self.followRecordKept,
                   XiaFollowReader.mayContainAction([receipt.title, receipt.subtitle, receipt.body].compactMap { $0 }.joined(separator: "\n")) {
                    follow(sqlite3_last_insert_rowid(db))
                }
                self.invitationRecordKept(receipt.app, receipt.body ?? "")
            }
            return kept
        }
    }

    /// Keep one contiguous set of complete lines. Chat windows tend to put the newest
    /// message last. Never attach an address from the tail to an invitation at the top.
    /// SQLite substr() counts Unicode scalars, so use the same boundary for indexing.
    private static func invitationText(_ text: String, head: String? = nil) -> String {
        let tail = text.unicodeScalars.suffix(8_193)
        guard tail.count > 8_192 else { return text }
        let suffix = String(String.UnicodeScalarView(tail))
        let recent = String(suffix.drop(while: { !$0.isNewline }).dropFirst())
        if XiaInvitation.mayContainInvite(in: recent) { return recent }
        let first = String(String.UnicodeScalarView((head ?? text).unicodeScalars.prefix(8_193)))
        guard let newline = first.lastIndex(where: \.isNewline) else { return "" }
        return String(first[..<newline])
    }

    private static func facts(at: Date, app: String, title: String, text: String, subtitle: String? = nil,
                              notificationTime: XiaNotification.TimeBasis? = nil) -> XiaHistoryFacts {
        let invitations = XiaInvitation.chatApps.contains(app.lowercased())
            ? XiaInvitation.summaries(title: title, text: invitationText(text), observedAt: at, fromNotification: notificationTime != nil,
                                      reliableRelativeDate: notificationTime == .systemReported)
            : []
        let parts = [title, subtitle, text].compactMap { $0 }
        return XiaHistoryFacts.extract(parts, invitations: invitations, singleRecord: true)
    }

    private static func refreshInvitations(app: String, text: String) {
        guard XiaInvitation.chatApps.contains(app.lowercased()),
              XiaInvitation.mayContainInvite(in: invitationText(text)) else { return }
        Task { @MainActor in XiaInvitationRefresh.shared.schedule() }
    }

    private static func encoded<T: Encodable>(_ value: T) -> String? {
        (try? JSONEncoder().encode(value)).map { String(decoding: $0, as: UTF8.self) }
    }

    /// The compact tree of one read, as JSON rows `[depth, role, label, value, x, y, width, height]`.
    func tree(entry id: Int64) async -> Data? {
        await fetch {
            let packed = self.rows("SELECT tree FROM entries WHERE id = ?", [.integer(id)]) { statement -> Data? in
                guard let bytes = sqlite3_column_blob(statement, 0) else { return nil }
                return Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, 0)))
            }.first ?? nil
            return packed.flatMap { try? ($0 as NSData).decompressed(using: .zlib) as Data }
        }
    }

    /// How many reads keep their tree, and the trees' bytes as stored.
    func trees() async -> (count: Int, bytes: Int64) {
        await fetch {
            self.rows("SELECT COUNT(tree), COALESCE(SUM(LENGTH(tree)), 0) FROM entries") {
                (count: Int(sqlite3_column_int64($0, 0)), bytes: sqlite3_column_int64($0, 1))
            }.first ?? (0, 0)
        }
    }

    func note(_ kind: String, _ detail: String = "", at: Date = Date()) {
        queue.async {
            self.run("INSERT INTO record (at, kind, detail) VALUES (?, ?, ?)", [.real(at.timeIntervalSince1970), .text(kind), .text(detail)])
        }
    }

    /// Forgets in layers, oldest first (the owner, 2026-11-15: a time limit and a storage limit,
    /// whichever is reached first; trees go first and the top summaries last).
    ///
    /// Past `days`: a read loses its tree and its screen text and keeps only when, which app and its
    /// title, so the library still shows the time; the 10 minute notes go, the hour, day and week
    /// summaries stay. Past `summaryDays` (never less than `days`) everything goes. Over
    /// `megabytes`: the oldest trees go, then the oldest screen text with its 10 minute notes, then
    /// the oldest reads and summaries whole.
    func prune(days: Int, summaryDays: Int = 0, megabytes: Int = 200, onChange: (@Sendable () -> Void)? = nil) {
        queue.async {
            guard self.open(), let db = self.db else { return }
            let now = Date().timeIntervalSince1970
            self.run("DELETE FROM record WHERE at < ?", [.real(now - 30 * 86_400)])
            let before = sqlite3_total_changes64(db)
            defer {
                // Even if a summarizer ignores cancellation, it cannot write the expired text back.
                if sqlite3_total_changes64(db) != before {
                    self.generation = UUID()
                    onChange?()
                }
            }
            let cut = now - Double(days) * 86_400
            let end = now - Double(max(days, summaryDays)) * 86_400
            self.run("UPDATE entries SET tree = NULL, title = '', text = '', notification_meta = NULL WHERE at < ? AND (tree IS NOT NULL OR title != '' OR text != '' OR notification_meta IS NOT NULL)", [.real(cut)])
            self.run("DELETE FROM notes WHERE start < ? AND start = CAST(start AS INTEGER)", [.real(cut)])
            self.run("DELETE FROM entries WHERE at < ?", [.real(end)])
            self.run("DELETE FROM notes WHERE start < ?", [.real(end)])
            let limit = Int64(megabytes) * 1_048_576
            var rounds = 0
            while self.bytesNow() > limit, rounds < 40 {
                if self.any("SELECT 1 FROM entries WHERE tree IS NOT NULL LIMIT 1") {
                    self.run("UPDATE entries SET tree = NULL WHERE id IN (SELECT id FROM entries WHERE tree IS NOT NULL ORDER BY at LIMIT 3000)")
                } else if self.any("SELECT 1 FROM entries WHERE title != '' OR text != '' OR notification_meta IS NOT NULL LIMIT 1") {
                    self.run("UPDATE entries SET title = '', text = '', notification_meta = NULL WHERE id IN (SELECT id FROM entries WHERE title != '' OR text != '' OR notification_meta IS NOT NULL ORDER BY at LIMIT 3000)")
                    self.run("DELETE FROM notes WHERE start = CAST(start AS INTEGER) AND start < COALESCE((SELECT MIN(at) FROM entries WHERE text != ''), ?)", [.real(now)])
                } else {
                    self.run("DELETE FROM entries WHERE id IN (SELECT id FROM entries ORDER BY at LIMIT 3000)")
                    self.run("DELETE FROM notes WHERE start < COALESCE((SELECT MIN(at) FROM entries), ?) - 8 * 86400", [.real(now)])
                    if !self.any("SELECT 1 FROM entries LIMIT 1") { self.run("DELETE FROM notes") }
                }
                self.run("VACUUM")
                rounds += 1
            }
        }
    }

    /// Every app id that has a read, for `HistoryCapture.tidy`.
    func everyApp() async -> [String] {
        await fetch { self.rows("SELECT DISTINCT app FROM entries") { Self.string($0, 0) } }
    }

    /// Removes the reads of `processes`, kept before they were left out, and gives the reads of a
    /// web page's own process to `browser`, kept before a page was counted as its app.
    func tidy(processes: [String], web: [String], browser: String) {
        guard !processes.isEmpty || !web.isEmpty else { return }
        queue.async {
            self.generation = UUID()
            for app in processes { self.run("DELETE FROM entries WHERE app = ?", [.text(app)]) }
            for app in web { self.run("UPDATE entries SET app = ? WHERE app = ?", [.text(browser), .text(app)]) }
        }
    }

    private func any(_ sql: String) -> Bool {
        !rows(sql) { _ in true }.isEmpty
    }

    func delete(from start: Date, to end: Date) async {
        await perform {
            self.generation = UUID()
            self.run("DELETE FROM entries WHERE at >= ? AND at < ?", [.real(start.timeIntervalSince1970), .real(end.timeIntervalSince1970)])
            self.run("DELETE FROM notes WHERE start >= ? AND start < ?", [.real(start.timeIntervalSince1970 - 600), .real(end.timeIntervalSince1970)])
            // Notes of an hour, a day or a week (kept a fraction of a second off the whole second,
            // see BacktapeZoom.key) that hold any of the forgotten time go too.
            self.run("DELETE FROM notes WHERE start != CAST(start AS INTEGER) AND start >= ? AND start < ?", [.real(start.timeIntervalSince1970 - 8 * 86_400), .real(end.timeIntervalSince1970)])
        }
    }

    func delete(app: String) async {
        await perform {
            self.generation = UUID()
            self.run("DELETE FROM entries WHERE lower(app) = lower(?)", [.text(app)])
            // A time block can contain more than one app. Regenerate derived notes on demand.
            self.run("DELETE FROM notes")
        }
    }

    /// Reads, summaries and the observing record: nothing is left.
    func deleteEverything() async {
        await perform {
            self.generation = UUID()
            self.run("DELETE FROM entries")
            self.run("DELETE FROM notes")
            self.run("DELETE FROM record")
            self.run("VACUUM")
        }
    }

    // MARK: Notes

    func summaryGeneration() async -> UUID {
        await fetch { self.generation }
    }

    /// Deletion and the generation check share the queue, including when a model ignores cancellation.
    @discardableResult
    func keep(_ note: BacktapeNote, start: Date, generation: UUID) async -> Bool {
        await fetch {
            guard generation == self.generation else { return false }
            return self.run("INSERT OR REPLACE INTO notes (start, title, body) VALUES (?, ?, ?)", [.real(start.timeIntervalSince1970), .text(note.title), .text(note.body)])
        }
    }

    func note(start: Date) async -> BacktapeNote? {
        await fetch {
            self.rows("SELECT title, body FROM notes WHERE start = ?", [.real(start.timeIntervalSince1970)]) {
                BacktapeNote(title: Self.string($0, 0), body: Self.string($0, 1))
            }.first
        }
    }

    /// The kept notes whose blocks start in a span, oldest first, with the key each was kept under.
    func notes(from start: Date, to end: Date) async -> [(start: Double, note: BacktapeNote)] {
        await fetch {
            self.rows("SELECT start, title, body FROM notes WHERE start >= ? AND start < ? ORDER BY start", [.real(start.timeIntervalSince1970), .real(end.timeIntervalSince1970)]) {
                (start: sqlite3_column_double($0, 0), note: BacktapeNote(title: Self.string($0, 1), body: Self.string($0, 2)))
            }
        }
    }

    // MARK: Reading

    /// The newest entries with only the start of their text, for the list of blocks.
    func recent(limit: Int = 60_000) async -> [HistoryEntry] {
        await fetch {
            self.rows("SELECT id, at, app, title, substr(text, 1, 240), source, '' FROM entries ORDER BY at DESC, id DESC LIMIT ?", [.integer(Int64(limit))], Self.entry)
        }
    }

    /// Newest nonempty saved page and notification per chat app. Activity never includes content.
    func chatActivity(from start: Date, to end: Date) async -> [String: Date] {
        let apps = XiaInvitation.chatApps.sorted()
        guard !apps.isEmpty, start < end else { return [:] }
        return await fetch {
            let slots = Array(repeating: "?", count: apps.count).joined(separator: ", ")
            let binds: [Bound] = [.real(start.timeIntervalSince1970), .real(end.timeIntervalSince1970)]
                + apps.map(Bound.text)
            let rows = self.rows("""
                SELECT lower(app), source, MAX(at) FROM entries
                WHERE at >= ? AND at < ? AND lower(app) IN (\(slots))
                  AND ((source = 'screen' AND trim(text, char(9,10,13,32)) != '')
                    OR (source = 'notification' AND (title != '' OR text != '')))
                GROUP BY lower(app), source
                """, binds) { statement in
                (Self.string(statement, 0) + "/" + Self.string(statement, 1),
                 Date(timeIntervalSince1970: sqlite3_column_double(statement, 2)))
            }
            return Dictionary(uniqueKeysWithValues: rows)
        }
    }

    /// Resolve the exact timestamp shown by chatActivity. A nearby read, or another app's
    /// simultaneous notification, must never stand in for the item the owner selected.
    func latestChatEvidence(for app: String, source: String, at date: Date) async -> XiaTodayEvidence? {
        let id = app.lowercased()
        guard XiaInvitation.chatApps.contains(id), source == "screen" || source == "notification",
              date.timeIntervalSince1970.isFinite else { return nil }
        return await fetch {
            let timestamp = date.timeIntervalSince1970
            let matches = self.rows("""
                SELECT id, app, at FROM entries
                WHERE lower(app) = ? AND source = ? AND at BETWEEN ? AND ?
                  AND ((source = 'screen' AND trim(text, char(9,10,13,32)) != '')
                    OR (source = 'notification' AND (title != '' OR text != '')))
                ORDER BY id DESC
                """, [.text(id), .text(source), .real(timestamp - 0.000001), .real(timestamp + 0.000001)]) { statement in
                (sqlite3_column_int64(statement, 0), Self.string(statement, 1),
                 Date(timeIntervalSince1970: sqlite3_column_double(statement, 2)))
            }
            guard let row = matches.first(where: { $0.2 == date }) else { return nil }
            return source == "screen" ? .history(entryID: row.0, appBundleID: row.1, at: row.2)
                : .notification(entryID: row.0, appBundleID: row.1, at: row.2)
        }
    }

    /// Recent chat evidence, limited to enrolled chat apps and authorized collection sources.
    func invitationEntries(since start: Date, notificationApps: Set<String>, screenApps: Set<String>) async -> [HistoryEntry] {
        let sources = [("notification", notificationApps), ("screen", screenApps)].map { kind, apps in
            (kind, XiaInvitation.chatApps.intersection(apps.map { $0.lowercased() }))
        }.filter { !$0.1.isEmpty }
        guard !sources.isEmpty, let revision = HistoryCapture.summaryAccessRevision else { return [] }
        let appClauses = sources.map { _, apps in
            let markers = Array(repeating: "?", count: apps.count).joined(separator: ",")
            return "(source = ? AND lower(app) IN (\(markers)))"
        }.joined(separator: " OR ")
        // Prefer the parser's own index, including Vietnamese case variants and
        // decomposed accents. Keep a text fallback for older unindexed entries.
        let terms = ["吃", "约饭", "约个饭", "约你饭", "约上你饭", "聚餐", "见面", "见个面", "碰面", "会面", "开会", "面谈",
                     "食飯", "ăn ", "Ăn ", "ĂN ", "đi ăn", "Đi ăn", "ĐI ĂN",
                     "gặp", "Gặp", "GẶP", "hẹn", "Hẹn", "HẸN", "họp", "Họp", "HỌP",
                     "dùng bữa", "Dùng bữa", "DÙNG BỮA"]
        let termClauses = terms.map { _ in "instr(text, ?) > 0" }.joined(separator: " OR ")
        let values: [Bound] = [.real(start.timeIntervalSince1970)] + sources.flatMap { source, apps in
            [.text(source)] + apps.sorted().map(Bound.text)
        } + terms.map(Bound.text)
        let sql = """
            SELECT id, at, app, title, substr(text, -8193), source, notification_meta,
                   CASE WHEN length(text) > 8192 THEN substr(text, 1, 8193) ELSE '' END,
                   CASE WHEN xia_facts = '' THEN text ELSE NULL END
            FROM entries
            WHERE at >= ? AND (\(appClauses)) AND text != ''
              AND (instr(xia_facts, '"appointment_type"') > 0 OR \(termClauses))
              AND (xia_facts != '' OR length(text) <= 65536)
            ORDER BY at DESC, id DESC LIMIT 160
            """
        return await fetch {
            guard HistoryCapture.summaryAccessRevision == revision else { return [] }
            let candidates = self.rows(sql, values) { statement -> (HistoryEntry, String?) in
                let body = Self.invitationText(Self.string(statement, 4), head: Self.string(statement, 7))
                let legacy = sqlite3_column_type(statement, 8) == SQLITE_NULL ? nil : Self.string(statement, 8)
                return (Self.entry(statement, text: body), legacy)
            }
            return candidates.compactMap { entry, legacy in
                guard !entry.text.isEmpty, HistoryCapture.summaryAccessRevision == revision else { return nil }
                guard let legacy else { return entry }
                // A pre-index screen could appear in Today yet fail confirmation because
                // xiaEvidence needs a real index. Repair only eligible, still-present sources.
                let metadata = entry.notification
                let parts = [entry.title, legacy, metadata?.subtitle, metadata?.sender, metadata?.conversation].compactMap { $0 }
                guard entry.source == "screen" || metadata != nil,
                      !XiaHistoryPolicy.containsCredentials(parts), !XiaHistoryPolicy.hasBareCode(legacy) else { return nil }
                let invitations = XiaInvitation.summaries(title: entry.title, text: entry.text, observedAt: entry.at,
                                                           fromNotification: entry.source == "notification",
                                                           reliableRelativeDate: metadata?.timeBasis == .systemReported)
                // Limit retroactive extraction to invitation fields. Other old content is untouched.
                guard !invitations.isEmpty else { return nil }
                let facts = XiaHistoryFacts.extract([], invitations: invitations)
                guard HistoryCapture.summaryAccessRevision == revision,
                      let encoded = Self.encoded(facts),
                      self.run("UPDATE entries SET xia_facts = ? WHERE id = ? AND xia_facts = '' AND text != ''",
                               [.text(encoded), .integer(entry.id)]) else { return nil }
                return entry
            }
        }
    }

    // The insert path only queues row IDs. Do not put page text in a notification or log.
    private static let ticketTerms = ["出票", "订票", "购票", "预订", "机票", "订座", "改签", "退票", "退订", "已取消", "被取消", "取消订单成功", "取消行程成功", "行程取消", "订单取消", "航班取消", "停运", "booking", "ticket", "cancelled", "canceled", "refunded", "vé", "vÉ", "hủy", "huỷ", "hỦy", "huỶ"]
    private static func ticketHint(_ text: String) -> Bool {
        let lower = text.lowercased()
        return ticketTerms.contains { lower.contains($0) }
    }

    /// Recent ticket evidence from fields the phone owner chose to collect.
    func travelTicketEntries(since start: Date, notificationApps: Set<String>, screenApps: Set<String>,
                             ids: [Int64]? = nil) async -> [HistoryEntry] {
        let sources = [("notification", notificationApps), ("screen", screenApps)].filter { !$0.1.isEmpty }
        guard !sources.isEmpty else { return [] }
        return await fetch {
            let clauses = sources.map { _, apps in
                let markers = Array(repeating: "?", count: apps.count).joined(separator: ",")
                return "(source = ? AND lower(app) IN (\(markers)))"
            }.joined(separator: " OR ")
            var values: [Bound] = [.real(start.timeIntervalSince1970)] + sources.flatMap { source, apps in
                [.text(source)] + apps.sorted().map(Bound.text)
            }
            let filter: String
            if let ids {
                guard !ids.isEmpty, ids.count <= 100 else { return [] }
                filter = "id IN (" + Array(repeating: "?", count: ids.count).joined(separator: ",") + ")"
                values += ids.map(Bound.integer)
            } else {
                let body = "lower(title || ' ' || text || ' ' || coalesce(notification_meta, ''))"
                filter = Self.ticketTerms.map { _ in "instr(\(body), ?) > 0" }.joined(separator: " OR ")
                values += Self.ticketTerms.map(Bound.text)
            }
            let sql = """
                SELECT id, at, app, title, text, source, notification_meta FROM entries
                WHERE at >= ? AND (\(clauses)) AND (\(filter)) AND coalesce(notification_preview, 0) = 0
                ORDER BY at DESC, id DESC LIMIT 200
                """
            return self.rows(sql, values, Self.entry)
        }
    }

    /// Named row IDs for a live save. Catch-up reads a bounded recent window, not the full
    /// archive. Swift handles case folding for Vietnamese text, including composed accents.
    func followEntries(since start: Date, notificationApps: Set<String>, screenApps: Set<String>,
                       ids: [Int64]? = nil, before: Int64 = .max) async -> [HistoryEntry] {
        let sources = [("notification", notificationApps), ("screen", screenApps)].filter { !$0.1.isEmpty }
        guard !sources.isEmpty else { return [] }
        return await fetch {
            let clauses = sources.map { _, apps in
                let markers = Array(repeating: "?", count: apps.count).joined(separator: ",")
                return "(source = ? AND lower(app) IN (\(markers)))"
            }.joined(separator: " OR ")
            var values: [Bound] = [.real(start.timeIntervalSince1970), .integer(before)]
            for (source, apps) in sources {
                values.append(.text(source))
                values += apps.sorted().map(Bound.text)
            }
            var scope = ""
            if let ids {
                guard !ids.isEmpty, ids.count <= 80 else { return [] }
                scope = "AND id IN (" + Array(repeating: "?", count: ids.count).joined(separator: ",") + ")"
                values += ids.map(Bound.integer)
            }
            let sql = """
                SELECT id, at, app, title, text, source, notification_meta FROM entries
                WHERE at >= ? AND id < ? AND (\(clauses)) \(scope)
                  AND notification_preview = 0 AND (text != '' OR title != '' OR notification_meta IS NOT NULL)
                  AND length(CAST(text AS BLOB)) <= 49152
                ORDER BY id DESC LIMIT 160
                """
            return self.rows(sql, values, Self.entry)
        }
    }

    /// Whole entries of one span, oldest first, for an opened block.
    func entries(from start: Date, to end: Date) async -> [HistoryEntry] {
        await fetch {
            self.rows("SELECT id, at, app, title, text, source, notification_meta FROM entries WHERE at >= ? AND at < ? ORDER BY at, id", [.real(start.timeIntervalSince1970), .real(end.timeIntervalSince1970)], Self.entry)
        }
    }

    func indexedHistory(from start: Date, to end: Date, before: Int64, apps: Set<String>, query: String, limit: Int,
                        onlyWithFacts: Bool = false) async -> [XiaIndexedHistory] {
        guard !apps.isEmpty else { return [] }
        return await fetch {
            let markers = Array(repeating: "?", count: apps.count).joined(separator: ",")
            let values: [Bound] = [.real(start.timeIntervalSince1970), .real(end.timeIntervalSince1970), .integer(before)]
                + apps.sorted().map(Bound.text) + [.text(query), .text(query), .integer(Int64(limit))]
            // Apply the local list filter before LIMIT. A busy app can produce hundreds
            // of empty snapshots between a real invitation and the next visit to this page.
            let factsFilter = onlyWithFacts ? """
                AND CASE WHEN json_valid(xia_facts) THEN (
                    json_array_length(xia_facts, '$.topics') > 0 OR json_array_length(xia_facts, '$.fields') > 0
                    OR json_array_length(xia_facts, '$.leads') > 0
                ) ELSE 0 END
                """ : ""
            let sql = """
                SELECT id, at, app, source, notification_preview, xia_facts FROM entries
                WHERE at >= ? AND at < ? AND id < ? AND lower(app) IN (\(markers))
                  AND xia_facts != '' AND (? = '' OR instr(lower(xia_facts), lower(?)) > 0)
                  \(factsFilter)
                ORDER BY id DESC LIMIT ?
                """
            return self.rows(sql, values) { statement -> XiaIndexedHistory? in
                let encoded = Self.string(statement, 5)
                guard let facts = try? JSONDecoder().decode(XiaHistoryFacts.self, from: Data(encoded.utf8)) else { return nil }
                return XiaIndexedHistory(id: sqlite3_column_int64(statement, 0),
                                         at: Date(timeIntervalSince1970: sqlite3_column_double(statement, 1)),
                                         app: Self.string(statement, 2), source: Self.string(statement, 3),
                                         preview: sqlite3_column_int(statement, 4) != 0, facts: facts)
            }.compactMap { $0 }
        }
    }

    func xiaOriginals(ids: Set<Int64>, apps: Set<String>) async -> [HistoryEntry] {
        guard !ids.isEmpty, !apps.isEmpty else { return [] }
        return await fetch {
            let appSlots = Array(repeating: "?", count: apps.count).joined(separator: ",")
            let idSlots = Array(repeating: "?", count: ids.count).joined(separator: ",")
            let sql = """
                SELECT id, at, app, title, text, source, notification_meta FROM entries
                WHERE id IN (\(idSlots)) AND lower(app) IN (\(appSlots))
                ORDER BY at, id
                """
            return self.rows(sql, ids.sorted().map(Bound.integer) + apps.sorted().map(Bound.text), Self.entry)
        }
    }

    func xiaEvidence(id: Int64) async -> (app: String, source: String, at: Date)? {
        await fetch {
            self.rows("SELECT app, source, at FROM entries WHERE id = ? AND xia_facts != ''", [.integer(id)]) {
                (app: Self.string($0, 0), source: Self.string($0, 1), at: Date(timeIntervalSince1970: sqlite3_column_double($0, 2)))
            }.first
        }
    }

    /// When each read since `start` was kept and which app it was, nothing else: what Senses counts
    /// habits from (SensesMemories). No screen text or title is read.
    func sightings(since start: Date) async -> [SensesSighting] {
        await fetch {
            self.rows("SELECT at, app FROM entries WHERE at >= ? AND source = 'screen' ORDER BY at", [.real(start.timeIntervalSince1970)]) {
                SensesSighting(at: Date(timeIntervalSince1970: sqlite3_column_double($0, 0)), app: Self.string($0, 1))
            }
        }
    }

    /// A ticket app used just once may not be in the 200 most frequent apps.
    /// Only return identifiers from the time span being queried on the phone.
    func recentSourceIDs(since start: Date) async -> Set<String> {
        await fetch {
            let sql = "SELECT DISTINCT lower(app) FROM entries WHERE at >= ? AND app != ''"
            return Set(self.rows(sql, [.real(start.timeIntervalSince1970)]) { Self.string($0, 0) })
        }
    }

    /// Apps with kept reads, the most read first.
    func apps() async -> [String] {
        await fetch {
            self.rows("SELECT app FROM entries GROUP BY app ORDER BY COUNT(*) DESC LIMIT 200") { Self.string($0, 0) }.filter { !$0.isEmpty }
        }
    }

    func records(limit: Int = 500) async -> [HistoryRecord] {
        await fetch {
            self.rows("SELECT id, at, kind, detail FROM record ORDER BY at DESC, id DESC LIMIT ?", [.integer(Int64(limit))]) {
                HistoryRecord(id: sqlite3_column_int64($0, 0), at: Date(timeIntervalSince1970: sqlite3_column_double($0, 1)), kind: Self.string($0, 2), detail: Self.string($0, 3))
            }
        }
    }

    /// Entries kept and the file's size in bytes.
    func size() async -> (entries: Int, bytes: Int64, hasContent: Bool) {
        await fetch {
            let count = self.rows("SELECT COUNT(*) FROM entries") { Int(sqlite3_column_int64($0, 0)) }.first ?? 0
            let hasContent = count > 0 || self.any("SELECT 1 FROM notes UNION ALL SELECT 1 FROM record LIMIT 1")
            return (count, self.bytesNow(), hasContent)
        }
    }

    /// Whether Screen History keeps anything: reads or summaries. Nil while the file cannot be read, as
    /// while the phone is locked, or when the question cannot be asked of it.
    func holdsAnything() -> Bool? {
        queue.sync {
            guard open() else { return nil }
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT 1 FROM entries UNION ALL SELECT 1 FROM notes LIMIT 1", -1, &statement, nil) == SQLITE_OK,
                  let statement else { return nil }
            defer { sqlite3_finalize(statement) }
            switch sqlite3_step(statement) {
            case SQLITE_ROW: return true
            case SQLITE_DONE: return false
            default: return nil
            }
        }
    }

    private func bytesNow() -> Int64 {
        ((try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? NSNumber)?.int64Value ?? 0
    }

    private func perform(_ work: @escaping () -> Void) async {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            queue.async {
                work()
                done.resume()
            }
        }
    }

    private func fetch<Value>(_ work: @escaping () -> Value) async -> Value {
        await withCheckedContinuation { (done: CheckedContinuation<Value, Never>) in
            queue.async { done.resume(returning: work()) }
        }
    }

    static let agentSource = ScreenHistorySource(
        isEnabled: { HistoryCapture.agentQueryAllowed },
        accessRevision: { HistoryCapture.accessRevision },
        unavailableMessage: { HistoryCapture.agentQueryUnavailableMessage },
        entries: { start, end in
            let raw = await HistoryStore.shared.entries(from: start, to: end)
            return await MainActor.run {
                let capture = HistoryCapture.shared
                return raw.compactMap { entry in
                    guard capture.keeps(entry.app), XiaHistoryPolicy.allows(.original, app: entry.app), entry.source == "screen",
                          entry.app.caseInsensitiveCompare("com.apple.springboard") != .orderedSame,
                          !HistoryCapture.overlays.contains(where: { $0.caseInsensitiveCompare(entry.app) == .orderedSame }) else {
                        return nil
                    }
                    let known = KnownApps.find(entry.app)
                    let extraAliases = entry.app.caseInsensitiveCompare("com.atebits.Tweetie2") == .orderedSame ? ["Twitter", "推特"] : []
                    let aliases = (known?.names ?? []) + (known?.ids ?? []) + extraAliases
                    return ScreenHistoryEntry(
                        at: entry.at,
                        app: agentAppName(entry.app),
                        bundleID: entry.app,
                        appAliases: aliases,
                        title: entry.title,
                        text: entry.text
                    )
                }
            }
        },
        // Every answer goes through the check on this iPhone first (SensesContext.checkOutside).
        check: { answer, arguments in await SensesContext.checkOutside(answer, arguments: arguments) }
    )

    @MainActor
    private static func agentAppName(_ bundleID: String) -> String {
        if let service = BacktapeApps.service(bundleID) {
            return AppLocalization.bundle.localizedString(forKey: service.name, value: service.name, table: nil)
        }
        if let known = AppIconStore.name(bundleID) {
            return known
        }
        if let installed = installedAppName(bundleID) {
            return installed
        }
        return humanizedBundleName(bundleID)
    }

    private static func installedAppName(_ bundleID: String) -> String? {
        guard let proxyClass = NSClassFromString("LSApplicationProxy") as? NSObject.Type else { return nil }
        let factory = NSSelectorFromString("applicationProxyForIdentifier:")
        let nameSelector = NSSelectorFromString("localizedName")
        guard proxyClass.responds(to: factory),
              let proxy = proxyClass.perform(factory, with: bundleID)?.takeUnretainedValue() as? NSObject,
              proxy.responds(to: nameSelector),
              let raw = proxy.perform(nameSelector)?.takeUnretainedValue() as? String else {
            return nil
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.caseInsensitiveCompare(bundleID) != .orderedSame else { return nil }
        return trimmed
    }

    private static func humanizedBundleName(_ bundleID: String) -> String {
        let generic: Set<String> = ["ios", "iphone", "ipad", "mobile", "app", "client"]
        let segments = bundleID.split(separator: ".").map(String.init)
        guard segments.count >= 2 else { return bundleID }
        let chosen = segments.dropFirst().reversed().first(where: { !generic.contains($0.lowercased()) }) ?? segments.last ?? bundleID
        let spaced = chosen.replacingOccurrences(of: "-", with: " ")
        guard let first = spaced.first else { return bundleID }
        return first.uppercased() + spaced.dropFirst()
    }
}
