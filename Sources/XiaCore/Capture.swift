import Foundation

public enum CaptureSurface: String, Codable, Sendable {
    case inner
    case outer
    case splitPrimary
    case splitSecondary
    case unspecified
}

public struct CaptureTarget: Equatable, Sendable {
    public let sourceID: String
    public let surface: CaptureSurface
    public let foregroundToken: String
    public let conversation: String?
    public let contact: String?

    public init(
        sourceID: String,
        surface: CaptureSurface,
        foregroundToken: String,
        conversation: String? = nil,
        contact: String? = nil
    ) {
        self.sourceID = sourceID
        self.surface = surface
        self.foregroundToken = foregroundToken
        self.conversation = conversation
        self.contact = contact
    }

    fileprivate var isIdentified: Bool {
        !sourceID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !foregroundToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

public struct CaptureRegion: Equatable, Sendable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var isValidCrop: Bool {
        [x, y, width, height].allSatisfy(\.isFinite)
            && x >= 0 && y >= 0 && width > 0 && height > 0
            && x + width <= 1 && y + height <= 1
            && (width < 1 || height < 1)
    }
}

public struct CaptureObservation: Sendable {
    public let target: CaptureTarget
    public let capturedAt: Date
    public let title: String?
    public let segments: [CaptureSegment]
    public let hasCompleteAccessibilityText: Bool
    public let missingTextRegion: CaptureRegion?
    public let visualChangeToken: String?

    public init(
        target: CaptureTarget,
        capturedAt: Date = .now,
        title: String? = nil,
        segments: [CaptureSegment],
        hasCompleteAccessibilityText: Bool = false,
        missingTextRegion: CaptureRegion? = nil,
        visualChangeToken: String? = nil
    ) {
        self.target = target
        self.capturedAt = capturedAt
        self.title = title
        self.segments = segments
        self.hasCompleteAccessibilityText = hasCompleteAccessibilityText
        self.missingTextRegion = missingTextRegion
        self.visualChangeToken = visualChangeToken
    }
}

public struct CaptureLease: Equatable, Sendable {
    public let id: UUID

    public init(id: UUID = UUID()) {
        self.id = id
    }
}

/// The producer verifies foreground identity through its authorized provider.
/// It binds each read to the supplied target and lease, and fails if either changes.
/// Local OCR receives only the requested region of the identified surface.
/// A visual change token, if available, changes whenever text in the crop may
/// have changed. Providers without this signal leave the token unset.
public protocol CaptureProducer: Sendable {
    func identifyForeground(using lease: CaptureLease) async throws -> CaptureTarget?
    func readAccessibility(of target: CaptureTarget, using lease: CaptureLease) async throws -> CaptureObservation
    func readLocalOCR(
        of target: CaptureTarget,
        region: CaptureRegion,
        using lease: CaptureLease
    ) async throws -> CaptureObservation?
}

/// Both clients must use the same authority. A status response alone provides no lease.
public protocol CaptureOwnership: Sendable {
    func acquire() async -> CaptureLease?
    func isCurrent(_ lease: CaptureLease) async -> Bool
    func release(_ lease: CaptureLease) async
}

public enum PokiOperationAdmission: Equatable, Sendable {
    case unverified
    case waitingForCapture
    case alreadyActive
    case granted(UUID)
}

/// An arbiter for clients sharing this actor. A device adapter must provide the
/// equivalent shared authority wherever the two clients perform their reads.
public actor CaptureArbiter: CaptureOwnership {
    private var verifiedUntil: Date?
    private var lease: CaptureLease?
    private var leaseWasRevoked = false
    private var pokiWaiting = false
    private var pokiOperation: UUID?

    public init() {}

    public func confirmCoordination(until expiry: Date) {
        if !isVerified || expiry <= .now {
            leaseWasRevoked = true
        }
        verifiedUntil = expiry
    }

    public func disconnect() {
        verifiedUntil = nil
        leaseWasRevoked = true
        pokiWaiting = false
    }

    public func acquire() -> CaptureLease? {
        guard isVerified, !pokiWaiting, pokiOperation == nil, lease == nil else { return nil }
        let newLease = CaptureLease()
        lease = newLease
        leaseWasRevoked = false
        return newLease
    }

    public func isCurrent(_ lease: CaptureLease) -> Bool {
        isVerified && !leaseWasRevoked && !pokiWaiting && pokiOperation == nil && self.lease == lease
    }

    public func release(_ lease: CaptureLease) {
        if self.lease == lease {
            self.lease = nil
        }
    }

    public func beginPokiOperation() -> PokiOperationAdmission {
        guard isVerified else { return .unverified }
        guard pokiOperation == nil else { return .alreadyActive }
        guard lease == nil else {
            pokiWaiting = true
            leaseWasRevoked = true
            return .waitingForCapture
        }
        let operation = UUID()
        pokiWaiting = false
        pokiOperation = operation
        return .granted(operation)
    }

    public func cancelPokiRequest() {
        pokiWaiting = false
    }

    public func finishPokiOperation(_ operation: UUID) {
        if pokiOperation == operation {
            pokiOperation = nil
        }
    }

    private var isVerified: Bool {
        verifiedUntil.map { $0 > .now } ?? false
    }
}

public struct CaptureSamplingPolicy: Equatable, Sendable {
    public let activeDelay: TimeInterval
    public let idleDelay: TimeInterval
    public let maximumIdleDelay: TimeInterval

    public init(
        activeDelay: TimeInterval = 0.4,
        idleDelay: TimeInterval = 2,
        maximumIdleDelay: TimeInterval = 15
    ) {
        self.activeDelay = activeDelay.isFinite && activeDelay > 0 ? activeDelay : 0.4
        let validIdleDelay = idleDelay.isFinite && idleDelay > 0 ? idleDelay : 2
        self.idleDelay = max(self.activeDelay, validIdleDelay)
        let validMaximum = maximumIdleDelay.isFinite && maximumIdleDelay > 0 ? maximumIdleDelay : 15
        self.maximumIdleDelay = max(self.idleDelay, validMaximum)
    }
}

public enum CaptureBlock: Error, Equatable, Sendable {
    case coordinationUnavailable
    case sourceUnconfirmed
    case pageAccessDisabled
    case noReadableText
    case alreadyReading
    case providerUnavailable
    case persistenceUnavailable
    case cancelled
}

public enum CapturePollStatus: Sendable {
    case captured([IngestResult])
    case unchanged
    case blocked(CaptureBlock)
}

public struct CapturePoll: Sendable {
    public let status: CapturePollStatus
    public let nextDelay: TimeInterval
}

public actor CaptureCoordinator {
    private let producer: any CaptureProducer
    private let ownership: any CaptureOwnership
    private let allowsPages: @Sendable (String) async throws -> Bool
    private let ingest: @Sendable (CaptureDraft) async throws -> IngestResult
    private let policy: CaptureSamplingPolicy
    private var reading = false
    private var lastTarget: CaptureTarget?
    private var fingerprints: [Evidence: Int] = [:]
    private var lastVisualChangeToken: String?
    private var lastMissingTextRegion: CaptureRegion?
    private var needsOCRRetry = false
    private var lastDelay: TimeInterval?

    private enum Evidence: Hashable {
        case accessibility
        case ocr

        var kind: CaptureKind {
            switch self {
            case .accessibility: .accessibility
            case .ocr: .ocr
            }
        }
    }

    public init(
        producer: any CaptureProducer,
        ownership: any CaptureOwnership,
        allowsPages: @escaping @Sendable (String) async throws -> Bool,
        ingest: @escaping @Sendable (CaptureDraft) async throws -> IngestResult,
        policy: CaptureSamplingPolicy = .init()
    ) {
        self.producer = producer
        self.ownership = ownership
        self.allowsPages = allowsPages
        self.ingest = ingest
        self.policy = policy
    }

    public func poll() async -> CapturePoll {
        await sample(force: false)
    }

    public func rememberCurrentPage() async -> CapturePoll {
        await sample(force: true)
    }

    private func sample(force: Bool) async -> CapturePoll {
        guard !reading else {
            return CapturePoll(status: .blocked(.alreadyReading), nextDelay: policy.activeDelay)
        }
        reading = true
        defer { reading = false }

        guard let lease = await ownership.acquire() else {
            return backedOff(.blocked(.coordinationUnavailable))
        }

        let status: CapturePollStatus
        do {
            status = try await observe(using: lease, force: force)
        } catch let blocked as CaptureBlock {
            if blocked == .sourceUnconfirmed || blocked == .pageAccessDisabled {
                resetSampling(for: nil)
            }
            status = .blocked(blocked)
        } catch is CancellationError {
            status = .blocked(.cancelled)
        } catch {
            status = .blocked(.providerUnavailable)
        }
        await ownership.release(lease)

        if case .captured = status {
            lastDelay = policy.activeDelay
            return CapturePoll(status: status, nextDelay: policy.activeDelay)
        }
        return backedOff(status)
    }

    private func observe(using lease: CaptureLease, force: Bool) async throws -> CapturePollStatus {
        try await verifyLease(lease)
        guard let target = try await producer.identifyForeground(using: lease), target.isIdentified else {
            throw CaptureBlock.sourceUnconfirmed
        }
        try await authorize(target)
        try await verifyLease(lease)

        let accessibility = try await producer.readAccessibility(of: target, using: lease)
        try await verifyLease(lease)
        guard accessibility.target == target else { throw CaptureBlock.sourceUnconfirmed }

        if lastTarget != target {
            resetSampling(for: target)
        }
        let accessibilityHasText = containsText(accessibility)
        let accessibilityComplete = accessibility.hasCompleteAccessibilityText && accessibilityHasText
        let accessibilityFingerprint = fingerprint(accessibility, complete: accessibilityComplete)
        let accessibilityChanged = fingerprints[.accessibility] != accessibilityFingerprint
        let visualSignalChanged = lastVisualChangeToken != accessibility.visualChangeToken
            || lastMissingTextRegion != accessibility.missingTextRegion

        var ocr: CaptureObservation?
        // Without a visual token the idle delay limits repeat OCR on static pages.
        if !accessibilityComplete,
           force || accessibilityChanged || visualSignalChanged || needsOCRRetry || accessibility.visualChangeToken == nil,
           let region = accessibility.missingTextRegion, region.isValidCrop {
            needsOCRRetry = true
            try await authorize(target)
            try await verifyLease(lease)
            do {
                ocr = try await producer.readLocalOCR(of: target, region: region, using: lease)
            } catch is CancellationError {
                throw CancellationError()
            } catch let blocked as CaptureBlock {
                throw blocked
            } catch {
                guard accessibilityHasText else { throw error }
                ocr = nil
            }
            try await verifyLease(lease)
            if let ocr, ocr.target != target { throw CaptureBlock.sourceUnconfirmed }
            needsOCRRetry = ocr.map(containsText) != true
        } else if accessibilityComplete || accessibility.missingTextRegion?.isValidCrop != true {
            needsOCRRetry = false
            fingerprints[.ocr] = nil
        }

        if !accessibilityHasText, ocr.map(containsText) != true {
            if accessibilityComplete || accessibility.missingTextRegion?.isValidCrop != true {
                fingerprints[.accessibility] = accessibilityFingerprint
            }
            return .blocked(.noReadableText)
        }

        try await verifyLease(lease)
        try await authorize(target)
        try await verifyLease(lease)
        var results: [IngestResult] = []
        if accessibilityHasText, force || accessibilityChanged {
            let result = try await save(accessibility, evidence: .accessibility, complete: accessibilityComplete)
            results.append(result)
        }

        if let ocr, containsText(ocr),
           force || fingerprints[.ocr] != fingerprint(ocr, complete: false) {
            try await verifyLease(lease)
            let result = try await save(ocr, evidence: .ocr, complete: false)
            results.append(result)
        }
        // An empty accessibility signal after successful OCR should not cause
        // repeated OCR while the foreground token and missing region are unchanged.
        if !accessibilityHasText {
            fingerprints[.accessibility] = accessibilityFingerprint
        }
        lastVisualChangeToken = accessibility.visualChangeToken
        lastMissingTextRegion = accessibility.missingTextRegion
        return results.isEmpty ? .unchanged : .captured(results)
    }

    private func authorize(_ target: CaptureTarget) async throws {
        let allowed: Bool
        do {
            allowed = try await allowsPages(target.sourceID)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw CaptureBlock.persistenceUnavailable
        }
        guard allowed else { throw CaptureBlock.pageAccessDisabled }
    }

    private func verifyLease(_ lease: CaptureLease) async throws {
        try Task.checkCancellation()
        guard await ownership.isCurrent(lease) else { throw CaptureBlock.coordinationUnavailable }
    }

    private func save(
        _ observation: CaptureObservation,
        evidence: Evidence,
        complete: Bool
    ) async throws -> IngestResult {
        let target = observation.target
        let draft = CaptureDraft(
            sourceID: target.sourceID,
            kind: evidence.kind,
            scope: complete ? .page : .partialPage,
            capturedAt: observation.capturedAt,
            conversation: target.conversation,
            contact: target.contact,
            title: observation.title,
            segments: observation.segments
        )
        let result: IngestResult
        do {
            result = try await ingest(draft)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw CaptureBlock.persistenceUnavailable
        }
        fingerprints[evidence] = fingerprint(observation, complete: complete)
        return result
    }

    private func backedOff(_ status: CapturePollStatus) -> CapturePoll {
        let delay: TimeInterval
        if let previous = lastDelay, previous >= policy.idleDelay {
            delay = min(policy.maximumIdleDelay, previous * 2)
        } else {
            delay = policy.idleDelay
        }
        lastDelay = delay
        return CapturePoll(status: status, nextDelay: delay)
    }

    private func resetSampling(for target: CaptureTarget?) {
        lastTarget = target
        fingerprints.removeAll()
        lastVisualChangeToken = nil
        lastMissingTextRegion = nil
        needsOCRRetry = false
    }

    private func fingerprint(_ observation: CaptureObservation, complete: Bool) -> Int {
        var hasher = Hasher()
        hasher.combine(complete)
        hasher.combine(observation.title)
        for segment in observation.segments {
            hasher.combine(segment.text.split(whereSeparator: \.isWhitespace).joined(separator: " "))
            hasher.combine(segment.certainty.rawValue)
        }
        return hasher.finalize()
    }

    private func containsText(_ observation: CaptureObservation) -> Bool {
        observation.title?.contains { !$0.isWhitespace } == true
            || observation.segments.contains { $0.text.contains { !$0.isWhitespace } }
    }
}

public struct InstalledAppInventory: Codable, Equatable, Sendable {
    public private(set) var apps: [InstalledApp]
    public private(set) var lastSyncedAt: Date?
    public private(set) var lastAttemptAt: Date?
    public private(set) var lastAttemptSucceeded: Bool

    public init() {
        apps = []
        lastSyncedAt = nil
        lastAttemptAt = nil
        lastAttemptSucceeded = false
    }

    public mutating func recordSync(_ installed: [InstalledApp], at time: Date = .now) {
        guard lastAttemptAt.map({ time >= $0 }) ?? true else { return }
        var seen: Set<String> = []
        apps = installed.filter {
            !$0.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && seen.insert($0.id).inserted
        }
        lastSyncedAt = time
        lastAttemptAt = time
        lastAttemptSucceeded = true
    }

    public mutating func recordUnavailable(at time: Date = .now) {
        guard lastAttemptAt.map({ time >= $0 }) ?? true else { return }
        lastAttemptAt = time
        lastAttemptSucceeded = false
    }

    public func isFresh(at time: Date = .now, maximumAge: TimeInterval) -> Bool {
        guard lastAttemptSucceeded, let lastSyncedAt, maximumAge >= 0 else { return false }
        let age = time.timeIntervalSince(lastSyncedAt)
        return age >= 0 && age <= maximumAge
    }
}
