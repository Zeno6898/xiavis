import Foundation
import Testing
@testable import XiaCore

@Suite
struct NotificationTests {
    @Test
    func deviceInventoryImportKeepsPermissionAndSyncTime() async throws {
        let raw = Data(#"""
        {"info":{"commandType":"devicectl.device.info.apps","outcome":"success","arguments":["--include-all-apps"]},
         "result":{"deviceIdentifier":"omit-this-id","apps":[{"bundleIdentifier":"vn.com.vng.zingalo","name":"Zalo"},
                   {"bundleIdentifier":"hidden.example.app","name":"Hidden","hidden":true}]}}
        """#.utf8)
        let time = Date(timeIntervalSince1970: 1_796_614_800)
        let output = try DeviceAppSnapshot.fromDeviceCtl(raw, capturedAt: time).encodeSnapshot()
        #expect(!String(decoding: output, as: UTF8.self).contains("omit-this-id"))
        let snapshot = try DeviceAppSnapshot.decodeSnapshot(output, now: time)
        #expect(snapshot.apps.map(\.id) == ["vn.com.vng.zingalo"])

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("xia-inventory-test-\(UUID())")
        let store = try RecordStore(fileURL: root.appendingPathComponent("records.json"))
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.syncInstalledApps(snapshot.apps, at: snapshot.capturedAt)
        let source = try #require(try await store.sources().first)
        #expect(source.permissions == .init())
        #expect(source.isInstalled == true)
        try await store.setPermission(.receiveNotifications, enabled: true, for: source.id)
        try await store.syncInstalledApps(snapshot.apps, at: time.addingTimeInterval(1))
        let updated = try await store.sources().first
        #expect(updated?.permissions.receiveNotifications == true)
        #expect(try await store.lastInventorySync() == time.addingTimeInterval(1))
        #expect(throws: InventoryError.self) {
            let filteredReport = String(decoding: raw, as: UTF8.self).replacingOccurrences(of: "--include-all-apps", with: "--search")
            _ = try DeviceAppSnapshot.fromDeviceCtl(Data(filteredReport.utf8), capturedAt: time)
        }
    }

    @Test
    func notificationRoundTripAndRevocation() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("xia-notification-tests-\(UUID())")
        let url = root.appendingPathComponent("records.json")
        let store = try RecordStore(fileURL: url)
        defer { try? FileManager.default.removeItem(at: root) }

        let id = "example.coffee"
        let time = Date(timeIntervalSince1970: 1_796_614_800)
        let input = NotificationInput(sourceID: id, title: "咖啡已做好", subtitle: "取餐通知",
                                      body: "取餐号 M27", timestamp: time, previewOnly: false)
        #expect(try await store.ingest(input.draft()) == .ignored(.unconfirmedSource))
        try await store.confirmSource(id: id, name: "咖啡")
        #expect(try await store.ingest(input.draft()) == .ignored(.permissionDisabled))
        try await store.setPermissions(.init(receiveNotifications: true, allowOriginals: true), for: id)

        guard case .saved(let recordID) = try await store.ingest(input.draft()) else {
            Issue.record("Expected a saved notification")
            return
        }
        let reopened = try RecordStore(fileURL: url)
        let summary = try #require(try await reopened.search(.init(sourceID: id, item: "取餐")).first)
        #expect(summary.kind == .notification)
        #expect(summary.scope == .systemPayload)
        #expect(summary.timeBasis == .systemReported)
        #expect(summary.capturedAt == time)
        #expect(summary.fields.first?.value == "M27")
        #expect(summary.contact == nil)
        #expect(summary.conversation == nil)
        let originals = try await NoraReadOnly(store: reopened).originals(recordIDs: [recordID])
        #expect(originals.first?.title == "咖啡已做好")
        #expect(originals.first?.subtitle == "取餐通知")
        #expect(originals.first?.segments.first?.text == "取餐号 M27")

        let preview = NotificationInput(sourceID: id, title: "新通知", previewOnly: false)
        guard case .saved(let previewID) = try await store.ingest(preview.draft(receivedAt: time)) else {
            Issue.record("Expected a title-only notification to be saved as a preview")
            return
        }
        let previewRecord = try await reopened.originals(recordIDs: [previewID]).first
        #expect(previewRecord?.record.scope == .preview)
        #expect(previewRecord?.record.timeBasis == .receivedOnDevice)
        #expect(previewRecord?.segments.isEmpty == true)

        let otp = NotificationInput(sourceID: id, title: "账号登录", body: "验证码 782413")
        #expect(try await store.ingest(otp.draft()) == .ignored(.sensitiveContent))
        #expect(try !String(contentsOf: url, encoding: .utf8).contains("782413"))
        try await store.setPermission(.allowOriginals, enabled: false, for: id)
        #expect(try await reopened.originals(recordIDs: [recordID]).isEmpty)
        #expect(try await reopened.localOriginal(recordID: recordID) != nil)
        try await store.setPermission(.receiveNotifications, enabled: false, for: id)
        #expect(try await reopened.search().isEmpty)
        #expect(try await reopened.ingest(input.draft()) == .ignored(.permissionDisabled))
        #expect(try await store.delete(.app(id)) == 2)
    }
}
