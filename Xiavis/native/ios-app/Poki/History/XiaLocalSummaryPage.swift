import SwiftUI

/// Equal facts can come from different chats. Fold the display only, keeping every exact source.
struct XiaSummaryGroup: Identifiable {
    let latest: XiaIndexedHistory
    let lines: [String]
    var earlier: [XiaIndexedHistory] = []
    var id: Int64 { latest.id }

    static func grouped(_ rows: [XiaIndexedHistory], calendar: Calendar = .current) -> [Self] {
        var result: [Self] = []
        let ordered = rows.sorted { $0.at == $1.at ? $0.id > $1.id : $0.at > $1.at }
        for row in ordered {
            if let index = result.firstIndex(where: {
                let other = $0.latest
                return other.at.timeIntervalSince(row.at) <= 300 && other.app == row.app &&
                    other.source == row.source && other.preview == row.preview &&
                    other.facts == row.facts && calendar.isDate(other.at, inSameDayAs: row.at)
            }) {
                result[index].earlier.append(row)
            } else if result.count < 30 {
                let lines = summaryLines(row.facts)
                if !lines.isEmpty { result.append(Self(latest: row, lines: lines)) }
            }
        }
        return result
    }

    /// Fetch another page only while duplicate facts are crowding out distinct summaries.
    /// Keep the local on-screen read bounded, and never pass a page cursor to another filter.
    @MainActor
    static func recent(calendar: Calendar = .current,
                       fetch: (Int64, Int) async -> [XiaIndexedHistory]) async -> [Self] {
        let pageSize = 120
        var cursor = Int64.max
        var loaded: [XiaIndexedHistory] = []
        var result: [Self] = []
        for _ in 0..<4 {
            guard !Task.isCancelled else { return [] }
            let page = await fetch(cursor, pageSize)
            guard !Task.isCancelled else { return [] }
            guard let last = page.last, last.id < cursor else { break }
            loaded.append(contentsOf: page)
            result = grouped(loaded, calendar: calendar)
            if result.count >= 30 || page.count < pageSize { break }
            cursor = last.id
        }
        return result
    }

    static func source(_ row: XiaIndexedHistory) -> XiaTodayEvidence {
        row.source == "notification"
            ? .notification(entryID: row.id, appBundleID: row.app, at: row.at)
            : .history(entryID: row.id, appBundleID: row.app, at: row.at)
    }

    /// The extractor writes one contiguous set of fields per invitation. Never combine
    /// the time from one invitation with the location of the next.
    static func summaryLines(_ facts: XiaHistoryFacts) -> [String] {
        let labels = [
            "order_number": "订单号", "pickup_number": "取餐码", "train_number": "车次",
            "flight_number": "航班", "terminal": "航站楼", "check_in_counter": "值机柜台",
            "boarding_gate": "登机口", "deadline": "截止"
        ]
        var topics = facts.topics
        var details: [String] = []
        var lines: [String] = []
        var appointment: [String: String] = [:]
        func appendAppointment() {
            guard !appointment.isEmpty else { return }
            let exact = appointment["appointment_due_at"].flatMap { try? Date.ISO8601FormatStyle().parse($0) }
            let originalTime = appointment["appointment_time"].map { "「\($0)」" }
            let time = exact?.formatted(date: .abbreviated, time: .shortened) ?? originalTime
            let place = appointment["appointment_place"]
            let address = appointment["appointment_address"]
            let parts = [time, appointment["appointment_type"], place, address == place ? nil : address]
            let line = parts.compactMap { $0 }.joined(separator: " · ")
            if !line.isEmpty { lines.append(line) }
            appointment.removeAll()
        }
        for field in facts.fields {
            if field.kind == "appointment_type" { appendAppointment() }
            guard !field.value.isEmpty else { continue }
            if field.kind.hasPrefix("appointment_") {
                appointment[field.kind] = field.value
                if field.kind == "appointment_type" { topics.removeAll { $0 == field.value } }
            } else {
                let label = labels[field.kind] ?? "详情"
                topics.removeAll { $0 == label || ($0 == "取餐" && field.kind == "pickup_number") }
                details.append("\(label) \(field.value)")
            }
        }
        appendAppointment()
        if facts.leads.contains("可能有待发送的文件") { topics.removeAll { $0 == "发文件" } }
        let other = topics + details + facts.leads
        if !other.isEmpty { lines.append(other.joined(separator: " · ")) }
        return lines
    }
}

@MainActor
struct XiaLocalSummaryPage: View {
    @Environment(\.scenePhase) private var phase
    @ObservedObject private var capture = HistoryCapture.shared
    @ObservedObject private var lock = HistoryLock.shared
    @State private var store = XiaTodayStore.shared
    @State private var groups: [XiaSummaryGroup] = []
    @State private var latest: [String: Date]?
    @State private var loaded = false
    @State private var filter = ""
    @State private var selected: XiaTodayItem?
    @State private var reviewing: XiaInvitation?
    @State private var day = Calendar.current.startOfDay(for: .now)

    var body: some View {
        HistoryGate {
            List {
                Section {
                    Picker("来源应用", selection: $filter) {
                        Text("全部").tag("")
                        Text("微信").tag("com.tencent.xin")
                        Text("Zalo").tag("vn.com.vng.zingalo")
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(XiaStyle.paper)
                    if filter.isEmpty {
                        NavigationLink("查看微信与 Zalo 今天保存的文字") { XiaSourceActivity() }
                            .foregroundStyle(XiaStyle.ink)
                            .listRowBackground(XiaStyle.paper)
                    }
                }
                if !filter.isEmpty {
                    XiaChatActivityRows(app: filter, latest: latest)
                }
                if !loaded {
                    ProgressView("正在读取本地摘要")
                } else if groups.isEmpty {
                    Section {
                        Label("近 7 天没有提取到要点", systemImage: "text.alignleft")
                            .font(.headline)
                        if filter.isEmpty {
                            Text("选择微信或 Zalo，查看今天有没有保存文字、哪些来源还没开启。")
                        } else if hasTextToday {
                            Text("今天已保存文字，但没有识别出要点。可能只读到了菜单或普通聊天。")
                        } else if !capture.enabled || !capture.keeps(filter) {
                            Text("点「页面文字」检查读屏设置。通知可单独开启。")
                        } else {
                            Text("今天还没保存到可查看的文字。读到邀约、车次或订单等内容后，这里会显示要点。")
                        }
                    }
                } else {
                    ForEach(groups) { group in
                        Section {
                            summary(group)
                            links(group)
                        } header: {
                            if group.id == groups.first?.id {
                                Text("近 7 天 · 最多 30 组要点 · 点按核对原文")
                                    .foregroundStyle(XiaStyle.secondary)
                            }
                        }
                        .listRowBackground(XiaStyle.paper)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(XiaStyle.canvas)
            .tint(XiaStyle.accent)
            .refreshable { await load() }
        }
        .navigationTitle("本地摘要")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: filter) { _, _ in clear() }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            day = Calendar.current.startOfDay(for: .now)
        }
        .task(id: "\(capture.changes) \(lock.canViewOnDevice) \(phase) \(filter) \(day) \(HistoryCapture.accessRevision)") {
            await load()
        }
        .sheet(item: $selected) { XiaTodayDetail(itemID: $0.id) }
        .sheet(item: $reviewing) { XiaTodayQuickAdd(reviewing: $0) }
    }

    private var hasTextToday: Bool {
        guard let latest else { return false }
        return (capture.enabled && capture.keeps(filter) &&
                latest[filter + "/screen"].map { Calendar.current.isDateInToday($0) } == true) ||
               (XiaHistoryPolicy.allows(.notification, app: filter) &&
                latest[filter + "/notification"].map { Calendar.current.isDateInToday($0) } == true)
    }

    @ViewBuilder private func summary(_ group: XiaSummaryGroup) -> some View {
        let row = group.latest
        let source = XiaSummaryGroup.source(row)
        let kind = row.source == "notification" ? (row.preview ? "通知预览" : "通知") : "页面文字"
        let stamp = row.at.formatted(date: .abbreviated, time: .shortened)
        let origin = Text("\(XiaChatActivityRows.appName(row.app)) · \(kind)")
            .font(.caption.weight(.medium))
            .foregroundStyle(XiaStyle.secondary)
        let time = Text(stamp)
            .font(.caption.monospacedDigit())
            .foregroundStyle(XiaStyle.secondary)
        let label = VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    origin.fixedSize()
                    Spacer(minLength: 0)
                    time.fixedSize()
                }
                VStack(alignment: .leading, spacing: 3) { origin; time }
            }
            ForEach(Array(group.lines.enumerated()), id: \.offset) { index, line in
                Text(verbatim: line)
                    .font(index == 0 ? .body.weight(.medium) : .subheadline)
                    .foregroundStyle(index == 0 ? XiaStyle.ink : XiaStyle.secondary)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 5)
        .multilineTextAlignment(.leading)
        if XiaInvitationRefresh.collectionAllowed(source) {
            NavigationLink {
                XiaEvidencePage(target: .record(source))
            } label: {
                label
            }
            .accessibilityHint("核对原文或添加待办")
            .accessibilityIdentifier("history.summary.\(row.id)")
            if !group.earlier.isEmpty {
                DisclosureGroup("另有 \(group.earlier.count) 条相同要点") {
                    ForEach(group.earlier, id: \.id) { earlier in
                        let time = earlier.at.formatted(date: .omitted, time: .standard)
                        XiaEvidenceLink(evidence: XiaSummaryGroup.source(earlier),
                                        label: "核对原文 · \(time)", showStamp: false, showRelated: true)
                    }
                }
                .font(.subheadline)
                .lineLimit(nil)
            }
        } else {
            // Revocation also hides the extracted text that used to remain in this row.
            NavigationLink {
                XiaHistoryPermissionsPage().settingsPage()
            } label: {
                VStack(alignment: .leading, spacing: 5) {
                    origin
                    Text("来源已关闭，前往选择 App")
                        .font(.subheadline).foregroundStyle(XiaStyle.accent)
                }
            }
        }
    }

    @ViewBuilder private func links(_ group: XiaSummaryGroup) -> some View {
        let sources = ([group.latest] + group.earlier).map(XiaSummaryGroup.source)
        ForEach(store.items.filter { item in
            !item.inactive(at: .now) && XiaTodayCommand.visible(item) && sources.contains(where: { item.references($0) })
        }) { item in
            Button { selected = item } label: {
                if item.needsReview || item.awaitingProgress {
                    XiaHistoryStatusLine(title: item.historyTitle, kind: item.needsReview ? .review : .waiting)
                } else {
                    Label(item.historyTitle, systemImage: item.cancelled ? "xmark.circle" : item.isCompleted ? "checkmark.circle" : "checklist")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(item.isCompleted ? XiaStyle.secondary : XiaStyle.accent)
                        .multilineTextAlignment(.leading)
                }
            }
        }
        ForEach(store.invitations.filter {
            sources.contains($0.evidence) && $0.expiresAt > .now && XiaInvitationRefresh.sourceAllowed($0.evidence)
        }) { invitation in
            Button { reviewing = invitation } label: {
                XiaHistoryStatusLine(title: "待确认 · \(invitation.title)", kind: .review)
            }
        }
    }

    private func clear() {
        groups = []
        latest = nil
        loaded = false
    }

    private func load() async {
        guard phase == .active, lock.canViewOnDevice else { clear(); return }
        let requested = filter
        let revision = HistoryCapture.accessRevision
        let history = HistoryStore.shared
        if await XiaNotificationInbox.shared.drain() > 0 { capture.notificationHistoryChanged() }
        guard !Task.isCancelled, phase == .active, lock.canViewOnDevice, requested == filter else { return }
        let now = Date()
        let since = Calendar.current.date(byAdding: .day, value: -7, to: now) ?? now
        let apps: Set<String>
        let snapshot: [String: Date]?
        if requested.isEmpty {
            apps = await history.recentSourceIDs(since: since)
            snapshot = nil
        } else {
            apps = [requested]
            snapshot = await history.chatActivity(from: Calendar.current.startOfDay(for: now), to: now)
        }
        let result = await XiaSummaryGroup.recent { cursor, size in
            guard phase == .active, lock.canViewOnDevice, requested == filter,
                  revision == HistoryCapture.accessRevision else { return [] }
            return await history.indexedHistory(from: since, to: now.addingTimeInterval(1),
                                                before: cursor, apps: apps, query: "", limit: size, onlyWithFacts: true)
        }
        guard lock.canViewOnDevice, phase == .active, requested == filter,
              revision == HistoryCapture.accessRevision, !Task.isCancelled else { return }
        groups = result
        latest = snapshot
        loaded = true
    }
}
