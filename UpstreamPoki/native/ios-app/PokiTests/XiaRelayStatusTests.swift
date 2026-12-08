import XCTest
@testable import Poki

@MainActor
final class XiaRelayStatusTests: XCTestCase {
    func testReadOnlyRelayReceivesStatusWhileAutomationIsOff() async throws {
        let fixture = try IsolatedTestStorage(prefix: "xiavis-relay-status")
        defer { try? fixture.tearDown() }
        let model = AppModel(storage: fixture.storage)
        defer { model.setRelayEnabled(false) }

        XCTAssertFalse(model.sessionOn)
        XCTAssertTrue(model.setRelay("http://127.0.0.1:1"))
        // The local port refuses the connection. That result must reach the UI even
        // though this app never started an automation session.
        for _ in 0..<100 {
            if model.relayStatus.isOffline { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertTrue(model.relayStatus.isOffline)
        XCTAssertFalse(model.sessionOn)

        model.setRelayEnabled(false)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(model.relayStatus, .off)
    }
}
