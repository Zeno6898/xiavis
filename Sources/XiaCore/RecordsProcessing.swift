import Foundation

struct StoredCapture: Codable {
    let id: UUID
    let sourceID: String
    let kind: CaptureKind
    let scope: CaptureScope
    let capturedAt: Date
    let timeBasis: CaptureTimeBasis?
    let conversation: String?
    let contact: String?
    let title: String?
    let subtitle: String?
    let segments: [CaptureSegment]
    let externalID: String?
    let fields: [ExtractedField]

    init(draft: CaptureDraft) {
        id = UUID()
        sourceID = draft.sourceID
        kind = draft.kind
        scope = draft.scope
        capturedAt = draft.capturedAt
        timeBasis = draft.timeBasis
        conversation = RecordProcessing.nonEmpty(draft.conversation)
        contact = RecordProcessing.nonEmpty(draft.contact)
        title = RecordProcessing.nonEmpty(draft.title)
        subtitle = RecordProcessing.nonEmpty(draft.subtitle)
        segments = draft.segments.compactMap { segment in
            if segment.certainty == .missing { return CaptureSegment(text: "", certainty: .missing) }
            return RecordProcessing.nonEmpty(segment.text).map {
                CaptureSegment(text: $0, certainty: segment.certainty)
            }
        }
        externalID = draft.externalID.flatMap { value in
            value.range(of: #"^[A-Za-z0-9][A-Za-z0-9._:-]{0,159}$"#, options: .regularExpression).map { _ in value }
        }
        fields = RecordProcessing.fields(in: [title, subtitle].compactMap { $0 }
            + segments.filter { $0.certainty == .clear }.map(\.text))
    }

    func isWithin(from: Date?, through: Date?) -> Bool {
        (from.map { capturedAt >= $0 } ?? true) && (through.map { capturedAt <= $0 } ?? true)
    }

    func matches(_ query: RecordQuery) -> Bool {
        guard query.sourceID.map({ $0 == sourceID }) ?? true,
              isWithin(from: query.from, through: query.through) else { return false }
        if let contact = query.contact, !RecordProcessing.matchesText(contact, in: [self.contact, conversation].compactMap { $0 }) {
            return false
        }
        let evidence = searchText + [contact, conversation].compactMap { $0 } + fields.map(\.value)
        if let keyword = query.keyword, !RecordProcessing.matches(keyword, in: evidence) { return false }
        if let item = query.item, !RecordProcessing.matches(item, in: evidence) { return false }
        return true
    }

    func summary(sourceName: String) -> RecordSummary {
        let count = segments.filter { $0.certainty != .missing }.count
        let topics = RecordProcessing.topics(in: searchText)
        let label: String
        switch kind {
        case .notification: label = scope == .preview ? "通知预览" : "通知"
        case .accessibility: label = "页面文字"
        case .ocr: label = "截图识别"
        }
        var summary = count > 0 ? "\(label) · \(count) 段" : label
        if !topics.isEmpty { summary += " · " + topics.joined(separator: "、") }
        return RecordSummary(
            id: id, sourceID: sourceID, sourceName: sourceName, kind: kind, scope: scope,
            capturedAt: capturedAt, timeBasis: timeBasis, conversation: conversation, contact: contact, summary: summary,
            fields: fields, segmentCount: count
        )
    }

    func original(sourceName: String) -> OriginalRecord {
        OriginalRecord(record: summary(sourceName: sourceName), title: title, subtitle: subtitle, segments: segments)
    }

    private var searchText: [String] { [title, subtitle].compactMap { $0 } + segments.map(\.text) }
}

enum RecordProcessing {
    private struct Topic: Sendable {
        let label: String
        let terms: [String]
    }

    private static let knownTopics = [
        Topic(label: "报价", terms: ["报价", "询价", "报个价", "báo giá", "quotation", "pricing", "price quote"]),
        Topic(label: "发文件", terms: ["发文件", "发报价", "发给你文件", "发送文件", "gửi tài liệu", "gửi tệp", "gửi file", "gửi báo giá", "send the file", "send the document", "send the quote"]),
        Topic(label: "物流", terms: ["物流", "配送", "派件", "giao hàng", "vận chuyển", "delivery", "shipment"]),
        Topic(label: "取餐", terms: ["取餐", "领取订单", "nhận món", "pickup", "pick-up"]),
        Topic(label: "列车", terms: ["车次", "火车", "列车", "tàu hỏa", "train"])
    ]

    private struct FieldRule: Sendable {
        let kind: ExtractedFieldKind
        let pattern: String
    }

    private static let fieldRules = [
        FieldRule(kind: .orderNumber, pattern: #"(?:订单(?:编号|号)|mã đơn hàng|order\s*(?:number|no\.?|id|#))\s*(?:为|是|là\b|is\b)?\s*[：:#]?\s*([\p{Latin}\p{Nd}][\p{Latin}\p{Nd}_-]{0,39})"#),
        FieldRule(kind: .pickupNumber, pattern: #"(?:取餐(?:号|码)|取货(?:号|码)|mã nhận hàng|mã lấy món|pick[ -]?up (?:number|code))\s*(?:为|是|là\b|is\b)?\s*[：:#]?\s*([\p{Latin}\p{Nd}][\p{Latin}\p{Nd}_-]{0,19})"#),
        FieldRule(kind: .trainNumber, pattern: #"(?:车次|列车|mã tàu|số hiệu tàu|train(?:\s+(?:no\.?|number))?)\s*[：:#]?\s*([a-z]{0,4}[0-9]{1,6})(?![a-z0-9])"#),
        FieldRule(kind: .deadline, pattern: #"(?:截止(?:日期|时间)?(?:为|是)?|最迟|hạn chót|hạn cuối|due by|deadline)\s*[：:]?\s*([^。！？!?，,；;\n]{1,40})"#)
    ]

    private static let sensitivePatterns = [
        #"验\s*证\s*码|校\s*验\s*码|认\s*证\s*码|动\s*态\s*(?:口令|密码)|密\s*码|口\s*令|支\s*付\s*(?:验证|认证|确认)|交易\s*(?:验证|认证|确认码)"#,
        #"\b(?:otp|totp|mfa|pin|cvv|cvc|password|passcode|passphrase)\b|one[ -]?time (?:password|passcode|code)|verification code|security code|confirmation code|(?:payment|transaction) (?:verification|confirmation|authorization)|auth(?:entication)? code"#,
        #"\bcode (?:to (?:verify|authenticate|sign in|log in|confirm)|is)\s*[:#]?\s*[0-9]{4,8}\b|\b[0-9]{4,8} (?:is your|to verify)\b"#,
        #"mã (?:otp|pin|xác (?:minh|thực|nhận)|bảo mật|giao dịch)|mật khẩu|xác (?:thực|nhận) (?:thanh toán|giao dịch)"#,
        #"รหัส(?:ยืนยัน|ผ่าน|ความปลอดภัย)|ยืนยัน(?:การชำระเงิน|ธุรกรรม)"#,
        #"(?:^|[?&\s])[A-Za-z_]*(?:password|access_token|auth_token|otp|cvv|cvc)\s*="#,
        #"\b(?:sk-[A-Za-z0-9_-]{12,}|gh[pousr]_[A-Za-z0-9_]{12,}|AKIA[0-9A-Z]{16})\b"#
    ]

    static func rejection(for draft: CaptureDraft) -> IngestRejection? {
        let metadata = [draft.title, draft.subtitle, draft.contact, draft.conversation, draft.externalID].compactMap { $0 }
        let totalBytes = (metadata + draft.segments.map(\.text)).reduce(0) { $0 + $1.utf8.count }
        guard totalBytes <= 256_000, draft.segments.count <= 1_000 else { return .payloadTooLarge }
        guard draft.capturedAt.timeIntervalSinceReferenceDate.isFinite else { return .inconsistentScope }
        let availableText = draft.segments.filter { $0.certainty != .missing }.map(\.text)
        let content = [draft.title, draft.subtitle].compactMap { $0 } + availableText
        let completeText = (metadata + availableText).joined(separator: " ")
            .replacingOccurrences(of: #"\p{Cf}"#, with: "", options: .regularExpression)
        if sensitivePatterns.contains(where: { pattern in
            completeText.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
        }) {
            return .sensitiveContent
        }
        if let body = nonEmpty(availableText.joined(separator: " ")),
           body.range(of: #"^[\[\(（【]?\s*\p{Nd}(?:[ -]?\p{Nd}){3,7}\s*[\]\)）】]?$"#, options: .regularExpression) != nil,
           fields(in: content).isEmpty {
            return .sensitiveContent
        }
        guard content.contains(where: { nonEmpty($0) != nil }) else { return .emptyContent }
        return nil
    }

    static func fields(in content: [String]) -> [ExtractedField] {
        var result: [ExtractedField] = []
        let text = content.joined(separator: "\n")
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        for rule in fieldRules {
            guard let regex = try? NSRegularExpression(pattern: rule.pattern, options: .caseInsensitive) else { continue }
            for match in regex.matches(in: text, range: range) {
                guard let range = Range(match.range(at: 1), in: text), let value = nonEmpty(String(text[range])) else { continue }
                if rule.kind != .deadline && !value.contains(where: \.isNumber) { continue }
                let field = ExtractedField(kind: rule.kind, value: value.trimmingCharacters(in: .whitespacesAndNewlines))
                if !result.contains(field) { result.append(field) }
            }
        }
        return result
    }

    static func matches(_ term: String, in content: [String]) -> Bool {
        let term = folded(term.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !term.isEmpty else { return true }
        let evidence = content.map(folded)
        if evidence.contains(where: { $0.contains(term) }) { return true }
        let topic = knownTopics.first { $0.terms.map(folded).contains(term) }
        return topic.map { contains($0, in: evidence) } ?? false
    }

    static func matchesText(_ term: String, in content: [String]) -> Bool {
        let term = folded(term.trimmingCharacters(in: .whitespacesAndNewlines))
        return term.isEmpty || content.contains { folded($0).contains(term) }
    }

    static func topics(in content: [String]) -> [String] {
        let evidence = content.map(folded)
        return knownTopics.filter { contains($0, in: evidence) }.map(\.label)
    }

    private static func contains(_ topic: Topic, in foldedContent: [String]) -> Bool {
        topic.terms.map(folded).contains { term in foldedContent.contains { $0.contains(term) } }
    }

    private static func folded(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    static func nonEmpty(_ text: String?) -> String? {
        guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return text
    }

    static func merge(_ captures: [StoredCapture]) -> [ConversationSegment] {
        let gap = ConversationSegment(text: "", certainty: .missing, recordID: nil, kind: nil, scope: nil, capturedAt: nil)
        var result: [ConversationSegment] = []
        var run: [ConversationSegment] = []
        for capture in captures {
            let fragment = capture.segments.map {
                ConversationSegment(
                    text: $0.text, certainty: $0.certainty, recordID: capture.id, kind: capture.kind,
                    scope: capture.scope, capturedAt: capture.capturedAt
                )
            }
            guard !fragment.isEmpty else { continue }
            let runKeys = run.map(mergeKey)
            let fragmentKeys = fragment.map(mergeKey)
            if contains(fragmentKeys, in: runKeys) { continue }
            if contains(runKeys, in: fragmentKeys) {
                run = fragment
                continue
            }
            let forward = overlap(suffixOf: runKeys, prefixOf: fragmentKeys)
            let backward = overlap(suffixOf: fragmentKeys, prefixOf: runKeys)
            if forward > backward {
                run.append(contentsOf: fragment.dropFirst(forward))
            } else if backward > forward {
                run.insert(contentsOf: fragment.dropLast(backward), at: 0)
            } else {
                result.append(contentsOf: run)
                result.append(gap)
                run = fragment
            }
        }
        return result + run
    }

    private static func mergeKey(_ segment: ConversationSegment) -> String? {
        guard segment.certainty == .clear else { return nil }
        return segment.text.split(whereSeparator: \.isWhitespace).joined(separator: " ").precomposedStringWithCanonicalMapping
    }

    private static func contains(_ fragment: [String?], in existing: [String?]) -> Bool {
        guard fragment.count <= existing.count else { return false }
        return (0...(existing.count - fragment.count)).contains { start in
            equal(existing.dropFirst(start).prefix(fragment.count), fragment)
        }
    }

    private static func overlap(suffixOf lhs: [String?], prefixOf rhs: [String?]) -> Int {
        let count = min(lhs.count, rhs.count)
        guard count > 0 else { return 0 }
        return (1...count).reversed().first { size in equal(lhs.suffix(size), rhs.prefix(size)) } ?? 0
    }

    private static func equal(_ lhs: some Collection<String?>, _ rhs: some Collection<String?>) -> Bool {
        lhs.count == rhs.count && zip(lhs, rhs).allSatisfy { first, second in first != nil && first == second }
    }
}
