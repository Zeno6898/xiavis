import SwiftUI

struct XiaHistoryPermissionsPage: View {
    @State private var apps: [InstalledApps.App] = []
    @State private var syncedAt: Date?
    @State private var current = false
    @State private var search = ""

    private var visible: [InstalledApps.App] {
        apps.filter { app in
            XiaHistoryPolicy.valid(app.id) && (search.isEmpty || app.id.localizedCaseInsensitiveContains(search)
                || (app.name ?? app.bundleName ?? "").localizedCaseInsensitiveContains(search))
        }.sorted { ($0.name ?? $0.id).localizedStandardCompare($1.name ?? $1.id) == .orderedAscending }
    }

    var body: some View {
        List {
            Section {
                if let syncedAt {
                    LabeledContent("上次同步", value: syncedAt.formatted(date: .abbreviated, time: .shortened))
                    if !current { Text("安装名单暂未更新").foregroundStyle(.secondary) }
                } else {
                    Text("等待读取手机安装名单").foregroundStyle(.secondary)
                }
                Button("刷新安装名单") { Task { await refresh() } }
            }
            Section {
                ForEach(visible, id: \.id) { app in
                    NavigationLink {
                        HistoryGate { XiaSourceSettings(app: app) }
                    } label: {
                        HStack(spacing: 12) {
                            AppIconView(app: app.id, size: 28)
                            Text(verbatim: app.name ?? app.bundleName ?? app.id)
                        }
                    }
                }
            }
        }
        .navigationTitle("App 权限")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search)
        .task { await refresh() }
    }

    private func refresh() async {
        if let inventory = await InstalledApps.shared.list() {
            apps = inventory.apps
            syncedAt = inventory.readAt
            current = inventory.fresh
        } else {
            let cache = InstalledApps.cacheFile
            if let data = try? Data(contentsOf: cache),
               let latest = try? JSONDecoder().decode([InstalledApps.App].self, from: data) {
                apps = latest
                syncedAt = (try? cache.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
                current = false
            }
        }
    }
}

private struct XiaSourceSettings: View {
    let app: InstalledApps.App

    @ObservedObject private var capture = HistoryCapture.shared
    @ObservedObject private var lock = HistoryLock.shared
    @ObservedObject private var originalAccess = XiaOriginalAccess.shared
    @State private var notifications = false
    @State private var summaries = false
    @State private var originals = false

    var body: some View {
        List {
            Section {
                Text(verbatim: app.id).textSelection(.enabled)
            }
            Section {
                Toggle("读页面", isOn: Binding(get: { capture.keeps(app.id) }, set: { allowed in
                    capture.listMode = .include
                    capture.included.removeAll { $0.caseInsensitiveCompare(app.id) == .orderedSame }
                    if allowed { capture.included.append(app.id) }
                }))
                Toggle("收通知", isOn: $notifications)
            } footer: {
                Text("通知由 iOS 27 快捷指令送入。来源请使用上方 Bundle Identifier。")
            }
            Section {
                Toggle("允许 Nora 查摘要", isOn: $summaries)
                Toggle("允许 Nora 取原文", isOn: $originals)
                if let window = originalAccess.window, window.app == app.id.lowercased() {
                    LabeledContent("原文临时授权至", value: window.expiresAt.formatted(date: .omitted, time: .shortened))
                    Button("结束临时授权", role: .destructive) { originalAccess.revoke(app: app.id) }
                } else if originals {
                    Button("临时授权 Nora 查询原文 10 分钟") {
                        Task { await originalAccess.authorize(app: app.id) }
                    }
                    .disabled(lock.asking)
                }
            } footer: {
                Text("临时授权后可切到同一部 iPhone 上的 ChatGPT 查询此 App 的原文。锁屏、到期或关掉原文权限会撤销授权，原文仍经过分享审核。")
            }
            Section {
                Button("删除此 App 的记录", role: .destructive) {
                    Task {
                        guard await lock.confirm("删除此 App 的记录") else { return }
                        await capture.clearApp(app.id)
                    }
                }
            }
        }
        .navigationTitle(app.name ?? app.bundleName ?? app.id)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            notifications = XiaHistoryPolicy.allows(.notification, app: app.id)
            summaries = XiaHistoryPolicy.allows(.summary, app: app.id)
            originals = XiaHistoryPolicy.allows(.original, app: app.id)
        }
        .onChange(of: notifications) { _, value in
            XiaHistoryPolicy.set(.notification, app: app.id, allowed: value)
            if !value { Task { await XiaNotificationInbox.shared.discard(app: app.id) } }
        }
        .onChange(of: summaries) { _, value in XiaHistoryPolicy.set(.summary, app: app.id, allowed: value) }
        .onChange(of: originals) { _, value in XiaHistoryPolicy.set(.original, app: app.id, allowed: value) }
    }
}
