import Foundation

/// Parse a single utterance at a time. The device owner viewing a message is not
/// necessarily its author. Never let an unattributed "I" close a commitment.
enum XiaWorkSignals {
    static let hints = [
        "报价", "报表", "图纸", "清单", "合同", "投标", "标书", "截标", "方案", "预算", "报告", "资料", "文件", "发票",
        "回复", "回电", "回电话", "打电话", "báo giá", "bản vẽ", "bảng khối lượng", "boq", "hợp đồng", "dự thầu",
        "đóng thầu", "báo cáo", "hồ sơ", "tài liệu", "hóa đơn", "hoá đơn", "phản hồi", "trả lời", "gọi lại"
    ]

    private enum Speaker { case owner, contact, unknown }
    private enum Operation: String {
        case send = "发", submit = "提交", check = "核对", revise = "修改", respond = "回复", call = "回电"
        var noun: String { self == .send ? "发送" : rawValue }
    }
    private struct Work {
        let operation: Operation
        let object: String
        let request: Bool
        let deadline: Bool
        var explicitActor: Bool = true
        let status: XiaFollowSignal.Stage?
    }

    private static let subjects = [
        ("投标文件", #"投标文件|投标书|标书|投标|截标|hồsơdựthầu|đóngthầu"#),
        ("报价", #"报价(?:单|表|书|文件)?|(?:bảng)?báogiá"#),
        ("图纸", #"图纸|bảnvẽ"#),
        ("工程量清单", #"工程量清单|bảngkhốilượng|boq"#),
        ("清单", "清单"), ("预算", "预算"), ("报表", "报表"), ("方案", "方案"),
        ("合同", "合同|hợpđồng"), ("报告", "报告|báocáo"), ("资料", "资料|tàiliệu"),
        ("文件", "文件|hồsơ"), ("发票", "发票|hóađơn|hoáđơn")
    ]
    private static let chatList = #"群聊|群组|群組|群$|\(\s*\d+\+?\s*\)$|^nhóm\b|\d+\s*(?:人|thành viên)|聊天记录|聊天列表|服务通知|公众号|订阅号|文件传输助手"#
    private static let unsafe = #"转发|引用|撤回|聊天记录|历史消息|昨天|前天|上周|上星期|护照|身份证|银行卡|密钥|密码|账号|验证码|chuyển tiếp|trích dẫn|hôm qua|tuần trước|mật khẩu|hộ chiếu|căn cước|\b(?:otp|password)\b|https?://"#
    private static let ambiguous = #"[?？“”‘’「」『』"…]|\.{2,}|(?:如果|假如|是否|可能|暂定|或者|考虑|大概|左右|大约|推测|提醒过|问一下|说|要不要|还没|暂缓|无须|无法|失败|无需|不能|不要|取消不了|拒绝|仍未|未发|未交|没发|没交|不确定|周末)|[吗么呢吧]$|\b(?:chưa|đừng|không thể|không gửi|nếu|hay là|có thể|dự kiến|nghe nói|tầm|khoảng)\b"#
    private static let absolute = #"(?:(?:20\d\d[-./年])?\d{1,2}(?:月\d{1,2}[日号]|[-./]\d{1,2}(?:/\d{4})?)|\d{1,2}\s*tháng\s*\d{1,2})"#

    static func read(_ entry: HistoryEntry, now: Date, calendar: Calendar = .current) -> [XiaFollowSignal] {
        guard entry.by == nil, entry.source == "screen" || entry.source == "notification",
              entry.source != "notification" || entry.notification?.preview == false,
              entry.at <= now.addingTimeInterval(60), entry.text.utf8.count <= 64_000 else { return [] }
        let parts: [String?] = [entry.title, entry.text, entry.notification?.sender, entry.notification?.conversation,
                                entry.notification?.subtitle]
        let fields = parts.compactMap { $0 }
        guard !XiaHistoryPolicy.containsCredentials(fields),
              !fields.contains(where: { has(unsafe, $0) }) else { return [] }

        let chat = XiaInvitation.chatApps.contains(entry.app.lowercased())
        let contact = chat ? conversation(entry) : nil
        guard !chat || contact != nil else { return [] }
        // Standalone non-chat forms need a named project, a submission status and a
        // schedule or final outcome. A general text snippet is insufficient.
        var lines = entry.text.split(whereSeparator: \.isNewline)
            .map { normalize(String($0)) }.filter { !$0.isEmpty }
        // A form's own project label may qualify its adjacent status. Do not
        // carry that label into another line, another form or a chat conversation.
        if !chat, lines.count == 2, has(#"^项目(?:名称)?\s*:\s*[\p{Han}A-Za-z0-9]{2,12}项目$"#, lines[0]),
           let divider = lines[0].firstIndex(of: ":"), !lines[1].contains("项目") {
            lines = [String(lines[0][lines[0].index(after: divider)...]) + lines[1]]
        }
        guard !lines.isEmpty, lines.count <= 120,
              !lines.contains(where: { has(#"^(?:我:|me:|tôi:)?\s*(?:不用了|先别发|算了|取消了|不发了|改天|先暂停|đừng gửi nữa|thôi nhé)[。.！! ]*$"#, $0) })
        else { return [] }
        var results: [XiaFollowSignal] = []
        for raw in lines {
            var line = raw
            var speaker: Speaker = .unknown
            if let contact {
                if entry.source == "notification" { speaker = .contact }
                if take(#"^(?:我|me|tôi)\s*:\s*"#, from: &line) {
                    guard entry.source == "screen" else { return [] }
                    speaker = .owner
                } else if take("^" + NSRegularExpression.escapedPattern(for: contact) + #"\s*:\s*"#, from: &line) {
                    speaker = .contact
                } else if has(#"^[\p{L}][\p{L} ._-]{0,28}\s*:(?!\d)"#, line) {
                    // Another byline on the screen may be a group or a quoted exchange.
                    return []
                }
            }
            guard line.count <= 180, !line.contains("§"), !line.contains("¤"), !has(ambiguous, line) else { continue }
            let lower = line.lowercased()
            guard hints.contains(where: { lower.contains($0) }),
                  let result = signal(line, speaker: speaker, contact: contact, entry: entry,
                                      now: now, calendar: calendar) else { continue }
            if !results.contains(result) { results.append(result) }
        }
        // Without message timestamps, two different statuses on one scrollback cannot
        // establish which is current. Never infer a transition from their visual order.
        return results.filter { candidate in
            results.filter { $0.identity == candidate.identity }.count == 1
        }
    }

    static func conversation(_ entry: HistoryEntry) -> String? {
        let labels: [String?] = [entry.notification?.conversation, entry.notification?.sender, entry.title]
        let candidates = labels.compactMap { $0 }.map(normalize).filter { !XiaChatBoundary.isGenericTitle($0) }
        guard let first = candidates.first, (1...32).contains(first.count),
              first.contains(where: \.isLetter), !has(chatList, first),
              !has(#"[\n\r|:@/]|[0-9]{6}"#, first),
              candidates.allSatisfy({ $0.lowercased() == first.lowercased() }) else { return nil }
        return first
    }

    private static func signal(_ original: String, speaker: Speaker, contact: String?,
                               entry: HistoryEntry, now: Date, calendar: Calendar) -> XiaFollowSignal? {
        let plan = XiaInvitation.manualSchedule(in: original, now: entry.at, calendar: calendar)
        let reliable = (entry.source == "notification" && entry.notification?.timeBasis == .systemReported) ||
            has(absolute, original)
        var phrase = original.lowercased()
        if let text = plan.text {
            for part in text.lowercased().split(whereSeparator: \.isWhitespace) {
                guard let span = phrase.range(of: String(part)) else { return nil }
                phrase.replaceSubrange(span, with: "¤")
            }
        }
        let timed = plan.text != nil
        var place: String?
        for (name, pattern) in [
            ("办公室", #"(?:回到?|到达?|进)办公室(?:后|时|了)?|(?:về|đến)\s+văn phòng"#),
            ("工地", #"(?:回到?|到达?|进)工地(?:后|时|了)?|(?:về|đến)\s+công trường"#),
            ("项目部", #"(?:回到?|到达?|进)项目部(?:后|时|了)?"#),
            ("公司", #"(?:回到?|到达?|进)公司(?:后|时|了)?"#)
        ] {
            if let range = phrase.range(of: pattern, options: .regularExpression) {
                guard place == nil else { return nil }
                place = name
                phrase.removeSubrange(range)
            }
        }
        var body = phrase.filter { !$0.isWhitespace && !"，,。.!！".contains($0) }
        if timed {
            body = body.replacingOccurrences(of: #"(?:在|于|trước|vào|lúc)?¤+(?:之前|前)?"#, with: "", options: .regularExpression)
        }
        guard var work = parse(body, timed: timed, hasPlace: place != nil) else { return nil }
        if contact == nil {
            guard work.object.contains("项目"), work.deadline || work.status != nil,
                  work.operation == .submit || work.operation == .send else { return nil }
            if work.operation == .send {
                work = Work(operation: .submit, object: work.object, request: false, deadline: true, status: work.status)
            }
        }
        let day = reliable ? plan.day : nil
        // A delayed read of a notification must not move “tomorrow” forward another day.
        let anchor = calendar.startOfDay(for: entry.at)
        let due = reliable ? plan.text.flatMap { XiaInvitation.manualDueDate(in: $0, now: anchor, calendar: calendar) } : nil
        let isFinal = work.status == .finished || work.status == .cancelled
        if !isFinal {
            if let due, due <= now { return nil }
            if let day {
                guard day >= calendar.startOfDay(for: now),
                      day.timeIntervalSince(now) < 180 * 86_400 else { return nil }
            } else if now.timeIntervalSince(entry.at) > 2 * 86_400 { return nil }
        }

        let waiting = speaker == .contact && !work.request && !work.deadline ||
                      speaker == .owner && work.request
        let unclear = contact != nil && (speaker == .unknown || (speaker == .contact && !work.explicitActor))
        if unclear && (isFinal || work.status == .changed) { return nil }
        if isFinal && work.object.isEmpty { return nil }
        let shiftNeedsDate = work.status == .changed && day == nil
        let review = unclear || shiftNeedsDate
        let kind: XiaFollowSignal.Kind
        if unclear { kind = .other }
        else if waiting { kind = .waiting }
        else if work.deadline { kind = .deadline }
        else { kind = work.request ? .request : .commitment }
        let stage: XiaFollowSignal.Stage = review ? .review : (work.status ?? (waiting ? .waiting : .action))
        let title: String
        let action = work.operation.rawValue + work.object
        if unclear, let contact {
            title = "与\(contact)核对\(work.object)\(work.operation.noun)安排"
        } else if waiting, let contact {
            title = "等 \(contact) " + action
        } else if let contact, work.operation == .send {
            title = "给\(contact)发" + work.object
        } else if let contact, work.operation == .respond || work.operation == .call {
            title = work.operation.rawValue + contact + (work.object.isEmpty ? "" : "的" + work.object)
        } else {
            title = action
        }
        func identity(_ side: String) -> String {
            ["work", contact?.lowercased() ?? "", side, work.operation.rawValue, work.object.lowercased()].joined(separator: "|")
        }
        let key = identity(unclear ? "unknown" : waiting ? "in" : "out")
        let expiry = review ? entry.at.addingTimeInterval(2 * 86_400) : nil
        guard expiry.map({ $0 > now }) ?? true else { return nil }
        var result = XiaFollowSignal(entry, kind: kind, stage: stage, title: title, identity: key,
                                     timeText: plan.text, day: day, dueAt: review || isFinal ? nil : due,
                                     place: review || isFinal || waiting ? nil : place, expiresAt: expiry)
        if unclear, let contact {
            let own: String
            switch work.operation {
            case .send: own = "给\(contact)发" + work.object
            case .respond, .call: own = work.operation.rawValue + contact + (work.object.isEmpty ? "" : "的" + work.object)
            default: own = action
            }
            result.direction = .init(actionKey: XiaFollowSignal.scopedKey(app: entry.app, identity: identity("out")),
                                     actionTitle: own,
                                     waitingKey: XiaFollowSignal.scopedKey(app: entry.app, identity: identity("in")),
                                     waitingTitle: "等 \(contact) " + action)
        }
        return result
    }

    private static func parse(_ text: String, timed: Bool, hasPlace: Bool) -> Work? {
        var line = text
        let asked = take(#"^(?:请你|请|麻烦你|麻烦|劳烦|vuilòng|nhờ(?:anh|chị|bạn|em)|xin(?:anh|chị|bạn))"#, from: &line)
        let personal = take(#"^(?:我|tôi|mình)"#, from: &line)
        guard !(asked && personal) else { return nil }
        let explicit = take(#"^(?:会|来|负责|答应|保证|将要|sẽ)"#, from: &line)
        let toMe = has(#"给我|回复我|chotôi|chomình"#, line)
        let toYou = has(#"给你|给您|回复你|回复您|cho(?:bạn|anh|chị|em)"#, line)
        guard !(personal && toMe), !(asked && toYou), !(toMe && toYou) else { return nil }
        let received = take(#"^(?:已(?:经)?收到你发的|收到你的|đãnhậnđược)"#, from: &line)
        let request = asked || toMe || received
        line = line.replacingOccurrences(of: #"给[我你您]|cho(?:tôi|mình|bạn|anh|chị|em)"#, with: "", options: .regularExpression)
        let cancelled = take(#"^(?:不用再?|不必再?|khôngcần)"#, from: &line)
        let sent = take(#"^(?:已经|已|đã)"#, from: &line)
        _ = take(#"^(?:把|将)"#, from: &line)

        var object = ""
        let tender = has(#"截标|投标截止|đóngthầu"#, line)
        for (topic, pattern) in subjects {
            guard let range = line.range(of: pattern, options: .regularExpression) else { continue }
            object = topic
            line.replaceSubrange(range, with: "§")
            break
        }
        if line.contains("项目") {
            // Never use the full message as a title or an identity.
            guard let project = line.range(of: #"[\p{Han}A-Za-z0-9]{2,16}项目(?=的?§)"#, options: .regularExpression) else { return nil }
            var name = String(line[project])
            var verb = ""
            if let start = name.range(of: #"^(?:已(?:经)?)?(?:发送|提交|核对|复核|修改|回复|发|交)"#, options: .regularExpression) {
                verb = String(name[start])
                name.removeSubrange(start)
            }
            guard (4...18).contains(name.count), !has(#"不|别|没|未|我|请|想|再|给|取消|是否|已经|需要|项目项目"#, name) else { return nil }
            object = name + object
            line.replaceSubrange(project, with: verb)
            line = line.replacingOccurrences(of: "的§", with: "§")
        }
        if object.contains("项目"), line == "§已取消", !personal, !request {
            let op: Operation = object.hasSuffix("报价") ? .send : .submit
            return Work(operation: op, object: object, request: false, deadline: true, status: .cancelled)
        }
        if has(#"^(?:§(?:的)?(?:截止(?:时间|日期)?|最晚提交时间|提交期限)|(?:提交|发送)§(?:的)?截止(?:时间|日期)?|hạn(?:nộp|gửi)§|§(?:时间|日期)?)(?::|为|是|là)?(?:改到|延至|推迟到|改为|延期到|调整为|dờisang|chuyểnsang)?$"#, line),
           timed && (tender || has(#"截止|期限|最晚提交|hạn|改到|延至|推迟到|改为|延期到|调整为|dờisang|chuyểnsang"#, line)) {
            let changed = has(#"改到|延至|推迟到|改为|延期到|调整为|dờisang|chuyểnsang"#, line)
            guard !(asked || personal || explicit || sent || cancelled || received) else { return nil }
            let op: Operation = object.hasSuffix("报价") && !line.contains("提交") ? .send : .submit
            return Work(operation: op, object: object, request: false, deadline: true, status: changed ? .changed : nil)
        }
        let suffixCancelled = take(#"(?<=§)(?:不用再?|不必再?)"#, from: &line)
        let stop = cancelled || suffixCancelled
        let suffixSent = take(#"(?:已经|已|đã)(?=发|提|交|核对|复核|修改|回复|gửi|nộp|kiểmtra|sửa|trảlời)"#, from: &line)
        let finished = sent || suffixSent || received
        guard !(finished && stop), !(finished && (explicit || asked || hasPlace)) else { return nil }
        if stop || finished {
            _ = take(#"(?:了|rồi|nữa)$"#, from: &line)
        }
        if received {
            guard line == "§", !object.isEmpty else { return nil }
            return Work(operation: .send, object: object, request: true, deadline: false, status: .finished)
        }
        guard timed || hasPlace || finished || stop || explicit ||
              (personal && toYou) || request else { return nil }

        let op: Operation
        switch line {
        case "§发", "§发送", "发送§", "发§", "gửi§", "§gửi": op = .send
        case "§交", "§提交", "提交§", "交§", "nộp§", "§nộp": op = .submit
        case "核对§", "检查§", "复核§", "审核§", "核对一下§", "§核对", "§复核", "kiểmtra§", "đốichiếu§": op = .check
        case "修订§", "修改§", "改好§", "§修改", "sửa§", "chỉnhsửa§": op = .revise
        case "回复", "回复§", "§回复", "回复我", "回复你", "回复您", "trảlời", "phảnhồi", "trảlời§", "phảnhồi§": op = .respond
        case "回电话", "回电", "打电话", "gọilại": op = .call
        default: return nil
        }
        guard !object.isEmpty || op == .respond || op == .call else { return nil }
        return Work(operation: op, object: object, request: request || stop, deadline: false,
                    explicitActor: request || stop || personal || toYou || explicit,
                    status: stop ? .cancelled : finished ? .finished : nil)
    }

    private static func normalize(_ value: String) -> String {
        value.precomposedStringWithCanonicalMapping.folding(options: .widthInsensitive, locale: nil)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func has(_ pattern: String, _ text: String) -> Bool {
        text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    private static func take(_ pattern: String, from text: inout String) -> Bool {
        guard let span = text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) else { return false }
        text.removeSubrange(span)
        return true
    }
}
