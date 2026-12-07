import Foundation

public struct DeviceAppSnapshot: Codable, Sendable {
    public let capturedAt: Date
    public let apps: [InstalledApp]

    public init(capturedAt: Date, apps: [InstalledApp]) {
        self.capturedAt = capturedAt
        self.apps = apps
    }

    public static func fromDeviceCtl(_ data: Data, capturedAt: Date = .now) throws -> Self {
        let report = try JSONDecoder().decode(DeviceCtlReport.self, from: data)
        guard report.info.commandType == "devicectl.device.info.apps", report.info.outcome == "success",
              report.info.arguments.contains("--include-all-apps"), report.result.matchingBundleIdentifier == nil,
              !report.info.arguments.contains(where: {
                  $0 == "-s" || $0 == "--search" || $0.hasPrefix("--search=") ||
                  $0 == "--bundle-id" || $0.hasPrefix("--bundle-id=")
              }) else {
            throw InventoryError.incompleteReport
        }
        let apps = report.result.apps.filter { $0.hidden != true && $0.internalApp != true }
            .map { app in
                let name = app.name.trimmingCharacters(in: .whitespacesAndNewlines)
                return InstalledApp(id: app.bundleIdentifier, name: name.isEmpty ? app.bundleIdentifier : name)
            }
        guard !apps.isEmpty else { throw InventoryError.incompleteReport }
        return .init(capturedAt: capturedAt, apps: apps)
    }

    public static func decodeSnapshot(_ data: Data, now: Date = .now) throws -> Self {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let snapshot = try decoder.decode(Self.self, from: data)
        guard !snapshot.apps.isEmpty, snapshot.apps.count <= 5_000,
              snapshot.capturedAt <= now.addingTimeInterval(300) else { throw InventoryError.incompleteReport }
        return snapshot
    }

    public func encodeSnapshot() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }
}

private struct DeviceCtlReport: Decodable {
    let info: Info
    let result: Result

    struct Info: Decodable {
        let commandType: String
        let outcome: String
        let arguments: [String]
    }

    struct Result: Decodable {
        let apps: [App]
        let matchingBundleIdentifier: String?
    }

    struct App: Decodable {
        let bundleIdentifier: String
        let name: String
        let hidden: Bool?
        let internalApp: Bool?
    }
}

public enum InventoryError: LocalizedError {
    case incompleteReport

    public var errorDescription: String? { "请使用从 Duo 完整导出的安装名单。" }
}
