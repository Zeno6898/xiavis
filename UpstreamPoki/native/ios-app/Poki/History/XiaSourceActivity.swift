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
            row("微信", id: "com.tencent.xin")
            row("Zalo", id: "vn.com.vng.zingalo")
            Section {
                NavigationLink("管理 App 权限") { XiaHistoryPermissionsPage().settingsPage() }
            } footer: {
                Text("点时间核对今天最后一次保存的内容。页面可能只有菜单文字，通知也可能只有预览。")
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
        Section(name) {
            if capture.enabled {
                record("页面文字", app: id, kind: "screen", allowed: capture.keeps(id))
            } else {
                LabeledContent("页面文字", value: "读屏总开关已关闭")
            }
            record("通知", app: id, kind: "notification", allowed: XiaHistoryPolicy.allows(.notification, app: id))
        }
    }

    @ViewBuilder private func record(_ title: String, app: String, kind: String, allowed: Bool) -> some View {
        let key = app + "/" + kind
        let value = status(key: key, allowed: allowed)
        if allowed, loaded, phase == .active, lock.canViewOnDevice,
           let date = latest[key], Calendar.current.isDateInToday(date) {
            NavigationLink {
                XiaEvidencePage(target: .latest(app: app, kind: kind, at: date))
            } label: {
                LabeledContent(title, value: value)
            }
        } else {
            LabeledContent(title, value: value)
        }
    }

    private func status(key: String, allowed: Bool) -> String {
        guard allowed else { return "此来源未授权" }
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
