import Foundation
import UIKit

/// The database only signals successful inserts. Coalesce them without polling, and recheck
/// the same access revision and deletion generation after parsing on the utility queue.
@MainActor
final class XiaTripRefresh {
    static let shared = XiaTripRefresh()
    private var worker: Task<Void, Never>?
    private var pending = Set<Int64>()
    private var backfill = false
    private var lastScan: Date?

    func resume() {
        XiaTravelStore.shared.reloadIfNeeded()
        guard worker == nil else { return }
        if lastScan == nil || Date.now.timeIntervalSince(lastScan ?? .distantPast) > 30 * 60 {
            schedule()
        }
    }

    func rematchPlaces() {
        let travel = XiaTravelStore.shared
        do {
            if try travel.importTickets([], places: XiaTodayStore.shared.places, now: .now) {
                for plan in travel.plans where plan.automatic && plan.ticket.sourceAllowed {
                    for id in plan.pendingPlaceIDs(at: .now) where XiaTodayLifecycle.shared.mode(for: id) == .arrivals {
                        XiaTodayLifecycle.shared.checkTravelAtConfiguredPlace(id)
                    }
                }
            }
        } catch {
            AppLog.shared.add("today", "Could not update saved trip places.")
        }
    }

    func schedule(id: Int64? = nil) {
        if let id { pending.insert(id) } else { backfill = true }
        guard worker == nil else { return }
        worker = Task {
            defer { worker = nil }
            while backfill || !pending.isEmpty {
                try? await Task.sleep(for: .milliseconds(400))
                guard !Task.isCancelled else { return }
                let batch = Array(pending.prefix(100))
                let full = batch.isEmpty
                if full { backfill = false } else { pending.subtract(batch) }
                guard await refresh(ids: full ? nil : batch) else {
                    // Locked or interrupted. Recover on the next foreground activation.
                    lastScan = nil
                    // A new permission change or insert may have arrived during the old parse.
                    if UIApplication.shared.isProtectedDataAvailable && (backfill || !pending.isEmpty) { continue }
                    return
                }
                if full { lastScan = .now }
            }
        }
    }

    private func refresh(ids: [Int64]?) async -> Bool {
        guard UIApplication.shared.isProtectedDataAvailable, let revision = HistoryCapture.summaryAccessRevision else { return false }
        let history = HistoryStore.shared
        let generation = await history.summaryGeneration()
        let since = Date.now.addingTimeInterval(-30 * 86_400)
        let capture = HistoryCapture.shared
        var screens = Set<String>()
        if capture.enabled {
            if capture.listMode == .include {
                screens = capture.selectedScreenIDs
            } else {
                let observed = await history.recentSourceIDs(since: since)
                screens = observed.filter { capture.keeps($0) }
            }
        }
        let rows = await history.travelTicketEntries(since: since, notificationApps: XiaHistoryPolicy.allowedApps(.notification),
                                                      screenApps: screens, ids: ids)
        let parsed = await Task.detached(priority: .utility) {
            rows.compactMap(XiaTicketObservation.read)
        }.value
        let current = await history.summaryGeneration()
        guard generation == current, revision == HistoryCapture.summaryAccessRevision,
              UIApplication.shared.isProtectedDataAvailable else { return false }
        do {
            let travel = XiaTravelStore.shared
            let today = XiaTodayStore.shared
            today.reloadIfNeeded()
            travel.reloadIfNeeded()
            let previous = travel.plans
            if try travel.importTickets(parsed.filter { $0.ticket.sourceAllowed }, places: today.places, now: .now) {
                let lifecycle = XiaTodayLifecycle.shared
                var places = Set<UUID>()
                for plan in travel.plans where plan.ticket.sourceAllowed && !previous.contains(plan) {
                    if plan.cancelledAt != nil { lifecycle.removeTravelNotifications(plan.id) }
                    for id in plan.pendingPlaceIDs(at: .now) where lifecycle.mode(for: id) == .arrivals {
                        places.insert(id)
                    }
                }
                for id in places { lifecycle.checkTravelAtConfiguredPlace(id) }
            }
            return true
        } catch {
            AppLog.shared.add("today", "Could not save local trip changes.")
            return false
        }
    }
}
