import XCTest
@testable import Poki

final class XiaVoiceInputTests: XCTestCase {
    func testOnlyOneConfirmedTranscriptCanTriggerAnAction() {
        var input = XiaVoiceInput()
        let id = input.request()
        XCTAssertTrue(input.begin(id))
        XCTAssertTrue(input.partial("提醒我今晚六点", key: id))
        XCTAssertFalse(input.partial("提醒我今晚六点", key: id))
        XCTAssertTrue(input.finish(id))
        XCTAssertFalse(input.finish(id))
        XCTAssertFalse(input.partial("提醒我今晚六点吃饭", key: id))
        XCTAssertEqual(input.takeFinal("  提醒我今晚七点吃饭。  ", key: id), "提醒我今晚七点吃饭。")
        XCTAssertNil(input.takeFinal("提醒我再买一张票", key: id))
        XCTAssertEqual(input.text, "提醒我今晚七点吃饭。")
        XCTAssertNil(input.key)
    }

    func testPartialResultStaysEditableAndCannotCommitAfterRecognitionFailure() {
        var input = XiaVoiceInput()
        let id = input.request()
        XCTAssertTrue(input.begin(id))
        XCTAssertTrue(input.partial("帮我记一下今晚吃饭", key: id))
        XCTAssertTrue(input.finish(id))
        XCTAssertNil(input.takeFinal(nil, key: id))
        XCTAssertEqual(input.phase, .draft)
        XCTAssertEqual(input.text, "帮我记一下今晚吃饭")
        XCTAssertNil(input.takeFinal(input.text, key: id))
    }

    func testStalePermissionAndCancelledAudioCannotEnterNewSession() {
        var input = XiaVoiceInput()
        let prior = input.request()
        input.cancel()
        XCTAssertFalse(input.begin(prior))
        let cancelled = input.request()
        XCTAssertTrue(input.begin(cancelled))
        input.cancel()
        let next = input.request()
        XCTAssertTrue(input.begin(next))
        XCTAssertFalse(input.partial("旧内容", key: cancelled))
        XCTAssertFalse(input.finish(cancelled))
        XCTAssertNil(input.takeFinal("添加待办，我已经离开了", key: cancelled))
        XCTAssertEqual(input.key, next)
        XCTAssertEqual(input.text, "")
        XCTAssertEqual(input.takeFinal("今天有哪些待办？", key: next), "今天有哪些待办？")
    }

    func testDeniedPermissionAndEmptyRetryKeepUnsentTextButNeverReplayACompletedCommand() {
        var input = XiaVoiceInput()
        input.text = "明天给小禾发报价"
        let denied = input.request()
        input.cancel()
        XCTAssertFalse(input.begin(denied))
        XCTAssertEqual(input.text, "明天给小禾发报价")
        let silent = input.request()
        XCTAssertTrue(input.begin(silent))
        XCTAssertNil(input.takeFinal(nil, key: silent))
        XCTAssertEqual(input.text, "明天给小禾发报价")
        let successful = input.request()
        XCTAssertTrue(input.begin(successful))
        XCTAssertEqual(input.takeFinal("今晚和小禾吃饭", key: successful), "今晚和小禾吃饭")
        let retry = input.request(keepingDraft: false)
        XCTAssertTrue(input.begin(retry))
        input.cancel()
        XCTAssertTrue(input.text.isEmpty)
        XCTAssertNil(input.takeFinal("旧内容", key: successful))
    }

    func testNoActionWhileAwaitingPermissionsOrWithoutWords() {
        var input = XiaVoiceInput()
        let id = input.request()
        XCTAssertFalse(input.partial("今晚吃饭", key: id))
        XCTAssertNil(input.takeFinal("提醒我今晚去吃饭", key: id))
        XCTAssertTrue(input.begin(id))
        XCTAssertNil(input.takeFinal(" \n  ", key: id))
        XCTAssertNil(input.key)
    }
}
