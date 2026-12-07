import Foundation

public enum SourcePermission: String, Codable, CaseIterable, Sendable {
    case readPages
    case receiveNotifications
    case allowOriginals
}

public struct SourcePermissions: Codable, Equatable, Sendable {
    public var readPages: Bool
    public var receiveNotifications: Bool
    public var allowOriginals: Bool

    public init(readPages: Bool = false, receiveNotifications: Bool = false, allowOriginals: Bool = false) {
        self.readPages = readPages
        self.receiveNotifications = receiveNotifications
        self.allowOriginals = allowOriginals
    }

    func allows(_ kind: CaptureKind) -> Bool {
        switch kind {
        case .accessibility, .ocr: readPages
        case .notification: receiveNotifications
        }
    }
}

public struct AppSource: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public var name: String
    public var confirmedAt: Date
    public var permissions: SourcePermissions
    public var isInstalled: Bool?
}

public struct InstalledApp: Codable, Equatable, Sendable {
    public let id: String
    public let name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

public enum CaptureKind: String, Codable, CaseIterable, Sendable {
    case notification
    case accessibility
    case ocr
}

public enum CaptureScope: String, Codable, CaseIterable, Sendable {
    case preview
    case systemPayload
    case page
    case partialPage

    func matches(_ kind: CaptureKind) -> Bool {
        switch (self, kind) {
        case (.preview, .notification), (.systemPayload, .notification),
             (.page, .accessibility), (.page, .ocr), (.partialPage, .accessibility), (.partialPage, .ocr): true
        default: false
        }
    }
}

public enum SegmentCertainty: String, Codable, Equatable, Sendable {
    case clear
    case uncertain
    case missing
}

public enum CaptureTimeBasis: String, Codable, Sendable {
    case systemReported
    case receivedOnDevice
}

public struct CaptureSegment: Codable, Equatable, Sendable {
    public let text: String
    public let certainty: SegmentCertainty

    public init(text: String, certainty: SegmentCertainty = .clear) {
        self.text = text
        self.certainty = certainty
    }
}

public struct CaptureDraft: Codable, Equatable, Sendable {
    public let sourceID: String
    public let kind: CaptureKind
    public let scope: CaptureScope
    public let capturedAt: Date
    public let timeBasis: CaptureTimeBasis?
    public let conversation: String?
    public let contact: String?
    public let title: String?
    public let subtitle: String?
    public let segments: [CaptureSegment]
    public let externalID: String?

    public init(
        sourceID: String, kind: CaptureKind, scope: CaptureScope, capturedAt: Date = .now, timeBasis: CaptureTimeBasis? = nil,
        conversation: String? = nil, contact: String? = nil, title: String? = nil, subtitle: String? = nil,
        segments: [CaptureSegment], externalID: String? = nil
    ) {
        self.sourceID = sourceID
        self.kind = kind
        self.scope = scope
        self.capturedAt = capturedAt
        self.timeBasis = timeBasis
        self.conversation = conversation
        self.contact = contact
        self.title = title
        self.subtitle = subtitle
        self.segments = segments
        self.externalID = externalID
    }
}

public enum IngestRejection: String, Codable, Equatable, Sendable {
    case unconfirmedSource
    case permissionDisabled
    case inconsistentScope
    case sensitiveContent
    case emptyContent
    case payloadTooLarge
}

public enum IngestResult: Equatable, Sendable {
    case saved(UUID)
    case duplicate(UUID)
    case ignored(IngestRejection)
}

public enum ExtractedFieldKind: String, Codable, CaseIterable, Sendable {
    case orderNumber
    case pickupNumber
    case trainNumber
    case deadline
}

public struct ExtractedField: Codable, Equatable, Sendable {
    public let kind: ExtractedFieldKind
    public let value: String
}

public struct RecordQuery: Codable, Equatable, Sendable {
    public let sourceID: String?
    public let from: Date?
    public let through: Date?
    public let contact: String?
    public let keyword: String?
    public let item: String?
    public let limit: Int

    public init(
        sourceID: String? = nil, from: Date? = nil, through: Date? = nil, contact: String? = nil,
        keyword: String? = nil, item: String? = nil, limit: Int = 50
    ) {
        self.sourceID = sourceID
        self.from = from
        self.through = through
        self.contact = contact
        self.keyword = keyword
        self.item = item
        self.limit = limit
    }
}

public struct RecordSummary: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let sourceID: String
    public let sourceName: String
    public let kind: CaptureKind
    public let scope: CaptureScope
    public let capturedAt: Date
    public let timeBasis: CaptureTimeBasis?
    public let conversation: String?
    public let contact: String?
    public let summary: String
    public let fields: [ExtractedField]
    public let segmentCount: Int
}

public struct OriginalRecord: Codable, Equatable, Sendable {
    public let record: RecordSummary
    public let title: String?
    public let subtitle: String?
    public let segments: [CaptureSegment]
}

public struct ConversationSegment: Codable, Equatable, Sendable {
    public let text: String
    public let certainty: SegmentCertainty
    public let recordID: UUID?
    public let kind: CaptureKind?
    public let scope: CaptureScope?
    public let capturedAt: Date?
}

public struct ConversationOriginal: Codable, Equatable, Sendable {
    public let sourceID: String
    public let conversation: String
    public let segments: [ConversationSegment]
}

public enum DeletionScope: Equatable, Sendable {
    case app(String)
    case conversation(sourceID: String, conversation: String)
    case time(from: Date, through: Date)
}

public enum RecordStoreError: Error, Equatable, Sendable {
    case invalidSource
    case unconfirmedSource
    case unsupportedStoreVersion
}
