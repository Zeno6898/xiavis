import SwiftUI

/// A local diagnostic. Only timestamps of stored rows are queried. No extra screen read.
struct XiaSourceActivity: View {
    @ObservedObject private var capture = HistoryCapture.shared
    @ObservedObject private var lock = HistoryLock.shared
    @Environment(\.scenePhase) private var phase
    @State private var latest: [String: Date] = [:]
    @State private var loaded = false

    var body: some View {
        List {
            Section {
                row("微信", id: "com.tencent.xin")
                row("Zalo", id: "vn.com.vng.zingalo")
            } footer: {
                Text("仅显示今天已存到本机的最新记录时间。页面可能只有菜单文字，通知也可能只有预览。这里无法确认是否读全了对话。")
            }
            Section {
                NavigationLink("管理 App 权限") { XiaHistoryPermissionsPage().settingsPage() }
            }
        }
        .navigationTitle("今天的采集记录")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: "\(capture.changes) \(phase) \(lock.canViewOnDevice)") { await refresh() }
        .refreshable { await refresh() }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            latest = [:]
            Task { await refresh() }
        }
    }

    private func row(_ name: String, id: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: name).font(.headline)
            LabeledContent("页面文字", value: status(key: id + "/screen", allowed: capture.enabled && capture.keeps(id)))
            LabeledContent("通知", value: status(key: id + "/notification", allowed: XiaHistoryPolicy.allows(.notification, app: id)))
        }
    }

    private func status(key: String, allowed: Bool) -> String {
        guard allowed else { return "未开启" }
        guard loaded, lock.canViewOnDevice, phase == .active else { return "检查中" }
        guard let date = latest[key], Calendar.current.isDateInToday(date) else { return "今天暂无记录" }
        return date.formatted(date: .omitted, time: .standard)
    }

    @MainActor private func refresh() async {
        guard phase == .active, lock.canViewOnDevice else { latest = [:]; loaded = false; return }
        let now = Date()
        let revision = HistoryCapture.accessRevision
        let snapshot = await HistoryStore.shared.chatActivity(from: Calendar.current.startOfDay(for: now), to: now)
        guard !Task.isCancelled, phase == .active, lock.canViewOnDevice, HistoryCapture.accessRevision == revision else { return }
        latest = snapshot
        loaded = true
    }
}
