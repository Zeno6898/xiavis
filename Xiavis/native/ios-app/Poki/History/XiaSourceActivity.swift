import SwiftUI

/// These rows use saved timestamps only. Opening one resolves its exact original on demand.
@MainActor
struct XiaChatActivityRows: View {
    let app: String
    let latest: [String: Date]?
    @ObservedObject private var capture = HistoryCapture.shared
    @State private var inventory = InstalledApps.shared
    @State private var showingConnection = false
    @State private var notificationGranted = false

    static func appName(_ app: String) -> String {
        switch app.lowercased() {
        case "com.tencent.xin": "微信"
        case "vn.com.vng.zingalo": "Zalo"
        default: HistoryNames.app(app)
        }
    }

    var body: some View {
        let screen = capture.enabled && capture.keeps(app)
        let notification = notificationGranted && XiaHistoryPolicy.allows(.notification, app: app)
        let problem = XiaCaptureStatus.connectionProblem(capture, availability: inventory.availability)
        Section {
            if !capture.enabled {
                NavigationLink {
                    XiaHistoryPermissionsPage().settingsPage()
                } label: {
                    LabeledContent("页面文字", value: capture.hasScreenSelection ? "读屏已暂停" : "读屏已关闭")
                }
            } else if screen, let problem, let latest, date("screen", in: latest) == nil {
                Button { showingConnection = true } label: {
                    LabeledContent("页面文字", value: problem)
                }
                .accessibilityHint("查看本地连接")
            } else {
                record("页面文字", kind: "screen", allowed: screen)
            }
            record("通知", kind: "notification", allowed: notification)
        } header: {
            Text("\(Self.appName(app)) · 今天").textCase(nil)
                .font(.subheadline.weight(.semibold)).foregroundStyle(XiaStyle.secondary)
        } footer: {
            if let latest {
                let hasScreen = screen && date("screen", in: latest) != nil
                let hasNotification = notification && date("notification", in: latest) != nil
                if hasScreen || hasNotification {
                    Text("点时间查看最后保存的文字，也可以直接加到待办。")
                }
                if screen && !hasScreen {
                    if problem != nil {
                        Text("点「页面文字」查看本地连接。")
                    } else if capture.held != nil {
                        Text(verbatim: XiaCaptureStatus.text(capture))
                    } else {
                        Text("打开具体聊天并停留片刻，回到这里会自动更新。")
                    }
                }
                if notification && !hasNotification {
                    Text("通知需要快捷指令转入，只开启权限不会自动收到。")
                }
            }
        }
        .listRowBackground(XiaStyle.paper)
        .listRowSeparatorTint(XiaStyle.hairline)
        .sheet(isPresented: $showingConnection) { XiaConnectionSheet() }
        .onAppear { notificationGranted = XiaHistoryPolicy.allows(.notification, app: app) }
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: RunLoop.main)) { _ in
            notificationGranted = XiaHistoryPolicy.allows(.notification, app: app)
        }
    }

    @ViewBuilder private func record(_ title: String, kind: String, allowed: Bool) -> some View {
        if !allowed {
            NavigationLink {
                if kind == "notification", let source = XiaCaptureCatalog.chats.first(where: { $0.id == app }) {
                    XiaSourceSettings(app: source, title: Self.appName(app)).settingsPage()
                } else {
                    XiaHistoryPermissionsPage().settingsPage()
                }
            } label: {
                LabeledContent(title, value: "未允许")
            }
        } else if let latest, let at = date(kind, in: latest) {
            NavigationLink {
                XiaEvidencePage(target: .latest(app: app, kind: kind, at: at))
            } label: {
                LabeledContent(title, value: at.formatted(date: .omitted, time: .standard))
                    .monospacedDigit()
            }
            .accessibilityIdentifier("history.latest.\(app).\(kind)")
        } else {
            LabeledContent(title, value: latest == nil ? "检查中" : "今天还没保存")
        }
    }

    private func date(_ kind: String, in snapshot: [String: Date]) -> Date? {
        guard let at = snapshot[app + "/" + kind], Calendar.current.isDateInToday(at) else { return nil }
        return at
    }
}

@MainActor
struct XiaSourceActivity: View {
    @ObservedObject private var capture = HistoryCapture.shared
    @ObservedObject private var lock = HistoryLock.shared
    @Environment(\.scenePhase) private var phase
    @State private var latest: [String: Date]?
    @State private var day = Calendar.current.startOfDay(for: .now)

    var body: some View {
        HistoryGate {
            List {
                XiaChatActivityRows(app: "com.tencent.xin", latest: latest)
                XiaChatActivityRows(app: "vn.com.vng.zingalo", latest: latest)
                NavigationLink("选择 App") { XiaHistoryPermissionsPage().settingsPage() }
            }
            .xiaInsetSettingsList()
            .refreshable { await refresh() }
        }
        .navigationTitle("今天的采集记录")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: "\(capture.changes) \(phase) \(lock.canViewOnDevice) \(day) \(HistoryCapture.accessRevision)") {
            await refresh()
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            day = Calendar.current.startOfDay(for: .now)
        }
    }

    private func refresh() async {
        guard phase == .active, lock.canViewOnDevice else { latest = nil; return }
        let revision = HistoryCapture.accessRevision
        if await XiaNotificationInbox.shared.drain() > 0 { capture.notificationHistoryChanged() }
        guard !Task.isCancelled, phase == .active, lock.canViewOnDevice else { return }
        let now = Date()
        let snapshot = await HistoryStore.shared.chatActivity(from: Calendar.current.startOfDay(for: now), to: now)
        guard !Task.isCancelled, phase == .active, lock.canViewOnDevice, HistoryCapture.accessRevision == revision else { return }
        latest = snapshot
    }
}
