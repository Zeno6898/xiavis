import CoreLocation
import Foundation
import UserNotifications
import XiaCore

enum LocationMode: String, Codable, Equatable {
    case visits, arrivalReminder

    var label: String {
        switch self {
        case .visits: "记录到访与离开"
        case .arrivalReminder: "到达时可提醒"
        }
    }
}

enum LocationSetupError: LocalizedError {
    case unavailable, authorization, accurateLocation, alreadyLocating, regionLimit, overlappingPlace

    var errorDescription: String? {
        switch self {
        case .unavailable: "此设备当前无法使用地点监测。"
        case .authorization: "请在 iOS 设置中允许xiavis始终访问位置，然后回到这里重试。"
        case .accurateLocation: "定位精度不足。请打开精确位置，或到空旷处重试。"
        case .alreadyLocating: "正在获取当前位置。"
        case .regionLimit: "已达到系统的地点监测上限。"
        case .overlappingPlace: "这个范围与另一个已确认地点重叠。请选择其中一个地点开启自动监测。"
        }
    }
}

@MainActor
final class LocationBridge: NSObject, CLLocationManagerDelegate {
    private struct Anchor: Codable, Equatable {
        let placeID: UUID
        let latitude: Double
        let longitude: Double
        let radius: Double
        let mode: LocationMode

        var center: CLLocationCoordinate2D { .init(latitude: latitude, longitude: longitude) }
    }

    private static var instance: LocationBridge?
    private static let regionPrefix = "xia.place."

    static func open() throws -> LocationBridge {
        if let instance { return instance }
        let bridge = try LocationBridge(services: AppServices.open())
        instance = bridge
        return bridge
    }

    private let manager = CLLocationManager()
    private let notifications = UNUserNotificationCenter.current()
    private let store: ReminderStore
    private let anchorsURL: URL
    private var anchors: [Anchor]
    private var locationRequest: CheckedContinuation<CLLocation, any Error>?
    private var delivering = false
    private var needsDelivery = false
    private var started = false

    var onChange: ((String) -> Void)?
    private(set) var status = "尚未启用地点监测"

    private init(services: AppServices) throws {
        store = services.reminders
        anchorsURL = services.directory.appendingPathComponent("location-anchors.json")
        do { anchors = try JSONDecoder().decode([Anchor].self, from: Data(contentsOf: anchorsURL)) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { anchors = [] }
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
    }

    func start() async {
        if !started {
            started = true
            reconcileMonitoring()
        }
        await deliverReminders()
    }

    func mode(for place: SavedPlace) -> LocationMode? {
        anchors.first { $0.placeID == place.id }?.mode
    }

    func monitorHere(place: SavedPlace, mode: LocationMode) async throws {
        guard mode == .visits ? CLLocationManager.significantLocationChangeMonitoringAvailable()
                              : CLLocationManager.isMonitoringAvailable(for: CLCircularRegion.self) else {
            throw LocationSetupError.unavailable
        }
        guard manager.authorizationStatus == .authorizedAlways else {
            if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
            if manager.authorizationStatus == .authorizedWhenInUse { manager.requestAlwaysAuthorization() }
            throw LocationSetupError.authorization
        }
        guard manager.accuracyAuthorization == .fullAccuracy else { throw LocationSetupError.accurateLocation }
        let old = anchors.filter { $0.placeID != place.id }
        if mode == .arrivalReminder {
            guard old.filter({ $0.mode == .arrivalReminder }).count < 20 else { throw LocationSetupError.regionLimit }
            _ = try await notifications.requestAuthorization(options: [.alert, .sound])
        }
        guard locationRequest == nil else { throw LocationSetupError.alreadyLocating }
        let location = try await withCheckedThrowingContinuation { continuation in
            locationRequest = continuation
            manager.requestLocation()
        }
        let radius = min(150, manager.maximumRegionMonitoringDistance)
        guard location.horizontalAccuracy >= 0, radius >= 75, location.horizontalAccuracy <= radius / 2,
              abs(location.timestamp.timeIntervalSinceNow) <= 60 else { throw LocationSetupError.accurateLocation }
        let current = anchors.filter { $0.placeID != place.id }
        if mode == .arrivalReminder, current.filter({ $0.mode == .arrivalReminder }).count >= 20 {
            throw LocationSetupError.regionLimit
        }
        let intersects = current.contains { other in
            CLLocation(latitude: other.latitude, longitude: other.longitude).distance(from: location) <= radius + other.radius
        }
        guard !intersects else { throw LocationSetupError.overlappingPlace }
        let anchor = Anchor(placeID: place.id, latitude: location.coordinate.latitude,
                            longitude: location.coordinate.longitude, radius: radius, mode: mode)
        try save(current + [anchor])
        reconcileMonitoring()
    }

    func stopMonitoring(place: SavedPlace) throws {
        try save(anchors.filter { $0.placeID != place.id })
        reconcileMonitoring()
    }

    func deliverReminders() async {
        needsDelivery = true
        guard !delivering else { return }
        delivering = true
        defer { delivering = false }
        while needsDelivery {
            needsDelivery = false
            let queued = await store.pendingReminders()
            guard !queued.isEmpty else { return }
            let settings = await notifications.notificationSettings()
            switch settings.authorizationStatus {
            case .authorized, .provisional, .ephemeral: break
            default:
                setStatus("有提醒待送达，请允许xiavis发送通知")
                return
            }
            let pending = await notifications.pendingNotificationRequests().map(\.identifier)
            let delivered = await notifications.deliveredNotifications().map(\.request.identifier)
            let existing = Set(pending + delivered)
            for reminder in queued {
                let identifier = notificationID(reminder.taskID)
                guard await store.pendingReminders().contains(where: { $0.id == reminder.id }) else { continue }
                do {
                    if !existing.contains(identifier) {
                        let content = UNMutableNotificationContent()
                        content.title = "xiavis"
                        content.body = "到达预设地点，有一件待办。"
                        content.sound = .default
                        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
                        try await notifications.add(request)
                    }
                    if await store.pendingReminders().contains(where: { $0.id == reminder.id }) {
                        try await store.markReminderScheduled(id: reminder.id)
                    } else {
                        removeNotification(taskID: reminder.taskID)
                    }
                } catch {
                    setStatus("有提醒待重新送达")
                }
            }
        }
    }

    func removeNotification(taskID: UUID) {
        let identifiers = [notificationID(taskID)]
        notifications.removePendingNotificationRequests(withIdentifiers: identifiers)
        notifications.removeDeliveredNotifications(withIdentifiers: identifiers)
    }

    private func notificationID(_ taskID: UUID) -> String { "xia.follow-up.\(taskID.uuidString)" }

    private func save(_ anchors: [Anchor]) throws {
        let data = try JSONEncoder().encode(anchors)
        try data.write(to: anchorsURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        self.anchors = anchors
    }

    private func reconcileMonitoring() {
        let expected = manager.authorizationStatus == .authorizedAlways
            ? anchors.filter { $0.mode == .arrivalReminder } : []
        let byID = Dictionary(uniqueKeysWithValues: expected.map { (Self.regionPrefix + $0.placeID.uuidString, $0) })
        var installed = Set<String>()
        for region in manager.monitoredRegions where region.identifier.hasPrefix(Self.regionPrefix) {
            if let known = byID[region.identifier], let circle = region as? CLCircularRegion,
               circle.center.latitude == known.latitude, circle.center.longitude == known.longitude,
               circle.radius == known.radius {
                installed.insert(region.identifier)
            } else { manager.stopMonitoring(for: region) }
        }
        for (id, anchor) in byID where !installed.contains(id) {
            let region = CLCircularRegion(center: anchor.center, radius: anchor.radius, identifier: id)
            region.notifyOnEntry = true
            region.notifyOnExit = true
            manager.startMonitoring(for: region)
        }
        if manager.authorizationStatus == .authorizedAlways && anchors.contains(where: { $0.mode == .visits }) {
            manager.startMonitoringVisits()
        } else { manager.stopMonitoringVisits() }
        if anchors.isEmpty { setStatus("尚未启用地点监测") }
        else if manager.authorizationStatus != .authorizedAlways { setStatus("等待始终允许位置权限") }
        else { setStatus("已配置 \(anchors.count) 个地点") }
    }

    private func setStatus(_ message: String) {
        status = message
        onChange?(message)
    }

    private func record(placeID: UUID, kind: VisitKind, at: Date, triggerReminders: Bool) {
        Task {
            do {
                _ = try await store.recordVisit(placeID: placeID, kind: kind, at: at, triggerReminders: triggerReminders)
                await deliverReminders()
                onChange?(status)
            } catch { setStatus("这次地点事件未能保存") }
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) { reconcileMonitoring() }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let request = locationRequest else { return }
        locationRequest = nil
        if let location = locations.last { request.resume(returning: location) }
        else { request.resume(throwing: LocationSetupError.accurateLocation) }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {
        locationRequest?.resume(throwing: error)
        locationRequest = nil
    }

    func locationManager(_ manager: CLLocationManager, monitoringDidFailFor region: CLRegion?, withError error: any Error) {
        setStatus("系统未能开始区域监测")
    }

    func locationManager(_ manager: CLLocationManager, didEnterRegion region: CLRegion) {
        handle(region, kind: .arrival)
    }

    func locationManager(_ manager: CLLocationManager, didExitRegion region: CLRegion) {
        handle(region, kind: .departure)
    }

    private func handle(_ region: CLRegion, kind: VisitKind) {
        guard manager.authorizationStatus == .authorizedAlways,
              region.identifier.hasPrefix(Self.regionPrefix),
              let id = UUID(uuidString: String(region.identifier.dropFirst(Self.regionPrefix.count))),
              anchors.contains(where: { $0.placeID == id && $0.mode == .arrivalReminder }) else { return }
        record(placeID: id, kind: kind, at: .now, triggerReminders: true)
    }

    func locationManager(_ manager: CLLocationManager, didVisit visit: CLVisit) {
        guard manager.authorizationStatus == .authorizedAlways, visit.horizontalAccuracy >= 0 else { return }
        let point = CLLocation(latitude: visit.coordinate.latitude, longitude: visit.coordinate.longitude)
        let matching = anchors.filter { anchor in
            anchor.mode == .visits &&
            CLLocation(latitude: anchor.latitude, longitude: anchor.longitude).distance(from: point) + visit.horizontalAccuracy <= anchor.radius
        }
        guard matching.count == 1, let anchor = matching.first else { return }
        if visit.arrivalDate != .distantPast {
            record(placeID: anchor.placeID, kind: .arrival, at: visit.arrivalDate, triggerReminders: false)
        }
        if visit.departureDate != .distantFuture {
            record(placeID: anchor.placeID, kind: .departure, at: visit.departureDate, triggerReminders: false)
        }
    }
}
