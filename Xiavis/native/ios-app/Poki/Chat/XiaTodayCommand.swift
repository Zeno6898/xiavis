import Foundation

enum XiaTodayCommand {
    enum Focus: Equatable {
        case waiting, pickups, priority, commitments, conflicts, todayConflict, tomorrowConflict, checkBack

        func items(_ agenda: XiaTodayAgenda) -> [XiaTodayItem] {
            switch self {
            case .waiting: agenda.waiting
            case .pickups: agenda.pickups
            case .priority: agenda.priorities
            case .commitments: agenda.commitments
            case .conflicts: agenda.conflict
            case .todayConflict: agenda.conflictsToday
            case .tomorrowConflict: agenda.conflictsTomorrow
            case .checkBack: agenda.checkBack
            }
        }

        func summary(_ agenda: XiaTodayAgenda) -> String {
            let count = items(agenda).count
            switch self {
            case .waiting: return count == 0 ? "暂无等待中的事" : "有 \(count) 件事在等进展"
            case .pickups: return count == 0 ? "暂无待取的物品" : "还有 \(count) 件待取"
            case .priority:
                if count == 0 { return "今天暂无要处理的待办" }
                return agenda.priorityReason.map { "建议先看这件 · " + $0 } ?? "按时间看看今天的安排"
            case .commitments: return count == 0 ? "暂无未完成的承诺" : "还有 \(count) 件答应过的事"
            case .checkBack: return count == 0 ? "暂无已到约定时间的跟进" : "有 \(count) 件事已到约定时间，暂未看到结果"
            case .conflicts, .todayConflict, .tomorrowConflict:
                let range = self == .todayConflict ? "今天" : self == .tomorrowConflict ? "明天" : "今明两天"
                return count == 0 ? range + "没发现时间靠近的待办" : "这两件事相隔不到半小时"
            }
        }
    }

    enum Intent: Equatable {
        case today, trips, focus(Focus), add(String), missingTitle
    }

    /// Keep the receipt free of names and ticket details. The view resolves IDs with live permissions.
    struct Reply: Equatable {
        enum Kind: Equatable { case today, trips, focus(Focus), created, existing, problem }

        let kind: Kind
        let message: String
        let voiceSummary: String
        let itemID: UUID?
        var tripID: UUID?
        var isError: Bool { kind == .problem }

        @MainActor var spoken: String {
            if case .focus(let focus) = kind {
                let store = XiaTodayStore.shared
                let agenda = XiaTodayAgenda(items: store.items.filter { XiaTodayCommand.visible($0) },
                                            now: .now, visits: store.visits)
                let answer = focus.summary(agenda)
                let items = focus.items(agenda)
                if focus == .waiting, !agenda.checkBack.isEmpty {
                    return answer + "。其中 \(agenda.checkBack.count) 件已过约定时间，还没看到结果。"
                }
                if focus == .pickups, !items.isEmpty {
                    let meals = items.filter { $0.follow?.kind == .pickup }.count
                    return answer + "。\(meals) 份餐饮，\(items.count - meals) 件快递。"
                }
                if focus == .priority, let first = items.first, let due = first.dueAt {
                    let when = XiaTodayPresentation.timeLabel(dueAt: due, day: first.scheduleDay, wording: first.scheduleText)
                    return answer + "。" + (when ?? "") + "，" + (first.follow?.kind.label ?? "有一件待办") + "。"
                }
                return answer
            }
            guard let tripID else { return voiceSummary }
            guard let plan = XiaTravelStore.shared.plans.first(where: { $0.id == tripID }),
                  plan.ticket.sourceAllowed, plan.destinationSeenAt == nil,
                  (plan.departureAt ?? .distantFuture) > .now, !plan.isPast(at: .now) else { return "暂无可用的行程。" }
            return "\(voiceSummary)。下一趟出发时间，\(plan.departureSummary)。"
        }
    }

    private static let separators = CharacterSet.whitespacesAndNewlines.union(.init(charactersIn: "，,：:"))
    private static let endMarks = CharacterSet.whitespacesAndNewlines.union(.init(charactersIn: "。！!?？."))

    static func recognizes(_ text: String) -> Bool { intent(text) != nil }

    /// Only consume a direct request. A reported conversation, a question about a feature,
    /// and a plain sentence mentioning a plan must never become writes.
    static func intent(_ text: String) -> Intent? {
        let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let bare = line.trimmingCharacters(in: endMarks)
        let query = bare.lowercased().filter { !$0.isWhitespace && $0 != "，" && $0 != "," }
        switch query {
        case "我在等谁回复", "我还在等谁回复", "我在等谁", "谁还没回我", "还有谁没回我", "还有谁没回复", "我在等什么", "等进展", "哪些事在等进展", "有什么在等进展":
            return .focus(.waiting)
        case "今天先做什么", "今天先做什么好", "我今天先做什么", "我今天应该先做什么", "先做什么", "现在先做什么", "今天先处理什么", "今天最要紧的事", "下一件事是什么":
            return .focus(.priority)
        case "还有什么没取", "我还有什么没取", "有什么要取的", "有什么快递要取", "有哪些待取件", "待取件", "有什么要取", "还有什么要取", "还有哪些没取":
            return .focus(.pickups)
        case "我答应了谁什么", "我答应谁什么", "我答应过什么", "我答应了什么", "我答应了哪些事", "我答应过谁", "我还有哪些承诺":
            return .focus(.commitments)
        case "有什么要跟进", "有什么该跟进的", "我该催谁", "哪些事该跟进了", "今天要跟进什么":
            return .focus(.checkBack)
        case "今天有冲突吗", "今天时间冲突吗", "今天有没有时间冲突": return .focus(.todayConflict)
        case "明天有冲突吗", "明天时间冲突吗", "明天有没有时间冲突": return .focus(.tomorrowConflict)
        case "时间有冲突吗", "有没有时间冲突", "哪些安排冲突了":
            return .focus(.conflicts)
        default: break
        }
        let trips = #"^(?:请)?(?:帮我|给我)?(?:查看|查一下|看看|列出|说说)?(?:我的|我)?(?:下一趟行程|下一班车|下一趟车|下次出行|待出行|行程|车票|机票|高铁票|几号出发|几点出发|什么时候出发|什么时候起飞|几点起飞|下趟行程)(?:有哪些|是什么|是几号|是几点|呢)?$"#
        if query.range(of: trips, options: .regularExpression) != nil { return .trips }
        let list = #"^(?:请)?(?:帮我|给我)?(?:查看|查一下|看看|列出|说说|读一下)?(?:我|我的)?(?:今日|今天)(?:我|我的)?还?(?:有(?:哪些|什么|啥|多少|几件|几个)?)?(?:待办(?:事项)?|安排|任务|要做的事|事情?)(?:有哪些|有什么|有几件|是什么|吗|呢)?$"#
        if query.range(of: list, options: .regularExpression) != nil ||
            ["今天要做什么", "我今天要做什么", "今天还要做什么", "今天需要做什么", "今天要干什么", "我的待办", "查看待办",
             "today'stasks", "today'stodos"].contains(query) {
            return .today
        }
        guard !line.contains("？"), !line.contains("?") else { return nil }
        let prefix = #"^(?:请\s*)?(?:(?:帮我|给我)?(?:添加|新增|加|记|新建)(?:一?个|一?条)?待办(?:事项)?|(?:帮我|给我)?提醒(?:一下)?我(?:一下)?|(?:帮我|给我)记(?:一下|下|个事|一件事)|add a to-?do:|remind me (?:to )?)"#
        var title: String
        if let start = bare.range(of: prefix, options: [.regularExpression, .caseInsensitive]) {
            title = String(bare[start.upperBound...]).trimmingCharacters(in: separators)
        } else if let marker = bare.range(of: "提醒我"), marker.lowerBound != bare.startIndex {
            // Accept “明天上午九点提醒我交报价”, never “他说要提醒我交报价”.
            let when = String(bare[..<marker.lowerBound]).trimmingCharacters(in: separators)
            guard when.count <= 24,
                  let recognized = XiaInvitation.manualSchedule(in: when).text,
                  key(when) == key(recognized) else { return nil }
            let action = bare[marker.upperBound...].trimmingCharacters(in: separators)
            title = action.isEmpty ? "" : when + String(action)
        } else {
            return nil
        }
        guard (1...280).contains(title.count) else { return .missingTitle }
        let question = #"^(?:怎么|如何|为什么|什么意思|是什么意思|是什么|有哪些|这个功能|的功能|功能|是否|可以吗|了吗|有什么|要不要|的是谁|这句话|这几个字|是什么时候|是哪天|是什么时间|几点了)|(?:吗|么|呢|是不是|好不好|可不可以|怎么办|怎么用)$"#
        guard title.range(of: question, options: .regularExpression) == nil else { return nil }
        if let schedule = XiaInvitation.manualSchedule(in: title).text, key(title) == key(schedule) {
            return .missingTitle
        }
        return .add(title)
    }

    @MainActor
    static func handle(_ text: String) -> Reply? {
        guard let command = intent(text) else { return nil }
        return perform(command)
    }

    /// In the dedicated local microphone, a short, unambiguous timed plan can stand on its
    /// own. General chat and live conversation still require an explicit request to write.
    static func voiceIntent(_ text: String) -> Intent? {
        if let command = intent(text) { return command }
        guard !text.contains("?"), !text.contains("？"), !text.contains("\n") else { return nil }
        let line = text.trimmingCharacters(in: endMarks)
        guard line.count <= 80,
              line.range(of: #"^(?:今晚|明晚|今天|明天|后天|明早|今早)"#, options: .regularExpression) != nil,
              line.range(of: #"不|没|别|取消|改到|能否|可以|可能|要不要|怎么|是否|为什么|如果|说|谁|暂定|哪个|哪里|或者|几点"#,
                         options: .regularExpression) == nil else { return nil }
        let timing = XiaInvitation.manualSchedule(in: line)
        guard timing.day != nil, let action = XiaTodayPresentation.actionTitle(line, removing: timing.text) else { return nil }
        let compact = key(action)
        let direct = #"^(?:[交发]报价(?:单)?|提交(?:报价|报告|资料|文件)|开会|回电话|(?:给[\p{Han}A-Za-z]{1,8})?打电话|(?:(?:和|跟|请)[\p{Han}A-Za-z]{1,8})?(?:在[\p{Han}A-Za-z]{2,16}(?:餐厅|酒家|饭店))?(?:吃饭|吃晚饭|吃午饭|见面))$"#
        guard compact.range(of: direct, options: .regularExpression) != nil else { return nil }
        return .add(line)
    }

    @MainActor
    static func handleVoice(_ text: String) -> Reply? {
        guard let command = voiceIntent(text) else { return nil }
        return perform(command)
    }

    /// Called only after the owner taps “记为待办” on a transcript.
    @MainActor
    static func saveDraft(_ text: String) -> Reply {
        let title = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return perform((1...280).contains(title.count) ? .add(title) : .missingTitle)
    }

    @MainActor
    private static func perform(_ command: Intent) -> Reply {
        let reply = apply(command, to: .shared)
        if reply.kind == .created,
           let item = XiaTodayStore.shared.items.first(where: { $0.id == reply.itemID }),
           item.dueAt != nil {
            Task { @MainActor in await XiaTodayLifecycle.shared.requestReminderAuthorization() }
        }
        return reply
    }

    @MainActor
    static func apply(_ intent: Intent, to store: XiaTodayStore, now: Date = .now,
                      calendar: Calendar = .current) -> Reply {
        let unavailable = Reply(kind: .problem, message: "暂时无法访问待办，请稍后再试。",
                                voiceSummary: "暂时无法访问待办。", itemID: nil)
        switch intent {
        case .trips:
            let travel = XiaTravelStore.shared
            travel.reloadIfNeeded()
            guard travel.loadError == nil else {
                return Reply(kind: .problem, message: "暂时无法访问行程，请稍后再试。",
                             voiceSummary: "暂时无法访问行程。", itemID: nil)
            }
            let plans = upcoming(travel.plans, now: now)
            let summary = tripSummary(count: plans.count)
            return Reply(kind: .trips, message: summary, voiceSummary: summary, itemID: nil, tripID: plans.first?.id)
        case .focus(let focus):
            store.reloadIfNeeded()
            guard store.loadError == nil else { return unavailable }
            let agenda = XiaTodayAgenda(items: store.items.filter { visible($0) }, now: now, calendar: calendar, visits: store.visits)
            let summary = focus.summary(agenda)
            return Reply(kind: .focus(focus), message: summary, voiceSummary: summary, itemID: nil)
        case .today:
            store.reloadIfNeeded()
            guard store.loadError == nil else { return unavailable }
            let agenda = XiaTodayAgenda(items: store.items.filter { visible($0) }, now: now, calendar: calendar)
            let summary = todaySummary(agenda)
            return Reply(kind: .today, message: summary, voiceSummary: summary, itemID: nil)
        case .add(let title):
            store.reloadIfNeeded()
            guard store.loadError == nil else { return unavailable }
            let plan = XiaInvitation.manualSchedule(in: title, now: now, calendar: calendar)
            let due = XiaInvitation.manualDueDate(in: title, now: now, calendar: calendar)
            let normalized = key(title)
            let action = key(XiaTodayPresentation.actionTitle(title, removing: plan.text) ?? title)
            let existing = store.items.first { item in
                guard !item.isCompleted, !item.needsReview, !item.awaitingProgress, !item.inactive(at: now),
                      item.dueAt == due, item.scheduleDay == plan.day,
                      visible(item) else { return false }
                // Dictation may write 九点 where the keyboard sent 9点.
                if due != nil, key(XiaTodayPresentation.actionTitle(for: item)) == action { return true }
                guard key(item.title) == normalized else { return false }
                // A repeated request for an undated chore can be a new chore on another day.
                return plan.day != nil || calendar.isDate(item.createdAt, inSameDayAs: now)
            }
            if let existing {
                return Reply(kind: .existing, message: "已在待办中",
                             voiceSummary: "这件事已经在待办里了。", itemID: existing.id)
            }
            do {
                // Carry one explicit restaurant/address into the same detail and map view as a
                // screen-derived dinner. Date and timer still come solely from the owner's request.
                let matches = XiaInvitation.summaries(title: "", text: title, observedAt: now,
                                                       fromNotification: false, reliableRelativeDate: true,
                                                       calendar: calendar)
                let meeting = matches.count == 1 ? matches.first : nil
                let details = XiaTodayDetails(scheduleDay: plan.day, scheduleText: plan.text,
                                              invitationPlace: meeting?.place, address: meeting?.address)
                let item = try store.add(title: title, dueAt: due, details: details)
                let spoken = due == nil ? "已记入待办，未设置定时提醒。" : "已记入待办。"
                return Reply(kind: .created, message: "已记入待办", voiceSummary: spoken, itemID: item.id)
            } catch {
                return unavailable
            }
        case .missingTitle:
            return Reply(kind: .problem, message: "请写 1 到 280 个字，比如「提醒我明天上午 9 点交报价」。",
                         voiceSummary: "还没记下，请补充待办内容。", itemID: nil)
        }
    }

    static func tripSummary(count: Int) -> String {
        count == 0 ? "暂无待出行的行程" : "有 \(count) 趟行程待出发"
    }

    static func todaySummary(_ agenda: XiaTodayAgenda) -> String {
        let count = agenda.today.count
        let late = agenda.overdue.count
        var summary = count == 0 ? "今天暂无待办" : "今天还有 \(count) 件待办"
        if late > 0 { summary += "，另有 \(late) 件已逾期" }
        return summary
    }

    @MainActor
    static func visible(_ item: XiaTodayItem) -> Bool {
        item.allEvidence.allSatisfy {
            XiaInvitationRefresh.collectionAllowed($0)
        }
    }

    @MainActor
    static func upcoming(_ plans: [XiaTravelPlan], now: Date) -> [XiaTravelPlan] {
        XiaTravelStore.upcoming(plans, now: now)
    }

    static func headline(_ item: XiaTodayItem, calendar: Calendar = .current) -> String {
        let time = XiaTodayPresentation.timeLabel(dueAt: item.dueAt, day: item.scheduleDay,
                                                  wording: item.scheduleText, calendar: calendar)
        let label = XiaTodayPresentation.headline(XiaTodayPresentation.actionTitle(for: item), time: time,
                                                  unverified: item.scheduleDateUnverified)
        if item.follow != nil, let venue = item.invitationPlace, !label.contains(venue) { return label + " · " + venue }
        return label
    }

    private static func key(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .widthInsensitive], locale: nil).filter {
            !$0.isWhitespace && $0 != "," && $0 != "，"
        }
    }
}
