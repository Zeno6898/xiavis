import Foundation
import UIKit

@MainActor
final class XiaInvitationRefresh {
    static let shared = XiaInvitationRefresh()

    private var update: Task<Void, Never>?
    private var needsRefresh = false

    func schedule() {
        needsRefresh = true
        guard update == nil else { return }
        update = Task {
            while needsRefresh && !Task.isCancelled {
                needsRefresh = false
                try? await Task.sleep(for: .seconds(1))
                await refresh()
            }
            update = nil
        }
    }

    private func refresh() async {
        guard !Task.isCancelled, UIApplication.shared.isProtectedDataAvailable else { return }
        let now = Date.now
        let capture = HistoryCapture.shared
        let screenApps = capture.enabled ? Set(XiaInvitation.chatApps.filter { capture.keeps($0) }) : []
        let notificationApps = XiaInvitation.chatApps.intersection(XiaHistoryPolicy.allowedApps(.notification))
        let history = HistoryStore.shared
        let generation = await history.summaryGeneration()
        if await XiaNotificationInbox.shared.drain() > 0 { capture.notificationHistoryChanged() }
        let entries = await history.invitationEntries(
            since: now.addingTimeInterval(-14 * 86_400), notificationApps: notificationApps, screenApps: screenApps
        )
        // Regex parsing of many long bilingual pages must not block touch or scrolling.
        let parsed = await Task.detached(priority: .utility) {
            entries.reversed().flatMap { XiaInvitation.read($0, now: now) }
        }.value
        guard !Task.isCancelled, UIApplication.shared.isProtectedDataAvailable else { return }
        let store = XiaTodayStore.shared
        let existing = store.invitations
        var removed: Set<String> = []
        for invitation in existing where invitation.expiresAt > now {
            if !(await Self.sourceStillExists(invitation.evidence)) { removed.insert(invitation.id) }
        }
        let currentGeneration = await history.summaryGeneration()
        guard !Task.isCancelled, UIApplication.shared.isProtectedDataAvailable, currentGeneration == generation else { return }
        let found = parsed.filter { Self.sourceAllowed($0.evidence) }
        do {
            if try store.importInvitations(found, removing: removed, at: .now) {
                XiaTodayLifecycle.shared.refreshReminders()
            }
        } catch {
            AppLog.shared.add("today", "Invitation refresh did not save: \(error.localizedDescription)")
        }
    }

    static func confirm(_ invitation: XiaInvitation, title: String, dueAt: Date?, placeID: UUID? = nil,
                        details: XiaTodayDetails? = nil) async throws {
        guard await sourceStillExists(invitation.evidence),
              XiaTodayStore.shared.invitations.contains(invitation) else { throw XiaTodayError.missingInvitation }
        guard dueAt.map({ $0 > .now }) ?? true else { throw XiaTodayError.missingInvitation }
        try XiaTodayStore.shared.confirmInvitation(id: invitation.id, title: title, dueAt: dueAt, placeID: placeID, details: details)
    }

    static func sourceAllowed(_ evidence: XiaTodayEvidence, forExternalRead: Bool = false) -> Bool {
        guard collectionAllowed(evidence) else { return false }
        let app = evidence.record.app
        guard XiaInvitation.chatApps.contains(app.lowercased()) else { return false }
        return !forExternalRead || (XiaHistoryMCP.summaryRevision() != nil && XiaHistoryPolicy.allows(.summary, app: app))
    }

    static func collectionAllowed(_ evidence: XiaTodayEvidence) -> Bool {
        UIApplication.shared.isProtectedDataAvailable && sourceEnabled(evidence)
    }

    // Generic reminder banners never contain captured text. Their authorization must
    // survive a locked arrival, without granting access to the underlying history.
    static func sourceEnabled(_ evidence: XiaTodayEvidence) -> Bool {
        switch evidence {
        case .history(_, let source, _):
            return HistoryCapture.shared.enabled && HistoryCapture.shared.keeps(source)
        case .notification(_, let source, _):
            return XiaHistoryPolicy.allows(.notification, app: source)
        }
    }

    static func sourceStillExists(_ evidence: XiaTodayEvidence) async -> Bool {
        guard sourceAllowed(evidence) else { return false }
        let expected = evidence.record
        guard let source = await HistoryStore.shared.xiaEvidence(id: expected.id),
              source.app == expected.app, source.at == expected.at, source.source == expected.kind else { return false }
        return sourceAllowed(evidence)
    }
}
