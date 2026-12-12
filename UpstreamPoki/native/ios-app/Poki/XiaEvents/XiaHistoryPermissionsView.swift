import SwiftUI

struct XiaHistoryPermissionsPage: View {
    @Environment(\.openURL) private var openURL
    @State private var inventory = InstalledApps.shared
    @State private var notificationSources: Set<String> = []
    @State private var typedBundleID = ""
    @State private var search = ""

    // These are permission shortcuts, independent of the optional installed-app inventory.
    private var chatSettings: [InstalledApps.App] {
        [
            InstalledApps.App(id: "com.tencent.xin", name: "微信", bundleName: "WeChat"),
            InstalledApps.App(id: "vn.com.vng.zingalo", name: "Zalo", bundleName: "Zalo")
        ].filter { app in
            search.isEmpty || [app.id, app.name ?? "", app.bundleName ?? ""].contains {
                $0.localizedCaseInsensitiveContains(search)
            }
        }
    }

    private var visible: [InstalledApps.App] {
        var apps = inventory.inventory?.apps ?? []
        let listed = Set(apps.map { $0.id.lowercased() })
        apps += notificationSources.subtracting(listed).map {
            InstalledApps.App(id: $0, name: nil, bundleName: nil)
        }
        return apps.filter { app in
            !XiaInvitation.chatApps.contains(app.id.lowercased()) &&
            XiaHistoryPolicy.valid(app.id) && (search.isEmpty || app.id.localizedCaseInsensitiveContains(search)
                || (app.name ?? app.bundleName ?? "").localizedCaseInsensitiveContains(search))
        }.sorted { ($0.name ?? $0.id).localizedStandardCompare($1.name ?? $1.id) == .orderedAscending }
    }

    private var manualSource: String { typedBundleID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }

    private var listStatus: String {
        switch inventory.availability {
        case .checking: return "正在检查本地连接"
        case .offline: return "本地连接未连通"
        case .notPaired: return "此 iPhone 尚未配对"
        case .pairingFailed: return "设备配对需要修复"
        case .ready:
            if inventory.isReading { return "正在读取安装名单" }
            if inventory.lastProblem != nil { return "安装名单读取失败，请重试" }
            guard let list = inventory.inventory else { return "尚未读取安装名单" }
            if list.fresh { return "已读取 \(list.apps.count) 个 App" }
            return "已显示上次读取的 App"
        }
    }

    var body: some View {
        List {
            Section {
                Text(verbatim: listStatus).foregroundStyle(.secondary)
                if let list = inventory.inventory {
                    LabeledContent("上次成功读取", value: list.readAt.formatted(date: .abbreviated, time: .shortened))
                }
                if inventory.availability == .ready {
                    Button("刷新安装名单") { Task { _ = await inventory.list(force: true) } }
                        .disabled(inventory.isReading)
                } else if let url = URL(string: "xiaminger://connection") {
                    Button("打开本地连接") { openURL(url) }
                }
            }
            if !chatSettings.isEmpty {
                Section {
                    ForEach(chatSettings, id: \.id) { app in
                        NavigationLink {
                            XiaSourceSettings(app: app)
                        } label: {
                            Text(verbatim: app.name ?? app.id)
                        }
                    }
                } header: {
                    Text("聊天来源")
                } footer: {
                    Text("安装名单没读全时也可配置。这里的入口不表示已经安装或开启采集。")
                }
            }
            Section {
                ForEach(visible, id: \.id) { app in
                    NavigationLink {
                        XiaSourceSettings(app: app)
                    } label: {
                        HStack(spacing: 12) {
                            AppIconView(app: app.id, size: 28)
                            Text(verbatim: app.name ?? app.bundleName ?? app.id)
                        }
                    }
                }
            }
            Section {
                TextField("来源 App 的 Bundle ID", text: $typedBundleID)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("允许此来源收通知") {
                    XiaHistoryPolicy.set(.notification, app: manualSource, allowed: true)
                    notificationSources = XiaHistoryPolicy.allowedApps(.notification)
                    typedBundleID = ""
                }
                .disabled(!XiaHistoryPolicy.valid(manualSource))
            } header: {
                Text("手动授权通知来源")
            } footer: {
                Text("在 iOS 27 的快捷指令选「收到通知」，添加「保存通知到 xiavis」，并传入通知来源的 Bundle ID。安装名单不可用时，可在这里直接授权该标识。")
            }
        }
        .navigationTitle("App 权限")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search)
        .onAppear { notificationSources = XiaHistoryPolicy.allowedApps(.notification) }
        .task(id: inventory.availability) {
            if inventory.availability == .ready { _ = await inventory.list() }
        }
    }
}

private struct XiaSourceSettings: View {
    let app: InstalledApps.App

    @ObservedObject private var capture = HistoryCapture.shared
    @ObservedObject private var originalAccess = XiaOriginalAccess.shared
    @State private var notifications = false
    @State private var summaries = false
    @State private var originals = false
    @State private var deleting = false
    @State private var authorization: Task<Void, Never>?
    @State private var authorizationFailed = false

    var body: some View {
        List {
            Section {
                Text(verbatim: app.id).textSelection(.enabled)
            }
            Section {
                if !capture.enabled {
                    Text("读屏总开关已关闭。可先选择来源，再到「感知 → 读屏设置」开启。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Toggle("读页面", isOn: Binding(get: { capture.keeps(app.id) }, set: { allowed in
                    guard allowed != capture.keeps(app.id) else { return }
                    switch (capture.listMode, allowed) {
                    case (.include, true): capture.included.append(app.id)
                    case (.include, false): capture.included.removeAll { $0.caseInsensitiveCompare(app.id) == .orderedSame }
                    case (.exclude, true): capture.excluded.removeAll { $0.caseInsensitiveCompare(app.id) == .orderedSame }
                    case (.exclude, false): capture.excluded.append(app.id)
                    }
                    XiaInvitationRefresh.shared.schedule()
                }))
                Toggle("收通知", isOn: $notifications)
            } footer: {
                Text("通知由 iOS 27 快捷指令送入。来源请使用上方 Bundle Identifier。")
            }
            Section {
                Toggle("允许外部智能体查摘要", isOn: $summaries)
                Toggle("允许外部智能体取原文", isOn: $originals)
                if let window = originalAccess.window, window.app == app.id.lowercased() {
                    LabeledContent("原文临时授权至", value: window.expiresAt.formatted(date: .omitted, time: .shortened))
                    Button("结束临时授权", role: .destructive) { originalAccess.revoke(app: app.id) }
                } else if originals {
                    Button("验证身份并授权读取原文 10 分钟") {
                        let target = app.id
                        authorizationFailed = false
                        authorization = Task { @MainActor in
                            let granted = await originalAccess.authorize(app: target)
                            guard !Task.isCancelled else { return }
                            authorizationFailed = !granted
                            authorization = nil
                        }
                    }
                    .disabled(originalAccess.isAuthorizing || authorization != nil || deleting)
                    if authorizationFailed {
                        Text("未获得临时授权。请保持手机解锁，检查权限后重试。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            } footer: {
                Text("通过系统身份验证后，已连接的外部智能体可临时读取这一个 App 的原文。切换 App 后授权继续有效，锁屏、到期或关掉原文权限会撤销授权。")
            }
            Section {
                Button("删除此 App 的全部记录", role: .destructive) {
                    guard HistoryLock.shared.canViewOnDevice, !deleting else { return }
                    deleting = true
                    Task {
                        await capture.clearApp(app.id)
                        deleting = false
                    }
                }
                .disabled(deleting || !HistoryLock.shared.canViewOnDevice)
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
            XiaInvitationRefresh.shared.schedule()
            if !value { Task { await XiaNotificationInbox.shared.discard(app: app.id) } }
        }
        .onChange(of: summaries) { _, value in XiaHistoryPolicy.set(.summary, app: app.id, allowed: value) }
        .onChange(of: originals) { _, value in
            if !value { cancelAuthorization() }
            XiaHistoryPolicy.set(.original, app: app.id, allowed: value)
        }
        .onDisappear { cancelAuthorization() }
    }

    private func cancelAuthorization() {
        authorization?.cancel()
        authorization = nil
        authorizationFailed = false
    }
}
