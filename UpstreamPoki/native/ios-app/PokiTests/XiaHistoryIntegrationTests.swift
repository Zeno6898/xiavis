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
