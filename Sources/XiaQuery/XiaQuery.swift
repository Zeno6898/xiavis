import Foundation
import XiaCore

@main
struct XiaQuery {
    static func main() async {
        do {
            switch Array(CommandLine.arguments.dropFirst()) {
            case ["demo"]:
                try await runDemo()
            case ["inventory"]:
                let snapshot = try DeviceAppSnapshot.fromDeviceCtl(try readInput(limit: 8_388_608))
                FileHandle.standardOutput.write(try snapshot.encodeSnapshot())
            case let args where args.count == 2 && args[0] == "read":
                let url = URL(fileURLWithPath: args[1])
                guard FileManager.default.fileExists(atPath: url.path) else { throw CommandError.missingStore }
                let query = try NoraReadOnly.decode(try readInput(limit: 65_536))
                let readOnly = NoraReadOnly(store: try RecordStore(fileURL: url))
                print(try await readOnly.response(to: query))
            case ["--help"], ["help"]:
                print("xia-query demo\nxia-query read <local-records.json> < query.json\nxia-query inventory < devicectl-apps.json")
            default:
                throw CommandError.usage
            }
        } catch {
            FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
            Foundation.exit(1)
        }
    }

    private static func readInput(limit: Int) throws -> Data {
        var data = Data()
        while data.count <= limit {
            let chunk = try FileHandle.standardInput.read(upToCount: min(65_536, limit + 1 - data.count)) ?? Data()
            if chunk.isEmpty { return data }
            data.append(chunk)
        }
        throw CommandError.payloadTooLarge
    }

    private static func runDemo() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("xia-sample-\(UUID())", isDirectory: true)
        let url = root.appendingPathComponent("records.json")
        let store = try RecordStore(fileURL: url)
        defer { try? FileManager.default.removeItem(at: root) }
        let zalo = "vn.com.vng.zingalo"
        let coffee = "example.xiaminger.coffee"
        let initialTime = Date(timeIntervalSince1970: 1_796_614_800)
        try await store.confirmSource(id: zalo, name: "Zalo")
        try await store.confirmSource(id: coffee, name: "样本咖啡")
        try await store.setPermissions(.init(readPages: true, allowOriginals: true), for: zalo)
        try await store.setPermission(.receiveNotifications, enabled: true, for: coffee)

        let pages = [
            ["Tôi sẽ gửi báo giá ngày mai.", "Tôi sẽ gửi lúc 3 giờ chiều."],
            ["Tôi sẽ gửi lúc 3 giờ chiều.", "Tôi sẽ gửi từ văn phòng."]
        ]
        var evidenceID: UUID?
        for (index, lines) in pages.enumerated() {
            let draft = CaptureDraft(sourceID: zalo, kind: .accessibility, scope: .page,
                                     capturedAt: initialTime.addingTimeInterval(Double(index)),
                                     conversation: "样本工程", contact: "An (样本)",
                                     segments: lines.map { CaptureSegment(text: $0) })
            guard case .saved(let id) = try await store.ingest(draft) else { throw CommandError.sampleFailed }
            if evidenceID == nil { evidenceID = id }
        }
        let notification = NotificationInput(sourceID: coffee, title: "咖啡已做好",
                                             body: "取餐号 M27", timestamp: initialTime, previewOnly: false)
        guard case .saved = try await store.ingest(notification.draft()), let evidenceID else {
            throw CommandError.sampleFailed
        }

        let readOnly = NoraReadOnly(store: try RecordStore(fileURL: url))
        var search = NoraQuery(operation: .search)
        search.keyword = "报价"
        search.sourceID = zalo
        search.contact = "An"
        search.from = initialTime
        search.through = initialTime.addingTimeInterval(60)
        var conversation = NoraQuery(operation: .conversation)
        conversation.sourceID = zalo
        conversation.conversation = "样本工程"
        print("报价摘要（合成样本）\n\(try await readOnly.response(to: search))")
        print("Zalo 逐段原文（合成样本）\n\(try await readOnly.response(to: conversation))")
        search = NoraQuery(operation: .search)
        search.sourceID = coffee
        print("通知摘要（合成样本）\n\(try await readOnly.response(to: search))")

        let reminders = try ReminderStore(url: root.appendingPathComponent("follow-ups.json"))
        let place = try await reminders.addPlace(label: "办公室")
        let task = try await reminders.addTask(title: "回办公室发报价", placeID: place.id,
                                                evidenceRecordID: evidenceID, at: initialTime)
        let arrival = try await reminders.recordVisit(placeID: place.id, kind: .arrival, at: initialTime.addingTimeInterval(3600))
        let repeatedArrival = try await reminders.recordVisit(placeID: place.id, kind: .arrival, at: initialTime.addingTimeInterval(3660))
        guard arrival.reminders.count == 1, repeatedArrival.reminders.isEmpty else { throw CommandError.sampleFailed }
        try await reminders.completeTask(id: task.id, at: initialTime.addingTimeInterval(4200))
        print("地点待办（合成样本）\n办公室到达，待办入队 1 次，重复到达入队 0 次，已手动完成。")
    }
}

private enum CommandError: LocalizedError {
    case usage, missingStore, payloadTooLarge, sampleFailed

    var errorDescription: String? {
        switch self {
        case .usage: "用 `xia-query --help` 查看命令。"
        case .missingStore: "本地记录文件不存在。"
        case .payloadTooLarge: "输入文件超出大小限制。"
        case .sampleFailed: "合成样本验证失败。"
        }
    }
}
