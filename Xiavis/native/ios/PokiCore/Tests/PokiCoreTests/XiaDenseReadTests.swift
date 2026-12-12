import Foundation
import XCTest
@testable import PokiCore

final class XiaDenseReadTests: XCTestCase {
    func testRetriesFreshPairAfterHeldPictureWithoutReplayingInput() async {
        let wda = FakeWDA(dynamicSize: true)
        let (core, _, _) = makeCore(wda)
        let pictures = LockedBox(0)
        let polls = LockedBox(0)
        wda.set("GET /screenshot") { _ in
            let attempt = pictures.update { count in count += 1; return count }
            if attempt == 1 {
                wda.source([("Button", "Updated")])
                return (500, ["value": ["error": "unable to capture screen", "message": "target_display_unavailable"]])
            }
            return (200, ["value": .string(Data("new".utf8).base64EncodedString())])
        }
        wda.set("GET /status") { _ in
            let poll = polls.update { count in count += 1; return count }
            return (200, ["value": ["ready": true, "pictureBusy": .bool(poll == 1)]])
        }
        let read = await core.runner.read(timeout: 4, extra: 4, targetBundleID: "com.tencent.xin")
        XCTAssertEqual(read.elements.map(\.text), ["Updated"])
        XCTAssertEqual(read.png, Data("new".utf8))
        XCTAssertEqual(wda.sent.filter { ["GET /source", "GET /screenshot", "GET /status"].contains($0) },
                       ["GET /source", "GET /screenshot", "GET /status", "GET /status", "GET /source", "GET /screenshot"])
        XCTAssertFalse(wda.sent.contains { $0.hasPrefix("POST") && !["POST /session", "POST /appium/settings"].contains($0) })
    }

    func testTransientTreeRefusalRetainsCompatibilityWindowPrivacy() async {
        let wda = FakeWDA(dynamicSize: true)
        let (core, _, _) = makeCore(wda)
        let reads = LockedBox(0)
        wda.set("GET /source") { _ in
            let attempt = reads.update { count in count += 1; return count }
            if attempt == 1 {
                return (500, ["value": ["error": "unknown error", "message": "app_unresponsive"]])
            }
            let xml = #"<AppiumAUT screenCoordinates="unavailable"><XCUIElementTypeApplication><XCUIElementTypeSecureTextField x="1" y="2" width="100" height="22"/></XCUIElementTypeApplication></AppiumAUT>"#
            return (200, ["value": .string(xml)])
        }
        let read = await core.runner.read(timeout: 4, extra: 4, format: "xml", targetBundleID: "com.ss.iphone.ugc.Aweme")
        XCTAssertEqual(reads.value, 2)
        XCTAssertTrue(read.coordinatesUnavailable)
        XCTAssertTrue(read.unpositioned.hasSecureField)
        XCTAssertTrue(read.elements.isEmpty)
        XCTAssertNotNil(read.png)
        XCTAssertEqual(wda.sent.filter { $0 == "GET /screenshot" }.count, 1)
    }

    func testPersistentDisplayFailureStopsAfterOneRetry() async {
        let wda = FakeWDA(dynamicSize: true)
        let (core, _, _) = makeCore(wda)
        wda.set("GET /screenshot") { _ in
            (500, ["value": ["error": "unable to capture screen", "message": "target_display_unavailable"]])
        }
        let read = await core.runner.read(timeout: 4, extra: 4, targetBundleID: "com.tencent.xin")
        XCTAssertNil(read.png)
        XCTAssertTrue(read.notes.contains { $0.contains("target_display_unavailable") })
        XCTAssertEqual(wda.sent.filter { $0 == "GET /source" }.count, 2)
        XCTAssertEqual(wda.sent.filter { $0 == "GET /screenshot" }.count, 2)
    }
}
