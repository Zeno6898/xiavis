import CoreLocation
import Foundation
import Observation
import UserNotifications

enum XiaTodayPlaceMode: String, Codable, Sendable {
    case visits, arrivals

    var label: String {
        switch self {
        case .visits: "记录到访和离开"
        case .arrivals: "到达时可以提醒"
        }
    }
}

@MainActor
@Observable
final class XiaTodayLifecycle: NSObject, CLLocationManagerDelegate {
    static let shared = XiaTodayLifecycle()
    nonisolated static let travelPlanNotificationKey = "xiavis.travelPlanID"
    private static let regionPrefix = "xia.today.place."
    private static let noticePrefix = "xia.today.reminder."
    private static let travelNoticePrefix = "xia.travel.arrival."

    private struct Anchor: Codable {
        let placeID: UUID
        let latitude: Double
        let longitude: Double
        let radius: Double
        let mode: XiaTodayPlaceMode

        var center: CLLocationCoordinate2D { .init(latitude: latitude, longitude: longitude) }
        var location: CLLocation { .init(latitude: latitude, longitude: longitude) }
    }

    enum SetupError: LocalizedError {
        case authorization, unavailable, accuracy, timeout, busy, overlap, limit

        var errorDescription: String? {
            switch self {
            case .authorization: "请在系统设置中允许xiavis始终使用位置，然后重试。"
            case .unavailable: "此设备当前无法使用地点监测。"
            case .accuracy: "请启用精确位置，或到定位更开阔的地方重试。"
            case .timeout: "获取当前位置超时。"
            case .busy: "正在获取当前位置。"
            case .overlap: "当前位置与一个已配置地点重叠。"
            case .limit: "已达到系统的地点监测上限。"
            }
        }
    }

    @ObservationIgnored private let manager = CLLocationManager()
    @ObservationIgnored private let notifications = UNUserNotificationCenter.current()
    @ObservationIgnored private let store = XiaTodayStore.shared
    @ObservationIgnored private var authorizationRequest: CheckedContinuation<CLAuthorizationStatus, Never>?
    @ObservationIgnored private var authorizationInitial: CLAuthorizationStatus?
    @ObservationIgnored private var authorizationTimeout: Task<Void, Never>?
    @ObservationIgnored private var configuringAnchor = false
    @ObservationIgnored private var locationRequest: CheckedContinuation<CLLocation, any Error>?
    @ObservationIgnored private var locationTimeout: Task<Void, Never>?
    @ObservationIgnored private var refreshing = false
    @ObservationIgnored private var refreshAgain = false
    @ObservationIgnored private var started = false
    private var anchors: [Anchor]?
    private(set) var locationError: String?
    private(set) var reminderError: String?

    private var anchorsURL: URL { XiaTodayStore.directory.appending(path: "location-anchors.json") }

    func start() {
        if !started {
            started = true
            manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
            manager.delegate = self
        }
        store.reloadIfNeeded()
        reconcileLocation()
        refreshReminders()
        XiaInvitationRefresh.shared.schedule()
    }

    func mode(for placeID: UUID) -> XiaTodayPlaceMode? {
        anchors?.first(where: { $0.placeID == placeID })?.mode
    }

    func configureHere(_ placeID: UUID, mode: XiaTodayPlaceMode) async throws {
        start()
        let available = mode == .visits ? CLLocationManager.significantLocationChangeMonitoringAvailable()
            : CLLocationManager.isMonitoringAvailable(for: CLCircularRegion.self)
        guard available else { throw SetupError.unavailable }
        guard !configuringAnchor else { throw SetupError.busy }
        configuringAnchor = true
        defer { configuringAnchor = false }
        var authorization = manager.authorizationStatus
        if authorization == .notDetermined {
            authorization = await waitForAuthorization(from: authorization) {
                manager.requestWhenInUseAuthorization()
            }
        }
        if authorization == .authorizedWhenInUse {
            authorization = await waitForAuthorization(from: authorization) {
                manager.requestAlwaysAuthorization()
            }
        }
        guard authorization == .authorizedAlways else { throw SetupError.authorization }
        guard manager.accuracyAuthorization == .fullAccuracy else { throw SetupError.accuracy }

        let location = try await withCheckedThrowingContinuation { continuation in
            locationRequest = continuation
            locationTimeout = Task { [weak self] in
                try? await Task.sleep(for: .seconds(15))
                guard !Task.isCancelled else { return }
                self?.finishLocating(.failure(SetupError.timeout))
            }
            manager.requestLocation()
        }
        let radius = mode == .arrivals ? min(150, manager.maximumRegionMonitoringDistance) : 150
        guard radius >= 75, location.horizontalAccuracy >= 0, location.horizontalAccuracy <= radius / 2,
              abs(location.timestamp.timeIntervalSinceNow) < 60 else { throw SetupError.accuracy }
        var next = try loadAnchors().filter { $0.placeID != placeID }
        if mode == .arrivals, next.filter({ $0.mode == .arrivals }).count >= 20 { throw SetupError.limit }
        guard !next.contains(where: { $0.location.distance(from: location) < radius + $0.radius }) else {
            throw SetupError.overlap
        }
        next.append(Anchor(placeID: placeID, latitude: location.coordinate.latitude,
                           longitude: location.coordinate.longitude, radius: radius, mode: mode))
        try saveAnchors(next)
        reconcileLocation()
        if mode == .arrivals { reportTravelArrival(placeID: placeID) }
    }

    private func waitForAuthorization(from initial: CLAuthorizationStatus, request: () -> Void) async -> CLAuthorizationStatus {
        await withCheckedContinuation { continuation in
            authorizationRequest = continuation
            authorizationInitial = initial
            authorizationTimeout = Task { [weak self] in
                try? await Task.sleep(for: .seconds(30))
                guard !Task.isCancelled, let self else { return }
                self.finishAuthorization(self.manager.authorizationStatus)
            }
            request()
        }
    }

    private func finishAuthorization(_ status: CLAuthorizationStatus) {
        let request = authorizationRequest
        authorizationRequest = nil
        authorizationInitial = nil
        authorizationTimeout?.cancel()
        authorizationTimeout = nil
        request?.resume(returning: status)
    }

    func stopMonitoring(_ placeID: UUID) throws {
        try saveAnchors(loadAnchors().filter { $0.placeID != placeID })
        reconcileLocation()
    }

    func requestReminderAuthorization() async {
        do {
            let granted = try await notifications.requestAuthorization(options: [.alert, .sound])
            reminderError = granted ? nil : "请在系统设置中允许xiavis通知。"
            if granted { refreshReminders() }
        } catch { reminderError = error.localizedDescription }
    }

    func refreshReminders() {
        refreshAgain = true
        guard !refreshing else { return }
        refreshing = true
        Task {
            defer { refreshing = false }
            while refreshAgain {
                refreshAgain = false
                await reconcileReminders()
            }
        }
    }

    func cancelReminder(id: UUID) {
        let ids = [Self.noticePrefix + id.uuidString]
        notifications.removePendingNotificationRequests(withIdentifiers: ids)
        notifications.removeDeliveredNotifications(withIdentifiers: ids)
    }

    private func reconcileReminders() async {
        do {
            try store.finishElapsedTimers(at: .now)
            guard !store.pendingReminders(at: .now).isEmpty else { return }
            let settings = await notifications.notificationSettings()
            guard [.authorized, .provisional, .ephemeral].contains(settings.authorizationStatus) else {
                reminderError = "允许系统通知后，xiavis才能送达提醒。"
                return
            }

            let pending = await notifications.pendingNotificationRequests()
            let delivered = Set(await notifications.deliveredNotifications().map(\.request.identifier))
            for request in store.pendingReminders(at: .now) {
                let id = Self.noticePrefix + request.itemID.uuidString
                let existing = pending.first { $0.identifier == id }
                let nextTrigger = (existing?.trigger as? UNTimeIntervalNotificationTrigger)?.nextTriggerDate()
                if delivered.contains(id) {
                    try store.acceptReminder(request, delivered: true)
                    continue
                }
                if existing == nil || (request.at == nil && nextTrigger.map {
                    $0.timeIntervalSinceNow > 2
                } == true) {
                    let content = UNMutableNotificationContent()
                    content.title = "xiavis"
                    content.body = request.at == nil ? "到达了预设地点，有一件待办。" : "一件待办到了提醒时间。"
                    content.sound = .default
                    let trigger = request.at.map {
                        UNTimeIntervalNotificationTrigger(timeInterval: max(1, $0.timeIntervalSinceNow), repeats: false)
                    }
                    try await notifications.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
                }
                let current = store.pendingReminders(at: .now)
                if current.contains(request) { try store.acceptReminder(request) }
                else if request.at == nil {
                    cancelReminder(id: request.itemID)
                    refreshAgain = true
                } else if !current.contains(where: { $0.itemID == request.itemID }) {
                    if let item = store.items.first(where: { $0.id == request.itemID }),
                       item.isCompleted || !item.reminderEnabled { cancelReminder(id: request.itemID) }
                    else { try store.acceptReminder(request) }
                } else { refreshAgain = true }
            }
            reminderError = nil
        } catch { reminderError = error.localizedDescription }
    }

    private func loadAnchors() throws -> [Anchor] {
        if let anchors { return anchors }
        do { anchors = try JSONDecoder().decode([Anchor].self, from: Data(contentsOf: anchorsURL)) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { anchors = [] }
        return anchors ?? []
    }

    private func saveAnchors(_ next: [Anchor]) throws {
        var folder = XiaTodayStore.directory
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        try JSONEncoder().encode(next).write(to: anchorsURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        anchors = next
    }

    private func reconcileLocation() {
        do {
            let saved = try loadAnchors()
            let active = manager.authorizationStatus == .authorizedAlways && manager.accuracyAuthorization == .fullAccuracy
            let circles = active ? saved.filter { $0.mode == .arrivals } : []
            let expected = Dictionary(uniqueKeysWithValues: circles.map { (Self.regionPrefix + $0.placeID.uuidString, $0) })
            var installed = Set<String>()
            for region in manager.monitoredRegions where region.identifier.hasPrefix(Self.regionPrefix) {
                if let anchor = expected[region.identifier], let circle = region as? CLCircularRegion,
                   circle.radius == anchor.radius, circle.center.latitude == anchor.latitude,
                   circle.center.longitude == anchor.longitude {
                    installed.insert(region.identifier)
                } else { manager.stopMonitoring(for: region) }
            }
            for (id, anchor) in expected where !installed.contains(id) {
                let region = CLCircularRegion(center: anchor.center, radius: anchor.radius, identifier: id)
                region.notifyOnEntry = true
                region.notifyOnExit = true
                manager.startMonitoring(for: region)
            }
            if active, saved.contains(where: { $0.mode == .visits }) { manager.startMonitoringVisits() }
            else { manager.stopMonitoringVisits() }
            locationError = !saved.isEmpty && !active ? "地点监测需要始终允许和精确位置。" : nil
        } catch { locationError = error.localizedDescription }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        reconcileLocation()
        if let initial = authorizationInitial, manager.authorizationStatus != initial {
            finishAuthorization(manager.authorizationStatus)
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        finishLocating(locations.last.map { .success($0) } ?? .failure(SetupError.accuracy))
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {
        finishLocating(.failure(error))
    }

    func locationManager(_ manager: CLLocationManager, monitoringDidFailFor region: CLRegion?, withError error: any Error) {
        locationError = error.localizedDescription
    }

    func locationManager(_ manager: CLLocationManager, didEnterRegion region: CLRegion) {
        if let id = regionPlaceID(region) { reportTravelArrival(placeID: id) }
        handleRegion(region, kind: .arrival)
    }

    func locationManager(_ manager: CLLocationManager, didDetermineState state: CLRegionState, for region: CLRegion) {
        if state == .inside, let id = regionPlaceID(region) { reportTravelArrival(placeID: id) }
    }

    func locationManager(_ manager: CLLocationManager, didExitRegion region: CLRegion) {
        handleRegion(region, kind: .departure)
    }

    func locationManager(_ manager: CLLocationManager, didVisit visit: CLVisit) {
        guard manager.authorizationStatus == .authorizedAlways, manager.accuracyAuthorization == .fullAccuracy,
              visit.horizontalAccuracy >= 0,
              let anchor = anchors?.filter({ $0.mode == .visits })
                .first(where: { $0.location.distance(from: CLLocation(latitude: visit.coordinate.latitude,
                    longitude: visit.coordinate.longitude)) + visit.horizontalAccuracy <= $0.radius }) else { return }
        do {
            if visit.arrivalDate != .distantPast {
                try store.recordVisit(placeID: anchor.placeID, kind: .arrival, at: visit.arrivalDate, historical: true)
            }
            if visit.departureDate != .distantFuture {
                try store.recordVisit(placeID: anchor.placeID, kind: .departure, at: visit.departureDate, historical: true)
            }
        } catch { locationError = error.localizedDescription }
    }

    func checkTravelAtConfiguredPlace(_ id: UUID) {
        start()
        guard let region = manager.monitoredRegions.first(where: { regionPlaceID($0) == id }) else { return }
        manager.requestState(for: region)
    }

    func removeTravelNotifications(_ planID: UUID) {
        let ids = [XiaTravelPlan.Phase.boarding, .destination].map {
            Self.travelNoticePrefix + planID.uuidString + "." + $0.rawValue
        }
        notifications.removePendingNotificationRequests(withIdentifiers: ids)
        notifications.removeDeliveredNotifications(withIdentifiers: ids)
    }

    private func reportTravelArrival(placeID: UUID) {
        do {
            let arrivals = try XiaTravelStore.shared.recordArrival(placeID: placeID, observedAt: .now)
            guard !arrivals.isEmpty else { return }
            Task {
                do {
                    let settings = await notifications.notificationSettings()
                    guard [.authorized, .provisional, .ephemeral].contains(settings.authorizationStatus) else { return }
                    for (id, phase) in arrivals {
                        guard XiaTravelStore.shared.plans.contains(where: { $0.id == id && $0.ticket.sourceAllowed }) else { continue }
                        let content = UNMutableNotificationContent()
                        content.title = phase.notificationTitle
                        content.body = phase.notificationBody(at: .now)
                        content.userInfo = [Self.travelPlanNotificationKey: id.uuidString]
                        content.sound = .default
                        let identifier = Self.travelNoticePrefix + id.uuidString + "." + phase.rawValue
                        try await notifications.add(UNNotificationRequest(identifier: identifier, content: content, trigger: nil))
                        if !XiaTravelStore.shared.plans.contains(where: { $0.id == id && $0.ticket.sourceAllowed }) {
                            removeTravelNotifications(id)
                        }
                    }
                } catch { locationError = error.localizedDescription }
            }
        } catch { locationError = error.localizedDescription }
    }

    private func regionPlaceID(_ region: CLRegion) -> UUID? {
        guard manager.authorizationStatus == .authorizedAlways, manager.accuracyAuthorization == .fullAccuracy,
              region.identifier.hasPrefix(Self.regionPrefix),
              let id = UUID(uuidString: String(region.identifier.dropFirst(Self.regionPrefix.count))),
              mode(for: id) == .arrivals else { return nil }
        return id
    }

    private func handleRegion(_ region: CLRegion, kind: XiaTodayVisitKind) {
        guard let id = regionPlaceID(region) else { return }
        do {
            try store.recordVisit(placeID: id, kind: kind)
            refreshReminders()
        } catch { locationError = error.localizedDescription }
    }

    private func finishLocating(_ result: Result<CLLocation, any Error>) {
        let request = locationRequest
        locationRequest = nil
        locationTimeout?.cancel()
        locationTimeout = nil
        request?.resume(with: result)
    }
}
