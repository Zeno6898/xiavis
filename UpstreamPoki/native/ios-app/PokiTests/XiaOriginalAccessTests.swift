import UIKit
import XCTest
@testable import Poki

@MainActor
final class XiaOriginalAccessTests: XCTestCase {
    @MainActor
    private final class Device {
        var state: UIApplication.State = .active
        var allowed: Set<String> = ["example.one", "example.two"]
        var unlocked = true
        var revision: UInt64? = 10
        var prompts: [String] = []
        var reply: @MainActor () async -> Bool = { true }

        func access() -> XiaOriginalAccess {
            XiaOriginalAccess(boundary: .init(
                state: { self.state },
                permits: { self.unlocked && self.allowed.contains($0) },
                revision: { self.revision },
                confirm: { app in
                    self.prompts.append(app)
                    return await self.reply()
                },
                changed: { self.revision = self.revision.map { $0 &+ 1 } }
            ))
        }
    }

    func testRequiresFreshConfirmationAndPreservesExistingGrantOnCancellation() async throws {
        let device = Device()
        let access = device.access()
        let before = Date.now
        let first = await access.authorize(app: "Example.One")
        XCTAssertTrue(first)
        let window = try XCTUnwrap(access.window)
        XCTAssertGreaterThanOrEqual(window.expiresAt, before.addingTimeInterval(600))
        XCTAssertLessThanOrEqual(window.expiresAt, Date.now.addingTimeInterval(600))
        device.reply = { false }
        let denied = await access.authorize(app: "example.two")
        XCTAssertFalse(denied)
        XCTAssertEqual(device.prompts, ["example.one", "example.two"])
        XCTAssertEqual(device.revision, 11)
        XCTAssertEqual(access.window?.expiresAt, window.expiresAt)
        device.state = .background
        XCTAssertEqual(access.activeApp, "example.one")
        access.revoke(app: "EXAMPLE.ONE")
        XCTAssertNil(access.activeApp)
        XCTAssertEqual(device.revision, 12)
    }

    func testDoesNotPromptWhenBlockedOrDeleting() async {
        let device = Device()
        let access = device.access()
        await access.authorize(app: "example.denied")
        device.state = .background
        await access.authorize(app: "example.one")
        device.state = .active
        device.unlocked = false
        await access.authorize(app: "example.one")
        device.unlocked = true
        device.revision = nil
        await access.authorize(app: "example.one")
        XCTAssertTrue(device.prompts.isEmpty)
        XCTAssertNil(access.window)
    }

    func testLateSuccessCannotOverrideLockRevocationOrRevisionChange() async {
        let device = Device()
        let access = device.access()
        device.reply = { [weak access] in
            access?.revoke(app: "example.one")
            return true
        }
        await access.authorize(app: "example.one")
        XCTAssertNil(access.window)
        device.reply = { [weak device] in device?.revision = 15; return true }
        await access.authorize(app: "example.one")
        XCTAssertNil(access.window)
        device.reply = { [weak device] in device?.unlocked = false; return true }
        await access.authorize(app: "example.one")
        XCTAssertNil(access.window)
        device.unlocked = true
        device.reply = { [weak device] in device?.allowed.remove("example.one"); return true }
        await access.authorize(app: "example.one")
        XCTAssertNil(access.window)
        device.reply = { [weak device] in device?.state = .background; return true }
        await access.authorize(app: "example.two")
        XCTAssertNil(access.window)
        XCTAssertFalse(access.isAuthorizing)
        XCTAssertEqual(device.prompts.count, 5)
    }

    func testConcurrentApprovalAndCancelledCallerCannotOpenAWindow() async {
        let device = Device()
        let access = device.access()
        device.reply = { [weak access] in
            let other = await access?.authorize(app: "example.two")
            XCTAssertEqual(other, false)
            withUnsafeCurrentTask { $0?.cancel() }
            return true
        }
        let caller = Task { await access.authorize(app: "example.one") }
        let granted = await caller.value
        XCTAssertFalse(granted)
        XCTAssertNil(access.window)
        XCTAssertFalse(access.isAuthorizing)
        XCTAssertEqual(device.prompts, ["example.one"])
    }
}
