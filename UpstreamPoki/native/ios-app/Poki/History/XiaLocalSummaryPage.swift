import SwiftUI

struct XiaLocalSummaryPage: View {
    @ObservedObject private var capture = HistoryCapture.shared
    @ObservedObject private var lock = HistoryLock.shared
    @State private var rows: [XiaIndexedHistory] = []
    @State private var loaded = false

    var body: some View {
        HistoryGate {
            Group {
                if !loaded {
                    ProgressView("正在读取本地摘要")
                } else if rows.isEmpty {
                    ContentUnavailableView("最近 7 天没有摘要", systemImage: "text.alignleft",
                                           description: Text("新采集记录里识别到的时间、地点等信息会显示在这里。"))
                } else {
                    List(rows, id: \.id) { row in
                        summary(row)
                    }
                    .listStyle(.insetGrouped)
                }
            }
        }
        .navigationTitle("本地摘要")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: "\(capture.changes) \(lock.canViewOnDevice)") { await load() }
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
        guard lock.canViewOnDevice else {
            rows = []
            loaded = false
            return
        }
        let now = Date()
        let since = Calendar.current.date(byAdding: .day, value: -7, to: now) ?? now
        let store = HistoryStore.shared
        let observedApps = await store.apps()
        let apps = Set(observedApps.map { $0.lowercased() })
        let indexed = await store.indexedHistory(from: since, to: now.addingTimeInterval(1),
                                                before: .max, apps: apps, query: "", limit: 120)
        guard lock.canViewOnDevice, !Task.isCancelled else { return }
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
