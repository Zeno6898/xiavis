import SwiftUI

// Backtape's page (issue 356): the library of tiles (BacktapeLibrary.swift) behind the lock, with
// recording and settings in the bar. This file holds the grouping the tiles are built from, the
// page itself and Backtape Settings.

// MARK: Grouping

/// A stretch of the timeline: a part of a day, or a block of 10 minutes.
struct HistorySpan: Identifiable, Hashable {
    let start: Date
    let end: Date
    /// Newest first, with only the start of each text.
    let entries: [HistoryEntry]
    var id: Date { start }

    /// Apps used in it, the most read first.
    var apps: [String] {
        var counts: [String: Int] = [:]
        for entry in entries where !entry.app.isEmpty { counts[entry.app, default: 0] += 1 }
        return counts.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.map(\.key)
    }

    @MainActor var title: String {
        let names = apps.prefix(3).map(HistoryNames.app)
        return names.isEmpty ? AppLocalization.text("Screen Text") : names.joined(separator: ", ")
    }

    var summary: String {
        XiaHistoryFacts.extract(entries.prefix(14).flatMap { [$0.title, $0.text] }).topics.joined(separator: "、")
    }
}

@MainActor
enum HistoryNames {
    static func app(_ id: String) -> String { HistoryAppNames.name(id) }

    static func status(_ status: HistoryCapture.Status) -> String {
        switch status {
        case .off: "Off"
        case .waiting: "Waiting to Read"
        case .reading: "Reading"
        case .finished: "Finished"
        case .stopped: "Stopped"
        case .locked: "iPhone Locked"
        case .task: "Waiting for an Agent's Task"
        case .noConnection: "No Local Connection"
        case .notPaired: "Not Paired"
        case .paused: "Paused, Waiting to Resume"
        }
    }

    static func record(_ kind: String) -> String {
        if let status = HistoryCapture.Status(rawValue: kind) { return self.status(status) }
        switch kind {
        case "leftOut": return "Left Out an App"
        case "cleared": return "History Cleared"
        case "dropped": return "Reading Dropped"
        case "shared": return "Answer Shared With Poki's Model"
        case "notShared": return "Answer Not Shared"
        default: return kind
        }
    }
}

// MARK: The page

struct HistoryPage: View {
    var asSenses = true
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @ObservedObject private var capture = HistoryCapture.shared
    @ObservedObject private var lock = HistoryLock.shared
    @State private var layout = BacktapeLayout()
    @State private var loaded = false

    private var readStatus: String {
        if capture.enabled && capture.hasScreenSelection && (model.pairingPath == nil || model.pairingTrouble != nil) {
            return "等待设备配对"
        }
        return XiaCaptureStatus.text(capture)
    }

    var body: some View {
        HistoryGate {
            Group {
                if layout.isEmpty {
                    List {
                        if loaded {
                            Text("还没有记录。已授权的页面和通知会显示在这里。")
                                .foregroundStyle(.secondary)
                        }
                    }
                } else {
                    BacktapeLibrary(layout: layout)
                }
            }
            .safeAreaInset(edge: .top) {
                if asSenses {
                    VStack(alignment: .leading, spacing: 7) {
                        HStack {
                            Text(verbatim: readStatus).font(.subheadline.weight(.medium))
                            Spacer(minLength: 8)
                            NavigationLink("选择 App") {
                                XiaHistoryPermissionsPage().settingsPage()
                            }
                            .font(.subheadline.weight(.medium))
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("senses.selectApps")
                        }
                        if capture.enabled, capture.hasScreenSelection, capture.nativeReadState == .waiting,
                           (capture.held == .noConnection || !model.loopback.isWorking || model.pairingPath == nil || model.pairingTrouble != nil),
                           let url = URL(string: "xiaminger://connection") {
                            Button("打开本地连接") { openURL(url) }
                        }
                        if let saved = capture.lastKept, capture.enabled {
                            Text("最近保存页面 \(saved.formatted(date: .abbreviated, time: .shortened))")
                                .foregroundStyle(.secondary)
                        } else if capture.enabled && capture.hasScreenSelection && capture.nativeReadState == .connected {
                            Text("请切到已选 App，打开要记录的具体页面。")
                                .foregroundStyle(.secondary)
                        }
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 20) { historyLinks }
                            VStack(alignment: .leading, spacing: 6) { historyLinks }
                        }
                    }
                    .font(.footnote)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal)
                    .padding(.vertical, 8)
                    .background(.regularMaterial)
                }
            }
        }
        .navigationTitle("感知")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if asSenses {
                ToolbarItemGroup(placement: .primaryAction) {
                    NavigationLink {
                        ScreenHistorySettingsView().settingsPage()
                    } label: {
                        Label("读屏设置", systemImage: "gearshape")
                    }
                    .accessibilityIdentifier("senses.settings")
                }
            }
        }
        .task(id: "\(capture.changes) \(lock.canViewOnDevice)") { await load() }
    }

    @ViewBuilder private var historyLinks: some View {
        NavigationLink {
            XiaLocalSummaryPage()
        } label: {
            Label("本地摘要", systemImage: "text.alignleft")
        }
        .accessibilityIdentifier("senses.summaries")
        NavigationLink {
            XiaSourceActivity()
        } label: {
            Label("微信与 Zalo", systemImage: "clock.badge.checkmark")
        }
        .accessibilityIdentifier("senses.chatActivity")
    }

    private func load() async {
        guard lock.canViewOnDevice else { layout = BacktapeLayout(); loaded = false; return }
        await XiaNotificationInbox.shared.drain()
        await capture.tidy()
        let entries = await HistoryStore.shared.recent()
        guard lock.canViewOnDevice, !Task.isCancelled else { return }
        layout = BacktapeLayout.build(entries)
        loaded = true
    }
}

// MARK: Settings

/// Recording, storage and optional connection recovery settings.
struct ScreenHistorySettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @ObservedObject private var capture = HistoryCapture.shared
    @State private var size: (entries: Int, bytes: Int64, hasContent: Bool) = (0, 0, false)
    @State private var clearingInProgress = false
    @State private var cleared = 0
    @State private var confirmingClear = false

    /// Only while Screen History is on: off, the switch above already says so.
    private var recordingStatus: String {
        XiaCaptureStatus.text(capture)
    }

    var body: some View {
        List {
            Section {
                NavigationLink {
                    XiaHistoryPermissionsPage().settingsPage()
                } label: {
                    SettingsRow(title: "选择 App", symbol: "slider.horizontal.3")
                }
                .accessibilityIdentifier("screenHistory.excludedApps")
                if capture.hasScreenSelection {
                    Toggle(isOn: Binding(get: { capture.enabled }, set: { capture.setScreenReading($0) })) {
                        SettingsRow(title: capture.listMode == .exclude ? "读取排除名单外所有 App" : "读取已选 App 的页面", symbol: "rectangle.stack")
                    }
                    .accessibilityIdentifier("screenHistory.enabled")
                }
                if capture.enabled && capture.hasScreenSelection {
                    SettingsRow(title: "状态", symbol: "dot.radiowaves.left.and.right", value: recordingStatus)
                        .accessibilityIdentifier("screenHistory.status")
                    if capture.nativeReadState == .waiting, (!model.loopback.isWorking || model.pairingPath == nil || model.pairingTrouble != nil),
                       let url = URL(string: "xiaminger://connection") {
                        Button("打开本地连接") { openURL(url) }
                    }
                }
            } footer: {
                Group {
                    Text("页面和通知保存在本机。在「选择 App」中点 ⓘ 可设置通知和分享权限。")
                }
                .settingsFooter()
            }

            SensesUseSection()

            // Retention on the page itself (the owner, Nov 21 2026: a "Screen History Settings" row
            // inside Screen History's settings made no sense).
            Section {
                Picker(selection: $capture.retentionDays) {
                    Text("3 Days").tag(3)
                    Text("1 Week").tag(7)
                    Text("2 Weeks").tag(14)
                    Text("1 Month").tag(30)
                } label: {
                    SettingsRow(title: "Keep History For", symbol: "calendar")
                }
                Picker(selection: $capture.summaryDays) {
                    Text("As Long as History").tag(0)
                    Text("1 Month").tag(30)
                    Text("3 Months").tag(90)
                    Text("1 Year").tag(365)
                } label: {
                    SettingsRow(title: "Keep Summaries For", symbol: "text.append")
                }
                Picker(selection: $capture.storageMegabytes) {
                    Text(verbatim: "100 MB").tag(100)
                    Text(verbatim: "200 MB").tag(200)
                    Text(verbatim: "500 MB").tag(500)
                    Text(verbatim: "1 GB").tag(1024)
                    Text(verbatim: "2 GB").tag(2048)
                } label: {
                    SettingsRow(title: "Storage Limit", symbol: "internaldrive")
                }
                SettingsRow(title: "Storage Used", symbol: "chart.bar",
                            value: ByteCountFormatter.string(fromByteCount: size.bytes, countStyle: .file))
                    .accessibilityIdentifier("screenHistory.storage")
                SettingsRow(title: "Reads Kept", symbol: "square.stack", value: "\(size.entries)")
            } header: {
                Group {
                    SettingsHeader("Keeping")
                }
                .settingsHeader()
            } footer: {
                Group {
                    Text("Whichever limit is reached first starts erasing the oldest history in layers. Screen structure goes first, then screen text, and the summaries last.")
                }
                .settingsFooter()
            }

            // Optional recovery for switching networks.
            CellularShortcutSection()

            Section {
                Menu {
                    Button("最近 10 分钟", role: .destructive) { clear { await capture.clear(last: 600) } }
                    Button("最近 1 小时", role: .destructive) { clear { await capture.clear(last: 3600) } }
                    Button("最近 24 小时", role: .destructive) { clear { await capture.clear(last: 86_400) } }
                    Button("清空全部历史", role: .destructive) { confirmingClear = true }
                } label: {
                    Label("选择要清除的历史范围", systemImage: "trash")
                }
                .disabled(!size.hasContent || clearingInProgress)
                .accessibilityIdentifier("screenHistory.clear")
                .confirmationDialog("清空全部读屏和通知历史？", isPresented: $confirmingClear, titleVisibility: .visible) {
                    Button("永久清空", role: .destructive) { clear { await capture.clearEverything() } }
                    Button("取消", role: .cancel) {}
                }
            }
        }
        .navigationTitle("读屏设置")
        .navigationBarTitleDisplayMode(.inline)
        .sensoryFeedback(.success, trigger: cleared)
        .task(id: capture.changes) { size = await HistoryStore.shared.size() }
    }

    private func clear(_ work: @escaping () async -> Void) {
        guard HistoryLock.shared.canViewOnDevice, !clearingInProgress else { return }
        clearingInProgress = true
        Task {
            await work()
            cleared += 1
            clearingInProgress = false
        }
    }
}
