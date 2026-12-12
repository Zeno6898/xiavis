import SQLite3
import XCTest
@testable import Poki

final class XiaHistoryIntegrationTests: XCTestCase {
    private var folder: URL!
    private var store: HistoryStore!

    override func setUp() {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        store = HistoryStore(folder: folder)
    }

    override func tearDown() async throws {
        store.close()
        _ = await store.summaryGeneration()
        store = nil
        if FileManager.default.fileExists(atPath: folder.path) { try FileManager.default.removeItem(at: folder) }
    }

    @MainActor
    func testBusyScreenRequiresAnOpenTunnelAndFailedSnapshot() {
        XCTAssertTrue(HistoryCapture.isBusySnapshot(["ok": false, "tunnel": true, "snapshot_timeout": true]))
        XCTAssertFalse(HistoryCapture.isBusySnapshot(["ok": false, "tunnel": false, "snapshot_timeout": true]))
        XCTAssertFalse(HistoryCapture.isBusySnapshot(["ok": false, "tunnel": true]))
        XCTAssertFalse(HistoryCapture.isBusySnapshot(["ok": true, "tunnel": true, "snapshot_timeout": true]))
    }

    func testPruningInvalidatesOldGenerationButIdlePruneDoesNot() async {
        let old = Date().addingTimeInterval(-4 * 86_400)
        store.add(at: old, app: "com.tencent.xin", title: "Demo", text: "Synthetic record")
        let previous = await store.summaryGeneration()
        store.prune(days: 3, summaryDays: 7)
        let current = await store.summaryGeneration()
        XCTAssertNotEqual(previous, current)
        let kept = await store.keep(BacktapeNote(title: "Stale", body: "Synthetic"), start: old, generation: previous)
        XCTAssertFalse(kept)
        let entries = await store.entries(from: old.addingTimeInterval(-1), to: Date())
        XCTAssertEqual(entries.count, 1)
        XCTAssertTrue(entries[0].text.isEmpty && entries[0].title.isEmpty)
        store.prune(days: 3, summaryDays: 7)
        let unchanged = await store.summaryGeneration()
        XCTAssertEqual(unchanged, current)
    }

    func testClearingAvailableWithOnlyNotesOrActivity() async {
        let generation = await store.summaryGeneration()
        let wrote = await store.keep(BacktapeNote(title: "Test", body: "Sample"), start: Date(), generation: generation)
        XCTAssertTrue(wrote)
        let notesOnly = await store.size()
        XCTAssertEqual(notesOnly.entries, 0)
        XCTAssertTrue(notesOnly.hasContent)
        await store.deleteEverything()
        store.note("cleared")
        let recordOnly = await store.size()
        XCTAssertTrue(recordOnly.hasContent)
        await store.deleteEverything()
        let empty = await store.size()
        XCTAssertFalse(empty.hasContent)
    }

    func testChatActivityUsesStoredRecordsNotJustLastAttempt() async {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        for (offset, app, text) in [
            (-1, "com.tencent.xin", "Old"), (1, "com.tencent.xin", "A"),
            (2, "VN.COM.VNG.ZINGALO", "B"), (3, "COM.TENCENT.XIN", "C"),
            (4, "com.tencent.xin", "  \n\t"), (5, "other.app", "D"), (6, "com.tencent.xin", "Too late")
        ] {
            store.add(at: start.addingTimeInterval(Double(offset)), app: app, title: "Demo", text: text)
        }
        let actual = await store.chatActivity(from: start, to: start.addingTimeInterval(6))
        XCTAssertEqual(actual, ["com.tencent.xin/screen": start.addingTimeInterval(3),
                                "vn.com.vng.zingalo/screen": start.addingTimeInterval(2)])
        await store.delete(app: "com.tencent.xin")
        let removed = await store.chatActivity(from: start, to: start.addingTimeInterval(6))
        XCTAssertNil(removed["com.tencent.xin/screen"])
    }

    func testLatestChatEvidenceMatchesExactTimeSourceAndNewestNonemptyID() async throws {
        let at = Date(timeIntervalSince1970: 1_800_000_000)
        let app = "com.tencent.xin"
        store.add(at: at, app: app, title: "Demo", text: "First")
        store.add(at: at, app: app.uppercased(), title: "Demo", text: "Second")
        store.add(at: at, app: app, title: "Demo", text: "  \n\t")
        store.add(at: at, app: "vn.com.vng.zingalo", title: "Demo", text: "Other app")
        store.add(at: at.addingTimeInterval(0.0000005), app: app, title: "Demo", text: "Nearby")
        let all = await store.entries(from: at, to: at.addingTimeInterval(1))
        let wanted = try XCTUnwrap(all.first { $0.text == "Second" })
        let hit = await store.latestChatEvidence(for: app, source: "screen", at: at)
        XCTAssertEqual(hit, .history(entryID: wanted.id, appBundleID: wanted.app, at: at))
        let wrong = await store.latestChatEvidence(for: app, source: "notification", at: at)
        XCTAssertNil(wrong)
        await store.deleteEverything()
        let removed = await store.latestChatEvidence(for: app, source: "screen", at: at)
        XCTAssertNil(removed)
    }

    func testSaveCallbacksRequirePermissionAtCommitAndSuccessfulSQL() async throws {
        let app = "vn.com.vng.zingalo"
        let permit = DispatchSemaphore(value: 1)
        let first = HistoryStore(folder: folder.appendingPathComponent("denied")) { _, _ in
            XCTFail("Revoked record scheduled invitation work")
        }
        first.add(at: Date(), app: app, title: "Demo", text: "今晚吃饭",
                  canWrite: { permit.wait(timeout: .now()) == .success },
                  onSaved: { XCTFail("Revoked record marked as saved") })
        let revokedRows = await first.recent()
        XCTAssertTrue(revokedRows.isEmpty)
        first.close()
        _ = await first.summaryGeneration()

        // An ordinary file cannot be the database's parent directory.
        let invalidFolder = folder.appendingPathComponent("file")
        try Data([0]).write(to: invalidFolder)
        let invalid = HistoryStore(folder: invalidFolder) { _, _ in XCTFail("Failed write scheduled extraction") }
        invalid.add(at: Date(), app: app, title: "Demo", text: "今晚吃饭", onSaved: { XCTFail("SQL failure reported success") })
        _ = await invalid.summaryGeneration()

        let saved = expectation(description: "Committed page")
        store.add(at: Date(), app: app, title: "Demo", text: "今晚吃饭", onSaved: { saved.fulfill() })
        let rows = await store.recent()
        XCTAssertEqual(rows.count, 1)
        await fulfillment(of: [saved], timeout: 2)
    }

    func testLongZaloPageKeepsRecentInvitationAndDoesNotMixEarlierFields() async throws {
        let at = Date(timeIntervalSince1970: 1_800_000_000)
        let app = "vn.com.vng.zingalo"
        let old = "明天吃饭\n地址：旧消息路123号\n"
        let recent = "今晚在松林酒家吃饭"
        let raw = old + String(repeating: "旧消息", count: 3000) + "\n" + recent
        store.add(at: at, app: app, title: "测试联系人", text: raw)
        for _ in 0..<3 { store.add(at: at, app: app, title: "Demo", text: "Hello") }
        let end = at.addingTimeInterval(1)
        let entries = await store.entries(from: at, to: end)
        XCTAssertEqual(entries.first?.text, raw)
        let candidates = await store.invitationEntries(since: at, notificationApps: [], screenApps: [app])
        let candidate = try XCTUnwrap(candidates.first)
        XCTAssertEqual(candidate.text, recent)
        let found = try XCTUnwrap(XiaInvitation.read(candidate, now: end).first)
        XCTAssertEqual(found.place, "松林酒家")
        XCTAssertNil(found.address)
        let summaries = await store.indexedHistory(from: at, to: end, before: .max, apps: [app],
                                                   query: "", limit: 1, onlyWithFacts: true)
        XCTAssertEqual(summaries.first?.id, candidate.id)
        XCTAssertTrue(summaries.first?.facts.fields.contains { $0.value == "松林酒家" } == true)
        let unfiltered = await store.indexedHistory(from: at, to: end, before: .max, apps: [app], query: "", limit: 1)
        XCTAssertEqual(unfiltered.first?.id, entries.last?.id)
    }

    func testPreIndexChatBackfillRequiresAllowedSourceAndSafeOriginal() async throws {
        _ = await store.size()
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(folder.appendingPathComponent("history.sqlite").path, &db), SQLITE_OK)
        guard let db else { return XCTFail("Opening temporary database failed") }
        defer { sqlite3_close(db) }
        let sql = """
            INSERT INTO entries(at, app, title, text) VALUES
                (1800000000, 'com.tencent.xin', 'Demo', '订单号 ABC123' || char(10) || '今晚在松林酒家吃饭'),
                (1800000000, 'com.tencent.xin', 'Demo', '今晚吃饭 验证码 123456'),
                (1800000000, 'vn.com.vng.zingalo', 'Demo', '今晚吃饭'),
                (1800000000, 'com.tencent.xin', '', '');
            """
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
        let app = "com.tencent.xin"
        let at = Date(timeIntervalSince1970: 1_800_000_000)
        let wrong = await store.invitationEntries(since: at, notificationApps: [app], screenApps: [])
        XCTAssertTrue(wrong.isEmpty)
        let candidates = await store.invitationEntries(since: at, notificationApps: [], screenApps: [app])
        XCTAssertEqual(candidates.map(\.text), ["订单号 ABC123\n今晚在松林酒家吃饭"])
        let row = try XCTUnwrap(candidates.first)
        let evidence = await store.xiaEvidence(id: row.id)
        XCTAssertEqual(evidence?.app, app)
        let repaired = await store.indexedHistory(from: at, to: at.addingTimeInterval(1), before: .max,
                                                  apps: XiaInvitation.chatApps, query: "", limit: 10)
        XCTAssertEqual(repaired.map(\.id), [row.id])
        XCTAssertTrue(repaired.first?.facts.fields.allSatisfy { $0.kind.hasPrefix("appointment_") } == true)
        await store.deleteEverything()
        let deleted = await store.invitationEntries(since: at, notificationApps: [], screenApps: [app])
        XCTAssertTrue(deleted.isEmpty)
    }

    func testNoOverlapAcrossChatsOrNotificationBoundaries() {
        let repeated = "Tôi sẽ gửi báo giá ngày mai.\nMình gặp nhau ở quán cà phê."
        let first = HistoryEntry(id: 1, at: Date(), app: "vn.com.vng.zingalo", title: "An", text: "Xin chào\n" + repeated)
        func second(_ title: String = "An", app: String = "vn.com.vng.zingalo", offset: Double = 1,
                    source: String = "screen") -> HistoryEntry {
            HistoryEntry(id: 2, at: first.at.addingTimeInterval(offset), app: app, title: title,
                         text: repeated + "\nOK", source: source)
        }
        XCTAssertEqual(XiaChatBoundary.leadingOverlap(first, second()), 2)
        for unrelated in [second("Bình"), second(""), second(app: "com.tencent.xin"), second(offset: -1),
                          second(offset: 301), second(source: "notification")] {
            XCTAssertEqual(XiaChatBoundary.leadingOverlap(first, unrelated), 0)
        }
        let generic = HistoryEntry(id: 3, at: first.at, app: first.app, title: "Zalo", text: repeated)
        XCTAssertEqual(XiaChatBoundary.leadingOverlap(generic, second("Zalo")), 0)
    }

    func testConfirmedVietnameseFlightInSummaryAndTicketQuery() async throws {
        let now = Date()
        let app = "example.airline"
        store.add(at: now, app: app, title: "ĐẶT VÉ THÀNH CÔNG",
                  text: "Chuyến bay VN123, Nhà ga T2, Quầy làm thủ tục A12, Cửa ra máy bay B4")
        let start = now.addingTimeInterval(-60)
        let hits = await store.travelTicketEntries(since: start, notificationApps: [], screenApps: [app])
        let index = await store.indexedHistory(from: start, to: now.addingTimeInterval(60),
                                               before: .max, apps: [app], query: "VN123", limit: 10)
        let result = try XCTUnwrap(index.first)
        XCTAssertEqual(hits.first?.id, result.id)
        XCTAssertEqual(result.facts.fields.map(\.value), ["VN123", "T2", "A12", "B4"])
    }
}
