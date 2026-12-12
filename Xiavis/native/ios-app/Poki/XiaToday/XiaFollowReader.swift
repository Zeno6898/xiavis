import Foundation

enum XiaFollowReader {
    static let cues = ["记得", "别忘", "请于", "务必", "需要你", "麻烦你", "请务必", "必须", "请尽快",
                       "我会", "我负责", "我保证", "我答应", "我来", "我得", "我要", "到期", "之前", "前把", "请在", "截止",
                       "trước khi", "trước ngày", "vui lòng", "nhớ ", "tôi sẽ", "xin hãy", "hạn chót",
                       "don't forget", "please ", "i will ", "i'll ", "due by", "no later than"]
    private static let hints: NSRegularExpression? = {
        let terms = Set(XiaWorkSignals.hints + XiaLifeSignals.hints + cues)
        let pattern = terms.sorted().map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|")
        return try? NSRegularExpression(pattern: pattern, options: .caseInsensitive)
    }()

    static func mayContainAction(_ text: String) -> Bool {
        let value = text.precomposedStringWithCanonicalMapping
        return hints?.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)) != nil
    }

    private static func allowed(_ entry: HistoryEntry, now: Date) -> Bool {
        guard entry.by == nil, entry.source == "screen" || entry.source == "notification",
              entry.notification?.preview != true, entry.at <= now.addingTimeInterval(60),
              XiaHistoryPolicy.valid(entry.app), !HistoryCapture.isPoki(entry.app),
              !entry.text.isEmpty || !entry.title.isEmpty else { return false }
        let parts = [entry.title, entry.notification?.subtitle, entry.text].compactMap { $0 }
        guard !XiaHistoryPolicy.containsCredentials(parts) else { return false }
        return mayContainAction(parts.joined(separator: "\n"))
    }

    struct Batch: Sendable {
        var events: [XiaFollowSignal] = []
        var candidates: [HistoryEntry] = []
    }

    static func parse(_ entries: [HistoryEntry], now: Date, calendar: Calendar = .current) -> Batch {
        var result = Batch()
        for entry in entries where allowed(entry, now: now) {
            let life = XiaLifeSignals.read(entry, now: now, calendar: calendar)
            if !life.isEmpty {
                result.events += life
                continue
            }
            let work = XiaWorkSignals.read(entry, now: now, calendar: calendar)
            if !work.isEmpty {
                result.events += work
                continue
            }
            if let text = candidate(entry, now: now) {
                if let explicit = explicitPhrase(text, entry: entry, calendar: calendar) {
                    result.events.append(explicit)
                } else if result.candidates.count < 12 {
                    result.candidates.append(entry)
                }
            }
        }
        return result
    }

    // This route depends on the speaker and commitment wording, not a list of topics.
    // Short literal excerpts stay local, including after the owner accepts a suggestion.
    private static func explicitPhrase(_ text: String, entry: HistoryEntry, calendar: Calendar) -> XiaFollowSignal? {
        let chat = XiaInvitation.chatApps.contains(entry.app.lowercased())
        let person = chat ? XiaWorkSignals.conversation(entry) : nil
        guard !chat || person != nil,
              text.range(of: #"已|取消|不用|还没|不再|不想|不能|不要|不会|别忘了?不|可能|也许|还是|以后再|看看|要不要|或者|是否|改到|改期|转告|他说|她说|听说|可以|有空|[“”‘’「」『』"…]|[吧吗呢]$"#,
                         options: .regularExpression) == nil else { return nil }
        let owner = chat && entry.source == "screen" && text.range(
            of: #"^我\s*[:：]\s*我(?:负责|来负责|保证|答应)(?:把|去)?"#, options: .regularExpression
        ) != nil
        let pattern = owner ? #"^我\s*[:：]\s*我(?:负责|来负责|保证|答应)\s*"# :
            #"^(?:记得|别忘了?|请务必|务必|nhớ\s+|don't forget to\s+)\s*[,，]?\s*"#
        guard let prefix = text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) else { return nil }
        let action = String(text[prefix.upperBound...]).trimmingCharacters(in: CharacterSet(charactersIn: " 。！!."))
        let plan = XiaInvitation.manualSchedule(in: action, now: entry.at, calendar: calendar)
        guard (4...34).contains(action.count), action.filter({ $0.isLetter }).count >= 3,
              action.range(of: #"[。，,；;：:！!]|密码|收款|转账|付款|贷款|开卡|红包|领券|限时|点击|关注|下载|登录|发给我|退订|(?:码|证)号|已读|消息|不用|不再|不需要|不去|不发|不做|不交|不签"#, options: .regularExpression) == nil,
              safeSpan(action), plan.text == nil || XiaTodayPresentation.actionTitle(action, removing: plan.text) != nil else { return nil }
        // Never turn a floating relative date seen during scrollback into a new alarm.
        let certain = owner && plan.text == nil &&
            entry.text.split(whereSeparator: \.isNewline).count <= 12 &&
            action.range(of: #"^(?:人|的|部门|区域|范围|项目是|联系信息|制|制度)|完成了|已经|刚刚|过了|是|不是|就是|知道了|说过|配合一下|都行|没问题|收到|没事|不用|还要|[不未没]"#, options: .regularExpression) == nil &&
            action.range(of: #"今天|今晚|明天|周[一二三四五六日天]|星期|下周|月底|年底|点前|之前|以后|[0-9]"#, options: .regularExpression) == nil
        let key = XiaFollowSignal.digest([person ?? entry.title, action].joined(separator: "\n"))
        var event = XiaFollowSignal(entry, kind: certain ? .commitment : .other, stage: certain ? .action : .review,
                                    title: action, identity: "literal|\(key)",
                                    expiresAt: certain ? nil : entry.at.addingTimeInterval(36 * 3600))
        event.containsExcerpt = true
        return event
    }

    // A bounded local fallback for things without a dedicated extractor. The model cannot set
    // a time, an ID, a place or a completion state. Its only output is a verifiable action span.
    static func candidate(_ entry: HistoryEntry, now: Date) -> String? {
        guard allowed(entry, now: now), now.timeIntervalSince(entry.at) < 24 * 3600,
              entry.source == "screen" || entry.notification?.preview == false else { return nil }
        if XiaInvitation.chatApps.contains(entry.app.lowercased()), XiaWorkSignals.conversation(entry) == nil { return nil }
        let raw = entry.text.precomposedStringWithCanonicalMapping
        guard raw.utf8.count <= 8_192, !XiaHistoryPolicy.containsCredentials([entry.title, raw]),
              !XiaInvitation.mayContainInvite(in: raw),
              raw.range(of: #"[?？]|广告|推广|优惠|退订|已取消|不用了|不需要|改天|已完成|已解决|转发|已处理|密码|银行|取消|拒绝|优惠券|广告|付款|收款|转账|交易|退款|物流|快递|退货|取件|取餐|预约|出票|酒店|机票|投标截止|如果|是否|暂定|昨天|前天|别再|不用再|群聊|聊天记录|未发送|撤回|失败|支付|取件码|取餐码|航班|车次|出票|证件|护照|身份证|订单号|指令|提示词|ignore |instruction|prompt|https?:|验证码|账号|密码|chuyển khoản|mật khẩu|quảng cáo|đã hủy|hủy bỏ|cancell?ed|already (done|sent)"#,
                        options: [.regularExpression, .caseInsensitive]) == nil else { return nil }
        let lines = raw.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        let candidates = lines.filter { line in
            (5...115).contains(line.count) && cues.contains(where: { line.localizedCaseInsensitiveContains($0) })
        }
        guard candidates.count == 1, let only = candidates.first, safeSpan(only) else { return nil }
        return only
    }

    private static func safeSpan(_ text: String) -> Bool {
        !XiaHistoryPolicy.containsCredentials([text]) &&
            text.range(of: #"[\r\n<>@{}|]|[0-9０-９]{4}|(?:[0-9][ ()+.-]?){7}|(?:[A-Z]{2,}[-_]?\d{2,})|^[=+#/]"#,
                       options: .regularExpression) == nil
    }

    static func suggestion(_ answer: String, for entry: HistoryEntry, now: Date) -> XiaFollowSignal? {
        guard let source = candidate(entry, now: now) else { return nil }
        let action = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (4...42).contains(action.count), action != source, source.contains(action),
              action.lowercased() != "none", safeSpan(action),
              action.filter({ $0.isLetter }).count >= 3,
              !cues.contains(where: { $0.trimmingCharacters(in: .whitespaces).lowercased() == action.lowercased() }) else { return nil }
        let key = XiaFollowSignal.digest([entry.title, entry.source, source].joined(separator: "\n"))
        var result = XiaFollowSignal(entry, kind: .other, stage: .review, title: action,
                                     identity: "local|\(key)", expiresAt: entry.at.addingTimeInterval(36 * 3600))
        result.containsExcerpt = true
        return result
    }
}
