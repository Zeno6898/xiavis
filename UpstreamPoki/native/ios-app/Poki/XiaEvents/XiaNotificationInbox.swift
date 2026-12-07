import AppIntents
import Foundation
import UIKit

struct XiaNotification: Codable, Hashable, Sendable {
    enum TimeBasis: String, Codable, Sendable { case systemReported, receivedOnDevice }

    let id: UUID
    let app: String
    let title: String?
    let subtitle: String?
    let sender: String?
    let conversation: String?
    let body: String?
    let at: Date
    let timeBasis: TimeBasis
    let preview: Bool
}

actor XiaNotificationInbox {
    static let shared = XiaNotificationInbox()
    private let files = FileManager.default
    private var draining = false

    private var directory: URL {
        files.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("XiaNotificationInbox", isDirectory: true)
    }

    func prepare() throws {
        var folder = directory
        if !files.fileExists(atPath: folder.path) {
            try files.createDirectory(at: folder, withIntermediateDirectories: true,
                                      attributes: [.protectionKey: FileProtectionType.completeUnlessOpen])
        }
        if try folder.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true { return }
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
    }

    func enqueue(_ notification: XiaNotification) throws -> Bool {
        guard XiaHistoryPolicy.allows(.notification, app: notification.app) else { return false }
        let parts = [notification.title, notification.subtitle, notification.sender, notification.conversation, notification.body]
            .compactMap { $0 }
        guard parts.reduce(0, { $0 + $1.utf8.count }) <= 32_768,
              parts.contains(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
              notification.at.timeIntervalSinceReferenceDate.isFinite,
              !XiaHistoryPolicy.containsCredentials(parts) else { return false }
        if XiaHistoryPolicy.hasBareCode(notification.body), XiaHistoryFacts.extract(parts).fields.isEmpty { return false }
        try prepare()
        // Class B permits a new closed file to be enqueued while iOS is locked. Once closed, the
        // payload is unreadable until the phone unlocks. The already-protected history store is reused on drain.
        let url = directory.appendingPathComponent(notification.id.uuidString).appendingPathExtension("json")
        try JSONEncoder().encode(notification).write(to: url, options: [.atomic, .completeFileProtectionUnlessOpen])
        return true
    }

    @discardableResult
    func drain() async -> Int {
        guard !draining else { return 0 }
        draining = true
        defer { draining = false }
        guard await MainActor.run(body: { UIApplication.shared.isProtectedDataAvailable }) else { return 0 }
        var count = 0
        for file in pending() {
            guard let data = try? Data(contentsOf: file) else { continue }
            guard let event = try? JSONDecoder().decode(XiaNotification.self, from: data) else {
                try? files.removeItem(at: file)
                continue
            }
            if !XiaHistoryPolicy.allows(.notification, app: event.app) {
                try? files.removeItem(at: file)
            } else if await HistoryStore.shared.addNotification(event) {
                try? files.removeItem(at: file)
                count += 1
            }
        }
        return count
    }

    func discard(from start: Date = .distantPast, to end: Date = .distantFuture) {
        for file in pending() {
            if start != .distantPast || end != .distantFuture {
                guard let data = try? Data(contentsOf: file),
                      let event = try? JSONDecoder().decode(XiaNotification.self, from: data),
                      event.at >= start, event.at < end else { continue }
            }
            try? files.removeItem(at: file)
        }
    }

    func discard(app: String) {
        for file in pending() {
            guard let data = try? Data(contentsOf: file),
                  let event = try? JSONDecoder().decode(XiaNotification.self, from: data),
                  event.app.caseInsensitiveCompare(app) == .orderedSame else { continue }
            try? files.removeItem(at: file)
        }
    }

    private func pending() -> [URL] {
        ((try? files.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? [])
            .filter { $0.pathExtension == "json" }
    }
}

@available(iOS 27.0, *)
struct XiaReceiveNotificationIntent: AppIntent {
    static let title: LocalizedStringResource = "保存通知到 xiavis"
    static let description = IntentDescription("保存快捷指令提供的已授权 App 通知字段。")
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed
    static var supportedModes: IntentModes { .background }

    @Parameter(title: "来源 App Bundle Identifier") var sourceApp: String
    @Parameter(title: "标题") var notificationTitle: String?
    @Parameter(title: "副标题") var subtitle: String?
    @Parameter(title: "发送者（系统提供时）") var sender: String?
    @Parameter(title: "会话（系统提供时）") var conversation: String?
    @Parameter(title: "正文") var body: String?
    @Parameter(title: "通知时间（系统提供时）") var reportedAt: Date?
    @Parameter(title: "仅有预览或范围不明", default: true) var preview: Bool

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let app = sourceApp.trimmingCharacters(in: .whitespacesAndNewlines)
        let receipt = XiaNotification(id: UUID(), app: app, title: notificationTitle, subtitle: subtitle,
                                      sender: sender, conversation: conversation, body: body, at: reportedAt ?? Date(),
                                      timeBasis: reportedAt == nil ? .receivedOnDevice : .systemReported, preview: preview)
        guard try await XiaNotificationInbox.shared.enqueue(receipt) else {
            return .result(value: "未保存。请检查来源 App、收通知权限或通知字段。")
        }
        if await XiaNotificationInbox.shared.drain() > 0 {
            await MainActor.run { HistoryCapture.shared.notificationHistoryChanged() }
        }
        return .result(value: "已接收通知")
    }
}
