import Foundation
import Observation
import XiaCore

struct AppServices: Sendable {
    private static let cache = ServiceCache()

    let records: RecordStore
    let reminders: ReminderStore
    let directory: URL

    static func open() throws -> AppServices { try cache.open() }

    private init() throws {
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                   appropriateFor: nil, create: true)
        var directory = support.appendingPathComponent("XiaMingEr", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        var attributes = URLResourceValues()
        attributes.isExcludedFromBackup = true
        try directory.setResourceValues(attributes)
        self.directory = directory
        records = try RecordStore(fileURL: directory.appendingPathComponent("records.json"))
        reminders = try ReminderStore(url: directory.appendingPathComponent("follow-ups.json"))
    }

    private final class ServiceCache: @unchecked Sendable {
        private let lock = NSLock()
        private var services: AppServices?

        func open() throws -> AppServices {
            lock.lock()
            defer { lock.unlock() }
            if let services { return services }
            let opened = try AppServices()
            services = opened
            return opened
        }
    }
}

@MainActor @Observable
final class AppModel {
    var sources: [AppSource] = []
    var records: [RecordSummary] = []
    var places: [SavedPlace] = []
    var tasks: [FollowUpTask] = []
    var visits: [VisitEvent] = []
    var locationStatus = "尚未启用地点提醒"
    var latestError: String?
    var filter = ""
    var lastInventorySync: Date?

    @ObservationIgnored private var location: LocationBridge?

    func refresh() async {
        do {
            let services = try AppServices.open()
            sources = try await services.records.sources()
            lastInventorySync = try await services.records.lastInventorySync()
            records = try await services.records.search(.init(keyword: filter.isEmpty ? nil : filter))
            let followUps = await services.reminders.snapshot()
            places = followUps.places
            tasks = followUps.tasks
            visits = followUps.visits
            if location == nil {
                let bridge = try LocationBridge.open()
                location = bridge
                bridge.onChange = { [weak self] message in
                    self?.locationStatus = message
                    Task { await self?.refresh() }
                }
                await bridge.start()
                locationStatus = bridge.status
            }
        } catch { show(error) }
    }

    func addSource(id: String, name: String) async {
        let bundle = id.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard bundle.range(of: #"^[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+$"#, options: .regularExpression) != nil,
              !title.isEmpty else {
            latestError = "请输入 App 名称和有效的 Bundle Identifier。"
            return
        }
        await change { services in try await services.records.confirmSource(id: bundle, name: title) }
    }

    func importInventory(_ result: Result<URL, any Error>) async {
        await change { services in
            let url = try result.get()
            let hasAccess = url.startAccessingSecurityScopedResource()
            defer { if hasAccess { url.stopAccessingSecurityScopedResource() } }
            let reader = try FileHandle(forReadingFrom: url)
            defer { try? reader.close() }
            let data = try reader.read(upToCount: 1_048_577) ?? Data()
            guard data.count <= 1_048_576 else { throw InventoryError.incompleteReport }
            let snapshot = try DeviceAppSnapshot.decodeSnapshot(data)
            try await services.records.syncInstalledApps(snapshot.apps, at: snapshot.capturedAt)
        }
    }

    func changePermission(_ permission: SourcePermission, enabled: Bool, sourceID: String) async {
        await change { services in try await services.records.setPermission(permission, enabled: enabled, for: sourceID) }
    }

    func delete(_ scope: DeletionScope) async {
        await change { services in _ = try await services.records.delete(scope) }
    }

    func original(for record: RecordSummary) async -> OriginalRecord? {
        do { return try await AppServices.open().records.localOriginal(recordID: record.id) }
        catch { show(error); return nil }
    }

    func addPlace(label: String) async {
        await change { services in
            _ = try await services.reminders.addPlace(label: label)
        }
    }

    func monitorExistingPlace(_ place: SavedPlace, mode: LocationMode) async {
        do {
            guard let location else { throw LocationSetupError.unavailable }
            try await location.monitorHere(place: place, mode: mode)
        } catch { show(error) }
    }

    func stopMonitoring(_ place: SavedPlace) async {
        do { try location?.stopMonitoring(place: place) }
        catch { show(error) }
    }

    func locationMode(for place: SavedPlace) -> LocationMode? { location?.mode(for: place) }

    func recordVisit(_ place: SavedPlace, kind: VisitKind) async {
        await change { services in
            _ = try await services.reminders.recordVisit(placeID: place.id, kind: kind, at: .now)
            await location?.deliverReminders()
        }
    }

    func addTask(title: String, placeID: UUID, recordID: UUID) async {
        await change { services in
            _ = try await services.reminders.addTask(title: title, placeID: placeID, evidenceRecordID: recordID)
        }
    }

    func complete(_ task: FollowUpTask) async {
        await change { services in
            try await services.reminders.completeTask(id: task.id)
            await location?.removeNotification(taskID: task.id)
        }
    }

    func skip(_ task: FollowUpTask, permanently: Bool) async {
        await change { services in
            if permanently { try await services.reminders.disableReminder(id: task.id) }
            else { try await services.reminders.skipReminder(id: task.id) }
            await location?.removeNotification(taskID: task.id)
        }
    }

    func correct(_ visit: VisitEvent, to place: SavedPlace?) async {
        await change { services in
            try await services.reminders.correctVisit(id: visit.id, to: place?.id)
        }
    }

    private func change(_ operation: (AppServices) async throws -> Void) async {
        latestError = nil
        do { try await operation(AppServices.open()) }
        catch { show(error) }
        await refresh()
    }

    private func show(_ error: any Error) {
        latestError = error.localizedDescription
    }
}
