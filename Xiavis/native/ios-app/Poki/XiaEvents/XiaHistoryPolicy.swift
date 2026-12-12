import Foundation

enum XiaHistorySharing: String, CaseIterable, Sendable {
    case notification, summary, original

    fileprivate var defaultsKey: String { "xia.history.allowed.\(rawValue)" }
}

enum XiaHistoryPolicy {
    static func valid(_ app: String) -> Bool {
        app.utf8.count <= 200 && app.range(of: #"\A[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+\z"#, options: .regularExpression) != nil
            && app.caseInsensitiveCompare("com.apple.springboard") != .orderedSame
            && app.caseInsensitiveCompare(Bundle.main.bundleIdentifier ?? "") != .orderedSame
    }

    static func allowedApps(_ rule: XiaHistorySharing) -> Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: rule.defaultsKey) ?? [])
    }

    static func allows(_ rule: XiaHistorySharing, app: String) -> Bool {
        valid(app) && allowedApps(rule).contains(app.lowercased())
    }

    @MainActor static func set(_ rule: XiaHistorySharing, app: String, allowed: Bool) {
        guard valid(app) else { return }
        var apps = allowedApps(rule)
        let id = app.lowercased()
        guard apps.contains(id) != allowed else { return }
        if allowed { apps.insert(id) } else { apps.remove(id) }
        UserDefaults.standard.set(apps.sorted(), forKey: rule.defaultsKey)
        if rule == .original, !allowed { XiaOriginalAccess.shared.revoke(app: id) }
        HistoryCapture.sharingChanged()
    }

    static func containsCredentials(_ parts: [String]) -> Bool {
        let text = parts.joined(separator: " ")
            .replacingOccurrences(of: #"\p{Cf}"#, with: "", options: .regularExpression)
        let patterns = [
            #"验\s*证\s*码|校\s*验\s*码|认\s*证\s*码|密\s*码|口\s*令|支\s*付\s*(?:验证|认证|确认)|交易\s*(?:验证|认证|确认码)"#,
            #"\b(?:otp|totp|mfa|pin|cvv|cvc|password|passcode|passphrase)\b|one[ -]?time (?:password|passcode|code)|verification code|security code|confirmation code|(?:payment|transaction) (?:verification|confirmation|authorization)|auth(?:entication)? code"#,
            #"\b[0-9]{4,8} (?:is your|to verify)\b|\bcode (?:to (?:verify|authenticate|sign in|log in|confirm)|is)\s*[:#]?\s*[0-9]{4,8}\b"#,
            #"mã (?:otp|pin|xác (?:minh|thực|nhận)|bảo mật|giao dịch)|mật khẩu|xác (?:thực|nhận) (?:thanh toán|giao dịch)"#,
            #"รหัส(?:ยืนยัน|ผ่าน|ความปลอดภัย)|ยืนยัน(?:การชำระเงิน|ธุรกรรม)"#,
            #"(?:^|[?&\s])[A-Za-z_]*(?:password|access_token|auth_token|otp|cvv|cvc)\s*="#
        ]
        return patterns.contains { text.range(of: $0, options: [.regularExpression, .caseInsensitive]) != nil }
    }

    static func hasBareCode(_ body: String?) -> Bool {
        body?.range(of: #"\A[\s\[（【(]*\p{Nd}(?:[ -]?\p{Nd}){3,7}[\s\]）】)]*\z"#,
                    options: .regularExpression) != nil
    }
}

struct XiaHistoryFacts: Codable, Hashable, Sendable {
    struct Field: Codable, Hashable, Sendable {
        let kind: String
        let value: String
    }

    let topics: [String]
    let fields: [Field]
    let leads: [String]

    static func extract(_ parts: [String], invitations: [XiaInvitation.Summary] = [], singleRecord: Bool = false) -> Self {
        let text = parts.joined(separator: "\n")
        // Other callers group multiple screens. Never borrow confirmation, a gate or a flight
        // number from a different record, or let generic order fields disclose a booking reference.
        if singleRecord, let journey = XiaTravelTicket.journey(in: text), journey.kind == .flight {
            var fields = [Field(kind: "flight_number", value: journey.service)]
            if let terminal = journey.terminal { fields.append(Field(kind: "terminal", value: terminal)) }
            if let counter = journey.checkInCounter { fields.append(Field(kind: "check_in_counter", value: counter)) }
            if let gate = journey.gate { fields.append(Field(kind: "boarding_gate", value: gate)) }
            return Self(topics: ["航班"], fields: fields, leads: [])
        }
        var topics = topicTerms.compactMap { label, terms in
            terms.contains { text.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil } ? label : nil
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        var fields = fieldRules.compactMap { kind, pattern -> Field? in
            guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
                  let match = regex.firstMatch(in: text, range: range),
                  let group = Range(match.range(at: 1), in: text) else { return nil }
            let value = text[group].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty, kind == "deadline" || value.contains(where: \.isNumber) else { return nil }
            return Field(kind: kind, value: String(value.unicodeScalars.prefix(40)))
        }
        var seen: [XiaInvitation.Summary] = []
        for invitation in invitations where seen.count < 3 && !seen.contains(invitation) {
            seen.append(invitation)
            if !topics.contains(invitation.kind) { topics.append(invitation.kind) }
            fields.append(Field(kind: "appointment_type", value: invitation.kind))
            fields.append(Field(kind: "appointment_time", value: invitation.timeText.trimmingCharacters(in: .whitespacesAndNewlines)))
            if let place = invitation.place { fields.append(Field(kind: "appointment_place", value: place)) }
            if let address = invitation.address { fields.append(Field(kind: "appointment_address", value: address)) }
            if let dueAt = invitation.dueAt {
                fields.append(Field(kind: "appointment_due_at", value: dueAt.ISO8601Format()))
            }
        }
        let leads = topics.contains("发文件") ? ["可能有待发送的文件"] : []
        return Self(topics: topics, fields: fields, leads: leads)
    }

    static func normalizedQuery(_ text: String) -> String {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        for (key, terms) in flightQueries where terms.contains(folded) { return key }
        let topic = topicTerms.first { $0.1.contains { $0.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) == folded } }
        return topic?.0 ?? text
    }

    private static let flightQueries = [
        ("flight_number", ["航班", "航班号", "flight", "flight number", "chuyen bay"]),
        ("terminal", ["航站楼", "terminal", "nha ga"]),
        ("check_in_counter", ["值机柜台", "check-in counter", "check-in desk", "quay lam thu tuc", "quay check-in"]),
        ("boarding_gate", ["登机口", "gate", "boarding gate", "cua ra may bay", "cua len may bay"])
    ]

    private static let topicTerms = [
        ("报价", ["报价", "询价", "báo giá", "quote", "quotation"]),
        ("发文件", ["发文件", "发报价", "gửi tài liệu", "gửi file", "gửi báo giá", "send the file"]),
        ("物流", ["物流", "配送", "giao hàng", "shipment", "delivery"]),
        ("取餐", ["取餐", "nhận món", "pickup"]),
        ("车次", ["车次", "列车", "train", "tàu hỏa"])
    ]

    private static let fieldRules = [
        ("order_number", #"(?:订单(?:编号|号)|mã đơn hàng|order (?:number|id|no\.?))\s*(?:为|是)?\s*[：:#]?\s*([\p{Latin}\p{Nd}_-]{1,40})"#),
        ("pickup_number", #"(?:取餐(?:号|码)|mã lấy món|pick[ -]?up (?:number|code))\s*(?:为|是)?\s*[：:#]?\s*([\p{Latin}\p{Nd}_-]{1,20})"#),
        ("train_number", #"(?:车次|列车|mã tàu|train(?: number)?)\s*[：:#]?\s*([a-z]{0,4}[0-9]{1,6})(?![a-z0-9])"#),
        ("deadline", #"(?:截止(?:日期|时间)?(?:为|是)?|最迟|hạn chót|hạn cuối|due by|deadline)\s*[：:]?\s*([^。！？!?，,；;\n]{1,40})"#)
    ]
}
