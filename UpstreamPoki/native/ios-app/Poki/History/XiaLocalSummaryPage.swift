import SwiftUI

@MainActor
struct XiaLocalSummaryPage: View {
    @Environment(\.scenePhase) private var phase
    @ObservedObject private var capture = HistoryCapture.shared
    @ObservedObject private var lock = HistoryLock.shared
    @State private var store = XiaTodayStore.shared
    @State private var rows: [XiaIndexedHistory] = []
    @State private var loaded = false
    @State private var filter = ""
    @State private var selected: XiaTodayItem?
    @State private var reviewing: XiaInvitation?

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
                    NavigationLink("查看今天实际保存的文字") { XiaSourceActivity() }
                } footer: {
                    Text("最近 7 天内提取到的要点，最多显示 30 条。只读到菜单或没识别出要点时，仍可核对已保存的文字。")
                }
                if !loaded {
                    ProgressView("正在读取本地摘要")
                } else if rows.isEmpty {
                    ContentUnavailableView("最近 7 天没有匹配的摘要", systemImage: "text.alignleft")
                } else {
                    ForEach(rows, id: \.id) { row in
                        Section {
                            summary(row)
                            links(row)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .refreshable { await load() }
        }
        .navigationTitle("本地摘要")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: filter) { _, _ in rows = []; loaded = false }
        .task(id: "\(capture.changes) \(lock.canViewOnDevice) \(phase) \(filter) \(HistoryCapture.accessRevision)") {
            await load()
        }
        .sheet(item: $selected) { XiaTodayDetail(itemID: $0.id) }
        .sheet(item: $reviewing) { XiaTodayQuickAdd(reviewing: $0) }
    }

    @ViewBuilder private func links(_ row: XiaIndexedHistory) -> some View {
        let source: XiaTodayEvidence = row.source == "notification"
            ? .notification(entryID: row.id, appBundleID: row.app, at: row.at)
            : .history(entryID: row.id, appBundleID: row.app, at: row.at)
        XiaEvidenceLink(evidence: source, label: row.preview ? "核对通知预览" : "核对原文", showStamp: false, showRelated: true)
        ForEach(store.items.filter { $0.references(source) }) { item in
            Button { selected = item } label: {
                Label(item.title, systemImage: item.isCompleted ? "checkmark.circle" : "checklist")
            }
        }
        ForEach(store.invitations.filter {
            $0.evidence == source && $0.expiresAt > .now && XiaInvitationRefresh.sourceAllowed($0.evidence)
        }) { invitation in
            Button("待确认 · \(invitation.title)") { reviewing = invitation }
        }
    }

    private func summary(_ row: XiaIndexedHistory) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(HistoryNames.app(row.app)).font(.subheadline.weight(.semibold))
                Text(row.source == "notification" ? (row.preview ? "通知预览" : "通知") : "读屏")
                    .foregroundStyle(.secondary)
                Spacer()
                Text(row.at.formatted(date: .abbreviated, time: .shortened))
                    .foregroundStyle(.secondary)
            }
            .font(.caption)
            if !row.facts.topics.isEmpty {
                Text(row.facts.topics.joined(separator: "、")).font(.headline)
            }
            ForEach(Array(row.facts.fields.enumerated()), id: \.offset) { _, field in
                if field.kind != "appointment_type" {
                    LabeledContent(Self.label(for: field.kind)) {
                        Text(Self.text(for: field)).textSelection(.enabled)
                    }
                    .font(.subheadline)
                }
            }
            ForEach(row.facts.leads, id: \.self) { lead in
                Text(lead).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 5)
    }

    private func load() async {
        guard phase == .active, lock.canViewOnDevice else {
            rows = []
            loaded = false
            return
        }
        let now = Date()
        let since = Calendar.current.date(byAdding: .day, value: -7, to: now) ?? now
        let store = HistoryStore.shared
        if await XiaNotificationInbox.shared.drain() > 0 { capture.notificationHistoryChanged() }
        let requested = filter
        let revision = HistoryCapture.accessRevision
        let apps: Set<String>
        if requested.isEmpty {
            let observedApps = await store.apps()
            apps = Set(observedApps.map { $0.lowercased() })
        } else {
            apps = [requested]
        }
        let indexed = await store.indexedHistory(from: since, to: now.addingTimeInterval(1),
                                                before: .max, apps: apps, query: "", limit: 120, onlyWithFacts: true)
        guard lock.canViewOnDevice, phase == .active, requested == filter,
              revision == HistoryCapture.accessRevision, !Task.isCancelled else { return }
        rows = Array(indexed.filter { !$0.facts.topics.isEmpty || !$0.facts.fields.isEmpty || !$0.facts.leads.isEmpty }.prefix(30))
        loaded = true
    }

    private static func label(for kind: String) -> String {
        switch kind {
        case "appointment_time": "消息里的时间"
        case "appointment_due_at": "具体时间"
        case "appointment_place": "地点"
        case "appointment_address": "地址"
        case "order_number": "订单号"
        case "pickup_number": "取餐码"
        case "train_number": "车次"
        case "flight_number": "航班号"
        case "terminal": "航站楼"
        case "check_in_counter": "值机柜台"
        case "boarding_gate": "登机口"
        case "deadline": "截止时间"
        default: "详情"
        }
    }

    private static func text(for field: XiaHistoryFacts.Field) -> String {
        guard field.kind == "appointment_due_at",
              let date = try? Date.ISO8601FormatStyle().parse(field.value) else { return field.value }
        return date.formatted(date: .abbreviated, time: .shortened)
    }
}
