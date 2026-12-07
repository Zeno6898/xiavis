import Foundation
import Testing
@testable import XiaCore

private let target = CaptureTarget(
    sourceID: "sample.zalo",
    surface: .splitPrimary,
    foregroundToken: "focused-zalo-1",
    conversation: "Báo giá",
    contact: "Linh"
)
private let crop = CaptureRegion(x: 0.15, y: 0.2, width: 0.75, height: 0.6)

private actor FixtureProducer: CaptureProducer {
    var foreground: CaptureTarget?
    var accessibility: CaptureObservation
    var ocr: CaptureObservation?
    var onAccessibility: (@Sendable () async -> Void)?
    private(set) var foregroundReads = 0
    private(set) var accessibilityReads = 0
    private(set) var ocrReads = 0

    init(foreground: CaptureTarget? = target, accessibility: CaptureObservation, ocr: CaptureObservation? = nil) {
        self.foreground = foreground
        self.accessibility = accessibility
        self.ocr = ocr
    }

    func setAccessibility(_ value: CaptureObservation) {
        accessibility = value
    }

    func setOCR(_ value: CaptureObservation) {
        ocr = value
    }

    func afterAccessibility(_ operation: @escaping @Sendable () async -> Void) {
        onAccessibility = operation
    }

    func identifyForeground(using lease: CaptureLease) -> CaptureTarget? {
        foregroundReads += 1
        return foreground
    }

    func readAccessibility(of target: CaptureTarget, using lease: CaptureLease) async -> CaptureObservation {
        accessibilityReads += 1
        await onAccessibility?()
        return accessibility
    }

    func readLocalOCR(of target: CaptureTarget, region: CaptureRegion, using lease: CaptureLease) -> CaptureObservation? {
        ocrReads += 1
        return ocr
    }
}

private actor FixtureSink {
    var allowed = true
    private(set) var drafts: [CaptureDraft] = []

    func setAllowed(_ value: Bool) {
        allowed = value
    }

    func allows(_ sourceID: String) -> Bool {
        allowed && sourceID == target.sourceID
    }

    func save(_ draft: CaptureDraft) -> IngestResult {
        drafts.append(draft)
        return .saved(UUID())
    }
}

private func observation(
    _ text: String,
    complete: Bool = true,
    missing: CaptureRegion? = nil,
    visualToken: String? = nil,
    target: CaptureTarget = target
) -> CaptureObservation {
    CaptureObservation(
        target: target,
        segments: [CaptureSegment(text: text)],
        hasCompleteAccessibilityText: complete,
        missingTextRegion: missing,
        visualChangeToken: visualToken
    )
}

private func coordinator(
    producer: FixtureProducer,
    ownership: CaptureArbiter,
    sink: FixtureSink
) -> CaptureCoordinator {
    CaptureCoordinator(
        producer: producer,
        ownership: ownership,
        allowsPages: { await sink.allows($0) },
        ingest: { await sink.save($0) },
        policy: .init(activeDelay: 0.2, idleDelay: 1, maximumIdleDelay: 3)
    )
}

@Suite
struct CaptureTests {
    @Test
    func completeAccessibilitySkipsOCRAndQuietPagesBackOff() async {
        let producer = FixtureProducer(accessibility: observation("Tôi gửi báo giá ngày mai.", missing: crop))
        let ownership = CaptureArbiter()
        let sink = FixtureSink()
        await ownership.confirmCoordination(until: .now.addingTimeInterval(60))
        let capture = coordinator(producer: producer, ownership: ownership, sink: sink)

        let first = await capture.poll()
        guard case .captured = first.status else {
            Issue.record("Expected the changed page to be persisted")
            return
        }
        #expect(first.nextDelay == 0.2)
        for delay in [1.0, 2.0, 3.0, 3.0] {
            let quiet = await capture.poll()
            guard case .unchanged = quiet.status else {
                Issue.record("Expected the quiet page to be skipped")
                return
            }
            #expect(quiet.nextDelay == delay)
        }

        let manual = await capture.rememberCurrentPage()
        guard case .captured = manual.status else {
            Issue.record("Expected the manual capture to record the current page")
            return
        }
        #expect(manual.nextDelay == 0.2)
        #expect(await producer.ocrReads == 0)
        let drafts = await sink.drafts
        #expect(drafts.count == 2)
        #expect(drafts.allSatisfy { $0.kind == .accessibility && $0.scope == .page && $0.contact == "Linh" })
    }

    @Test
    func cropKeepsOCRSeparateAndVisualChangeUpdatesOnlyOCR() async {
        let producer = FixtureProducer(
            accessibility: observation("Báo giá", complete: false, missing: crop, visualToken: "visible-1"),
            ocr: observation("Hạn cuối là ngày mai.", complete: false)
        )
        let ownership = CaptureArbiter()
        let sink = FixtureSink()
        await ownership.confirmCoordination(until: .now.addingTimeInterval(60))
        let capture = coordinator(producer: producer, ownership: ownership, sink: sink)

        _ = await capture.poll()
        _ = await capture.poll()
        #expect(await producer.ocrReads == 1)
        await producer.setAccessibility(observation("Báo giá", complete: false, missing: crop, visualToken: "visible-2"))
        await producer.setOCR(observation("Hạn cuối là thứ Sáu.", complete: false))
        _ = await capture.poll()

        let drafts = await sink.drafts
        #expect(drafts.map(\.kind) == [.accessibility, .ocr, .ocr])
        #expect(drafts.map(\.scope) == [.partialPage, .partialPage, .partialPage])
        #expect(drafts.last?.segments.first?.text == "Hạn cuối là thứ Sáu.")
        #expect(await producer.ocrReads == 2)
    }

    @Test
    func noVisualTokenStillChecksCroppedTextAtQuietCadence() async {
        let producer = FixtureProducer(
            accessibility: observation("", complete: false, missing: crop),
            ocr: observation("Hạn cuối là ngày mai.", complete: false)
        )
        let ownership = CaptureArbiter()
        let sink = FixtureSink()
        await ownership.confirmCoordination(until: .now.addingTimeInterval(60))
        let capture = coordinator(producer: producer, ownership: ownership, sink: sink)

        _ = await capture.poll()
        let quiet = await capture.poll()
        #expect(quiet.nextDelay == 1)
        #expect(await sink.drafts.count == 1)
        await producer.setOCR(observation("Hạn cuối là thứ Sáu.", complete: false))
        let changed = await capture.poll()
        #expect(changed.nextDelay == 0.2)
        #expect(await sink.drafts.count == 2)
    }

    @Test
    func unavailableCoordinationAndRevokedGrantPreventReads() async {
        let producer = FixtureProducer(accessibility: observation("sample"))
        let ownership = CaptureArbiter()
        let sink = FixtureSink()
        let capture = coordinator(producer: producer, ownership: ownership, sink: sink)

        let unverified = await capture.poll()
        guard case .blocked(.coordinationUnavailable) = unverified.status else {
            Issue.record("Expected unknown coordination to block capture")
            return
        }
        #expect(await producer.foregroundReads == 0)

        await ownership.confirmCoordination(until: .now.addingTimeInterval(60))
        await sink.setAllowed(false)
        let denied = await capture.rememberCurrentPage()
        guard case .blocked(.pageAccessDisabled) = denied.status else {
            Issue.record("Expected manual capture to enforce the app grant")
            return
        }
        #expect(await producer.foregroundReads == 1)
        #expect(await producer.accessibilityReads == 0)
        #expect(await sink.drafts.isEmpty)
    }

    @Test
    func pokiWaitsForInFlightReadThenCaptureResumesAfterCompletion() async {
        let producer = FixtureProducer(accessibility: observation("sample capture"))
        let ownership = CaptureArbiter()
        let sink = FixtureSink()
        await ownership.confirmCoordination(until: .now.addingTimeInterval(60))
        await producer.afterAccessibility {
            #expect(await ownership.beginPokiOperation() == .waitingForCapture)
            await ownership.cancelPokiRequest()
        }
        let capture = coordinator(producer: producer, ownership: ownership, sink: sink)

        let revoked = await capture.poll()
        guard case .blocked(.coordinationUnavailable) = revoked.status else {
            Issue.record("A lease revoked within the read must stay revoked")
            return
        }
        #expect(await sink.drafts.isEmpty)
        let admission = await ownership.beginPokiOperation()
        guard case let .granted(operation) = admission else {
            Issue.record("Expected Poki to take the resource after the read released it")
            return
        }
        let pokiActive = await capture.poll()
        guard case .blocked(.coordinationUnavailable) = pokiActive.status else {
            Issue.record("Expected capture to yield while Poki holds the resource")
            return
        }
        await ownership.finishPokiOperation(operation)
        await producer.afterAccessibility {}
        _ = await capture.poll()
        #expect(await sink.drafts.count == 1)
    }

    @Test
    func ocrFromUnexpectedForegroundIsDiscarded() async {
        let otherSurface = CaptureTarget(sourceID: target.sourceID, surface: .splitSecondary, foregroundToken: "other")
        let producer = FixtureProducer(
            accessibility: observation("Báo giá", complete: false, missing: crop),
            ocr: observation("private content", complete: false, target: otherSurface)
        )
        let ownership = CaptureArbiter()
        let sink = FixtureSink()
        await ownership.confirmCoordination(until: .now.addingTimeInterval(60))
        let capture = coordinator(producer: producer, ownership: ownership, sink: sink)

        let result = await capture.poll()
        guard case .blocked(.sourceUnconfirmed) = result.status else {
            Issue.record("Expected a split-surface identity mismatch to block persistence")
            return
        }
        #expect(await sink.drafts.isEmpty)
    }

    @Test
    func failedSyncRetainsTheLastAuthoritativeInstalledApps() {
        let first = Date(timeIntervalSince1970: 100)
        let second = Date(timeIntervalSince1970: 105)
        let app = InstalledApp(id: target.sourceID, name: "Zalo")
        var inventory = InstalledAppInventory()
        #expect(!inventory.isFresh(at: first, maximumAge: 60))
        inventory.recordSync([app, app], at: first)
        #expect(inventory.isFresh(at: second, maximumAge: 60))
        inventory.recordUnavailable(at: second)
        inventory.recordSync([], at: first)
        #expect(inventory.apps == [app])
        #expect(inventory.lastSyncedAt == first)
        #expect(inventory.lastAttemptAt == second)
        #expect(!inventory.isFresh(at: second, maximumAge: 60))
    }

    @Test
    func zaloFixtureFlowsFromCaptureThroughNoraQuery() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("XiaMingEr-Capture-\(UUID())", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try RecordStore(fileURL: directory.appendingPathComponent("records.json"))
        try await store.confirmSource(id: target.sourceID, name: "Zalo 样本")
        try await store.setPermissions(
            SourcePermissions(readPages: true, allowOriginals: true),
            for: target.sourceID
        )
        let start = Date(timeIntervalSince1970: 1_796_600_000)
        let first = "Tôi sẽ gửi báo giá ngày mai."
        let overlap = "Tôi sẽ gửi lúc 3 giờ chiều."
        let last = "Tôi sẽ gửi từ văn phòng."
        let producer = FixtureProducer(accessibility: CaptureObservation(
            target: target,
            capturedAt: start,
            segments: [first, overlap].map { CaptureSegment(text: $0) }
        ))
        let ownership = CaptureArbiter()
        await ownership.confirmCoordination(until: .now.addingTimeInterval(60))
        let capture = CaptureCoordinator(
            producer: producer,
            ownership: ownership,
            allowsPages: { sourceID in
                try await store.sources().contains {
                    $0.id == sourceID && $0.isInstalled != false && $0.permissions.readPages
                }
            },
            ingest: { try await store.ingest($0) }
        )
        _ = await capture.poll()
        await producer.setAccessibility(CaptureObservation(
            target: target,
            capturedAt: start.addingTimeInterval(1),
            segments: [overlap, last].map { CaptureSegment(text: $0) }
        ))
        _ = await capture.poll()

        let reopened = try RecordStore(fileURL: directory.appendingPathComponent("records.json"))
        let nora = NoraReadOnly(store: reopened)
        let search = try await nora.search(.init(
            sourceID: target.sourceID, from: start, through: start.addingTimeInterval(2),
            contact: target.contact, keyword: "ngày mai"
        ))
        #expect(search.count == 1)
        #expect(search.first?.kind == .accessibility)

        var query = NoraQuery(operation: .conversation)
        query.sourceID = target.sourceID
        query.conversation = target.conversation
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let merged = try await decoder.decode(ConversationResponse.self, from: Data(nora.response(to: query).utf8))
        #expect(merged.result?.segments.map(\.text) == [first, overlap, last])
        #expect(merged.result?.segments.allSatisfy { $0.kind == .accessibility && $0.capturedAt != nil } == true)
        try await store.setPermissions(
            SourcePermissions(readPages: true, allowOriginals: false),
            for: target.sourceID
        )
        let afterRevocation = try await decoder.decode(ConversationResponse.self, from: Data(nora.response(to: query).utf8))
        #expect(afterRevocation.result == nil)
    }
}

private struct ConversationResponse: Decodable {
    let result: ConversationOriginal?
}
