import Foundation

public struct NotificationInput: Sendable {
    public let sourceID: String
    public let title: String?
    public let subtitle: String?
    public let sender: String?
    public let conversation: String?
    public let body: String?
    public let timestamp: Date?
    public let previewOnly: Bool

    public init(sourceID: String, title: String? = nil, subtitle: String? = nil, sender: String? = nil,
                conversation: String? = nil, body: String? = nil,
                timestamp: Date? = nil, previewOnly: Bool = true) {
        self.sourceID = sourceID
        self.title = title
        self.subtitle = subtitle
        self.sender = sender
        self.conversation = conversation
        self.body = body
        self.timestamp = timestamp
        self.previewOnly = previewOnly
    }

    public func draft(receivedAt: Date = .now) -> CaptureDraft {
        let lines = (body ?? "").split(whereSeparator: \.isNewline).compactMap { line -> CaptureSegment? in
            guard !line.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
            return CaptureSegment(text: String(line))
        }
        return CaptureDraft(sourceID: sourceID.trimmingCharacters(in: .whitespacesAndNewlines),
                            kind: .notification, scope: previewOnly || lines.isEmpty ? .preview : .systemPayload,
                            capturedAt: timestamp ?? receivedAt,
                            timeBasis: timestamp == nil ? .receivedOnDevice : .systemReported,
                            conversation: conversation, contact: sender, title: title, subtitle: subtitle, segments: lines)
    }
}
