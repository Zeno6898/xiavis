import AppIntents
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision
import XiaCore

struct ReceiveNotificationIntent: AppIntent {
    static let title: LocalizedStringResource = "保存通知到xiavis"
    static let description = IntentDescription("把系统快捷指令提供的通知字段保存在本机。")
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed
    @available(iOS 26.0, *) static var supportedModes: IntentModes { .background }

    @Parameter(title: "来源 Bundle Identifier") var sourceID: String
    @Parameter(title: "标题") var notificationTitle: String?
    @Parameter(title: "副标题") var subtitle: String?
    @Parameter(title: "发送者（如系统提供）") var sender: String?
    @Parameter(title: "会话（如系统提供）") var conversation: String?
    @Parameter(title: "正文") var body: String?
    @Parameter(title: "通知时间") var receivedAt: Date?
    @Parameter(title: "仅有预览或范围不明", default: true) var previewOnly: Bool

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let input = NotificationInput(sourceID: sourceID, title: notificationTitle, subtitle: subtitle, sender: sender,
                                      conversation: conversation, body: body,
                                      timestamp: receivedAt, previewOnly: previewOnly)
        let result = try await AppServices.open().records.ingest(input.draft())
        return .result(value: result.userMessage)
    }
}

struct RememberPageIntent: AppIntent {
    static let title: LocalizedStringResource = "记住当前页"
    static let description = IntentDescription("将快捷指令交给xiavis的截图在本机识别成文字。")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
    @available(iOS 26.0, *) static var supportedModes: IntentModes { .background }

    @Parameter(title: "已授权 App") var source: PageSourceEntity
    @Parameter(title: "截图", supportedContentTypes: [.image]) var screenshot: IntentFile
    @Parameter(title: "会话") var conversation: String?
    @Parameter(title: "联系人") var contact: String?
    @Parameter(title: "截图区域百分比 x,y,宽,高") var crop: String?

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let store = try AppServices.open().records
        let sources = try await store.sources()
        guard let allowed = sources.first(where: { $0.id == source.id && $0.isInstalled != false }),
              allowed.permissions.readPages else {
            return .result(value: "此 App 的读页面权限已关闭。")
        }
        let crop = try Self.cropRect(crop)
        let lines = try await Task.detached(priority: .userInitiated) { [imageData = screenshot.data] in
            try Self.recognize(imageData, in: crop)
        }.value
        let draft = CaptureDraft(sourceID: allowed.id, kind: .ocr, scope: crop == nil ? .page : .partialPage,
                                 conversation: conversation, contact: contact, segments: lines)
        return .result(value: try await store.ingest(draft).userMessage)
    }

    private static func cropRect(_ specification: String?) throws -> CGRect? {
        guard let specification, !specification.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        let parts = specification.split(separator: ",", omittingEmptySubsequences: false)
        let values = parts.compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        guard parts.count == 4, values.count == 4, values.allSatisfy(\.isFinite),
              values[0] >= 0, values[1] >= 0, values[2] > 0, values[3] > 0,
              values[0] + values[2] <= 100, values[1] + values[3] <= 100 else { throw PageOCRError.invalidCrop }
        return CGRect(x: values[0] / 100, y: 1 - (values[1] + values[3]) / 100,
                      width: values[2] / 100, height: values[3] / 100)
    }

    private static func recognize(_ data: Data, in crop: CGRect?) throws -> [CaptureSegment] {
        guard data.count <= 20_000_000,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let metadata = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = metadata[kCGImagePropertyPixelWidth] as? Int,
              let height = metadata[kCGImagePropertyPixelHeight] as? Int,
              (1...16_000).contains(width), (1...16_000).contains(height), width * height <= 32_000_000 else {
            throw PageOCRError.badImage
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 2_800
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw PageOCRError.badImage
        }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        request.automaticallyDetectsLanguage = true
        let supported = Set((try? request.supportedRecognitionLanguages()) ?? [])
        let preferred = ["vi-VN", "zh-Hans", "en-US"].filter { supported.contains($0) }
        if !preferred.isEmpty { request.recognitionLanguages = preferred }
        if let crop { request.regionOfInterest = crop }
        try VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? []).sorted { a, b in
            let rowA = Int((a.boundingBox.midY * 120).rounded())
            let rowB = Int((b.boundingBox.midY * 120).rounded())
            return rowA == rowB ? a.boundingBox.minX < b.boundingBox.minX : rowA > rowB
        }.compactMap { observation in
            observation.topCandidates(1).first.map { candidate in
                CaptureSegment(text: candidate.string, certainty: candidate.confidence < 0.65 ? .uncertain : .clear)
            }
        }
    }
}

struct PageSourceEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "授权 App"
    static let defaultQuery = PageSourceQuery()
    let id: String
    let name: String

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct PageSourceQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [PageSourceEntity] {
        let allowed = try await suggestedEntities()
        return identifiers.compactMap { id in allowed.first(where: { $0.id == id }) }
    }

    func suggestedEntities() async throws -> [PageSourceEntity] {
        try await AppServices.open().records.sources().compactMap {
            guard $0.permissions.readPages, $0.isInstalled != false else { return nil }
            return PageSourceEntity(id: $0.id, name: $0.name)
        }
    }
}

struct ReadForNoraIntent: AppIntent {
    static let title: LocalizedStringResource = "为 Nora 查询记录"
    static let description = IntentDescription("运行只读 JSON 查询，返回范围、来源和时间。读取原文须有单独授权。")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
    @available(iOS 26.0, *) static var supportedModes: IntentModes { .background }

    @Parameter(title: "查询 JSON") var query: String

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let request = try NoraReadOnly.decode(Data(query.utf8))
        let readOnly = NoraReadOnly(store: try AppServices.open().records)
        return .result(value: try await readOnly.response(to: request))
    }
}

private enum PageOCRError: LocalizedError {
    case invalidCrop, badImage

    var errorDescription: String? {
        switch self {
        case .invalidCrop: "请输入四个 0–100 之间、未超出截图边界的区域数值。"
        case .badImage: "截图格式无法识别或尺寸超出限制。"
        }
    }
}

private extension IngestResult {
    var userMessage: String {
        switch self {
        case .saved: "已保存"
        case .duplicate: "这条记录已保存"
        case .ignored(.unconfirmedSource): "来源待确认，未保存"
        case .ignored(.permissionDisabled): "此 App 的采集权限已关闭"
        case .ignored(.sensitiveContent): "已排除敏感验证信息"
        case .ignored(.emptyContent): "没有可保存的文字"
        case .ignored(.payloadTooLarge): "内容超出单条记录限制"
        case .ignored(.inconsistentScope): "来源与记录范围不匹配"
        }
    }
}
