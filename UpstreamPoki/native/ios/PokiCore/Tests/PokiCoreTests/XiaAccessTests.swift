import XCTest
@testable import PokiCore

final class XiaAccessTests: XCTestCase {
    private func xiavis(revision: LockedBox<UInt64?>, onSummary: @escaping XiaTodoMCP.Callback) -> PokiCore {
        let (core, _, _) = makeCore {
            $0.xiaTodoSurface = XiaTodoMCP(
                summaries: onSummary, originals: { _ in XCTFail("No grant"); return [:] },
                createTodo: { _ in XCTFail("Read-only"); return [:] },
                summaryAccess: XiaTodoSummaryAccess(revision: { revision.value }, check: { _, _ in .share }),
                originalAccess: XiaTodoSummaryAccess(revision: { nil }, check: { _, _ in .share })
            )
        }
        return core
    }

    func testOnlySummariesAndNoPhoneControl() async {
        let core = xiavis(revision: LockedBox(1)) { _ in ["summaries": [], "next_cursor": "7"] }
        let names = Set(core.listedTools.compactMap { $0["name"]?.string })
        XCTAssertEqual(names, ["status", "screen_history", "screen_summaries", "screen_originals", "create_todo"])
        for name in ["screen_history", "screen_summaries"] {
            let answer = await core.call(name, ["query": "báo giá"])
            XCTAssertFalse(answer.isError, answer.text)
            XCTAssertTrue(answer.text.contains("next_cursor"))
            XCTAssertNil(answer.jpeg)
        }
        for (name, args) in [("look", JSON.object([:])), ("do", ["actions": []]),
                             ("screen_originals", ["source_ids": ["screen:42"]]),
                             ("create_todo", ["title": "fixture", "idempotency_key": "key"]),
                             ("screen_history", ["app": "WeChat"]), ("screen_summaries", ["limit": -1])] {
            let response = await core.call(name, args)
            XCTAssertTrue(response.isError, name)
        }
    }

    func testCancelledGrantCannotReleaseAnInFlightResult() async {
        let revision = LockedBox<UInt64?>(1)
        let core = xiavis(revision: revision) { _ in
            revision.value = 2
            return ["summaries": ["fixture-private"]]
        }
        let result = await core.call("screen_history", [:])
        XCTAssertTrue(result.isError)
        XCTAssertFalse(result.text.contains("fixture-private"))
    }

    func testLockedBeforeQueryDoesNotRead() async {
        let core = xiavis(revision: LockedBox(nil)) { _ in XCTFail("Must not read"); return [:] }
        let result = await core.call("screen_history", [:])
        XCTAssertTrue(result.isError)
    }
}
