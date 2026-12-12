import XCTest
@testable import Poki

@MainActor
final class XiaRelayStatusTests: XCTestCase {
    func testOnlyCurrentVisibleUnexpiredRequestCanBeApproved() {
        let ask = AppModel.ConnectionAsk(client: "Sample", callback: "example.org", connector: "Test")
        XCTAssertTrue(ask.canAllow(id: ask.id, active: true, now: ask.expires.addingTimeInterval(-1)))
        XCTAssertFalse(ask.canAllow(id: UUID(), active: true, now: .now))
        XCTAssertFalse(ask.canAllow(id: ask.id, active: false, now: .now))
        XCTAssertFalse(ask.canAllow(id: ask.id, active: true, now: ask.expires))
        XCTAssertEqual(AppModel.ConnectionAsk.display("A\nB\u{202e}C", limit: 8), "ABC")
        XCTAssertEqual(AppModel.ConnectionAsk.display("  \n", limit: 8), "未提供")
    }

    func testRelayLabelTracksTheConnectionIndependentlyOfIssuedAddresses() {
        XCTAssertEqual(XiaConnectionStatus.relay(configured: false, enabled: true, status: .ready), "未设置中继")
        XCTAssertEqual(XiaConnectionStatus.relay(configured: true, enabled: false, status: .ready), "中继已关闭")
        XCTAssertEqual(XiaConnectionStatus.relay(configured: true, enabled: true, status: .off), "中继未连接")
        XCTAssertEqual(XiaConnectionStatus.relay(configured: true, enabled: true, status: .connecting), "中继连接中")
        XCTAssertEqual(XiaConnectionStatus.relay(configured: true, enabled: true, status: .offline("test")), "中继离线")
        XCTAssertEqual(XiaConnectionStatus.relay(configured: true, enabled: true, status: .ready), "中继在线")
    }

    func testReadingCanRemainActiveAfterTheLoopbackStopsResponding() {
        let state = XiaConnectionStatus(loopback: .noAnswer, saved: true, rejected: false, silent: false, verified: true)
        XCTAssertEqual(state.summary(reading: .connected, held: nil), "读屏已连接")
        XCTAssertEqual(state.summary(reading: .findingForeground, held: nil), "识别前台 App")
        XCTAssertEqual(state.summary(reading: .connected, held: .locked), "等待解锁")
        XCTAssertEqual(state.summary(reading: .connected, held: .task), "读屏暂缓")
        XCTAssertEqual(state.summary(reading: .waiting, held: .noConnection), "回环未响应")
        XCTAssertEqual(state.summary(reading: nil, held: nil), "回环未响应")
        XCTAssertEqual(state.loopbackText, "未响应")
        XCTAssertEqual(state.pairingText, "已保存")
    }

    func testPairingFileOrAnsweringLoopbackAloneCannotProveConnectivity() {
        let pending = XiaConnectionStatus(loopback: .working(ms: 8), saved: true, rejected: false, silent: false, verified: false)
        XCTAssertEqual(pending.summary(reading: nil, held: nil), "配对待验证")
        XCTAssertEqual(pending.summary(reading: .waiting, held: nil), "读屏等待连接")
        let silent = XiaConnectionStatus(loopback: .working(ms: 8), saved: true, rejected: false, silent: true, verified: true)
        XCTAssertEqual(silent.summary(reading: .waiting, held: nil), "配对服务未响应")
        XCTAssertEqual(silent.pairingText, "配对服务未响应")
        let rejected = XiaConnectionStatus(loopback: .working(ms: 8), saved: true, rejected: true, silent: false, verified: true)
        XCTAssertEqual(rejected.summary(reading: nil, held: nil), "需要重新配对")
        let missing = XiaConnectionStatus(loopback: .off, saved: false, rejected: false, silent: false, verified: false)
        XCTAssertEqual(missing.summary(reading: .waiting, held: nil), "未配对")
    }

    func testRecheckRequiresANewPairingAcceptance() {
        let started = Date(timeIntervalSince1970: 100)
        let state = XiaConnectionStatus(loopback: .working(ms: 8), saved: true, rejected: false, silent: false, verified: true)
        XCTAssertEqual(state.pairingReport(since: started, acceptedAt: nil), "本次回环检测通过，配对未能验证。")
        XCTAssertEqual(state.pairingReport(since: started, acceptedAt: started.addingTimeInterval(-1)), "本次回环检测通过，配对未能验证。")
        XCTAssertEqual(state.pairingReport(since: started, acceptedAt: started.addingTimeInterval(1)), "本次回环和配对检测通过。")
        let lost = XiaConnectionStatus(loopback: .off, saved: true, rejected: false, silent: false, verified: true)
        XCTAssertEqual(lost.pairingReport(since: started, acceptedAt: started), "检测中回环已断开。")
    }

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
