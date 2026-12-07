import Foundation
import XCTest
@testable import XiaCore

@MainActor
final class ReminderTests: XCTestCase {
    func testArrivalOutboxAndCompletionSurviveRestart() async throws {
        let url = fixtureURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let store = try ReminderStore(url: url)
        let office = try await store.addPlace(label: "办公室")
        let evidence = UUID()
        let task = try await store.addTask(title: "发报价", placeID: office.id, evidenceRecordID: evidence, at: time(0))

        let first = try await store.recordVisit(placeID: office.id, kind: .arrival, at: time(10))
        let duplicate = try await store.recordVisit(placeID: office.id, kind: .arrival, at: time(11))
        XCTAssertTrue(first.recorded)
        XCTAssertEqual(first.reminders.map(\.taskID), [task.id])
        XCTAssertEqual(first.reminders.map(\.placeLabel), ["办公室"])
        XCTAssertFalse(duplicate.recorded)
        XCTAssertTrue(duplicate.reminders.isEmpty)

        let restarted = try ReminderStore(url: url)
        let outbox = await restarted.pendingReminders()
        XCTAssertEqual(outbox, first.reminders)
        try await restarted.markReminderScheduled(id: task.id)
        try await restarted.recordVisit(placeID: office.id, kind: .departure, at: time(20))
        let returnVisit = try await restarted.recordVisit(placeID: office.id, kind: .arrival, at: time(30))
        XCTAssertTrue(returnVisit.reminders.isEmpty)

        let sentRecord = UUID()
        try await restarted.completeTask(id: task.id, evidenceRecordID: sentRecord, at: time(40))
        try await restarted.completeTask(id: task.id, at: time(50))
        let check = try ReminderStore(url: url)
        let saved = await check.snapshot()
        let finalOutbox = await check.pendingReminders()
        XCTAssertEqual(saved.visits.map(\.kind), [.arrival, .departure, .arrival])
        XCTAssertEqual(saved.tasks.first?.evidenceRecordID, evidence)
        XCTAssertEqual(saved.tasks.first?.completion, TaskCompletion(at: time(40), evidenceRecordID: sentRecord))
        XCTAssertTrue(finalOutbox.isEmpty)
    }

    func testCorrectionDiscardsAnUndeliveredReminderAndAllowsCorrectArrival() async throws {
        let url = fixtureURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let store = try ReminderStore(url: url)
        let office = try await store.addPlace(label: "办公室")
        let site = try await store.addPlace(label: "工地")
        let task = try await store.addTask(title: "发报价", placeID: office.id, evidenceRecordID: UUID(), at: time(0))
        let wrongVisit = try await store.recordVisit(placeID: office.id, kind: .arrival, at: time(5))

        try await store.correctVisit(id: wrongVisit.visit.id, to: site.id)
        let corrected = await store.snapshot()
        let outbox = await store.pendingReminders()
        XCTAssertEqual(corrected.visits.first?.placeID, site.id)
        XCTAssertEqual(corrected.tasks.first?.reminderStatus, .waiting)
        XCTAssertTrue(outbox.isEmpty)

        let trueVisit = try await store.recordVisit(placeID: office.id, kind: .arrival, at: time(10))
        XCTAssertEqual(trueVisit.reminders.map(\.taskID), [task.id])
    }

    func testDiscardedVisitDoesNotReissueAnAlreadyScheduledReminder() async throws {
        let url = fixtureURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let store = try ReminderStore(url: url)
        let office = try await store.addPlace(label: "办公室")
        let evidence = UUID()
        let scheduled = try await store.addTask(title: "发报价", placeID: office.id, evidenceRecordID: evidence, at: time(0))
        let queued = try await store.addTask(title: "回电", placeID: office.id, evidenceRecordID: evidence, at: time(0))
        let wrongVisit = try await store.recordVisit(placeID: office.id, kind: .arrival, at: time(5))
        try await store.markReminderScheduled(id: scheduled.id)

        try await store.correctVisit(id: wrongVisit.visit.id, to: nil)
        let corrected = await store.snapshot()
        XCTAssertTrue(corrected.visits.isEmpty)
        XCTAssertEqual(corrected.tasks.map(\.reminderStatus), [.scheduled, .waiting])
        XCTAssertTrue(corrected.tasks.allSatisfy { $0.reminderVisitID == nil })

        let trueVisit = try await store.recordVisit(placeID: office.id, kind: .arrival, at: time(10))
        XCTAssertEqual(trueVisit.reminders.map(\.taskID), [queued.id])
    }

    func testSkipAndDisableKeepTasksOpenAndPreventDelivery() async throws {
        let url = fixtureURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let store = try ReminderStore(url: url)
        let office = try await store.addPlace(label: "办公室")
        let evidence = UUID()
        let skipped = try await store.addTask(title: "发报价", placeID: office.id, evidenceRecordID: evidence, at: time(0))
        let disabled = try await store.addTask(title: "回电", placeID: office.id, evidenceRecordID: evidence, at: time(0))
        try await store.disableReminder(id: disabled.id)

        let arrival = try await store.recordVisit(placeID: office.id, kind: .arrival, at: time(10))
        XCTAssertEqual(arrival.reminders.map(\.taskID), [skipped.id])
        try await store.skipReminder(id: skipped.id)
        try await store.recordVisit(placeID: office.id, kind: .departure, at: time(20))
        let second = try await store.recordVisit(placeID: office.id, kind: .arrival, at: time(30))
        let snapshot = await store.snapshot()
        let outbox = await store.pendingReminders()
        XCTAssertTrue(second.reminders.isEmpty)
        XCTAssertTrue(outbox.isEmpty)
        XCTAssertEqual(snapshot.tasks.map(\.reminderStatus), [.skipped, .disabled])
        XCTAssertTrue(snapshot.tasks.allSatisfy { $0.completion == nil })
    }

    func testStaleArrivalCannotTriggerReminder() async throws {
        let url = fixtureURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let store = try ReminderStore(url: url)
        let office = try await store.addPlace(label: "办公室")
        try await store.addTask(title: "发报价", placeID: office.id, evidenceRecordID: UUID(), at: time(10))
        try await store.recordVisit(placeID: office.id, kind: .departure, at: time(30))
        let late = try await store.recordVisit(placeID: office.id, kind: .arrival, at: time(20))
        XCTAssertTrue(late.recorded)
        XCTAssertTrue(late.reminders.isEmpty)

        let arrival = try await store.recordVisit(placeID: office.id, kind: .arrival, at: time(40))
        XCTAssertEqual(arrival.reminders.count, 1)
        let snapshot = await store.snapshot()
        XCTAssertEqual(snapshot.visits.map(\.at), [time(20), time(30), time(40)])
    }

    func testHistoryRecordsArrivalWithoutSuppressingLiveTrigger() async throws {
        let url = fixtureURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let store = try ReminderStore(url: url)
        let office = try await store.addPlace(label: "办公室")
        try await store.addTask(title: "发报价", placeID: office.id, evidenceRecordID: UUID(), at: time(0))
        let historical = try await store.recordVisit(
            placeID: office.id, kind: .arrival, at: time(10), triggerReminders: false
        )
        XCTAssertTrue(historical.visit.isHistorical)
        XCTAssertTrue(historical.reminders.isEmpty)

        let confirmed = try await store.recordVisit(placeID: office.id, kind: .arrival, at: time(20))
        XCTAssertFalse(confirmed.visit.isHistorical)
        XCTAssertEqual(confirmed.reminders.count, 1)
    }

    private func fixtureURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("xia-reminder-tests-\(UUID().uuidString)")
            .appendingPathComponent("reminders.json")
    }

    private func time(_ offset: TimeInterval) -> Date {
        Date(timeIntervalSince1970: 1_800_000_000 + offset)
    }
}
