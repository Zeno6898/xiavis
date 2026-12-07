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
    /// Senses itself (Settings and Security open it): the history first, its settings behind the
    /// toolbar's button and the ask bar under it (the owner, Nov 21 2026: Senses opened on its
    /// settings, with the ask bar on a settings page).
    var asSenses = true
    @ObservedObject private var capture = HistoryCapture.shared
    @ObservedObject private var lock = HistoryLock.shared
    @State private var layout = BacktapeLayout()
    @State private var loaded = false
    @State private var asking = ""

    var body: some View {
        HistoryGate {
            if layout.isEmpty {
                List {
                    if loaded {
                        Section {
                            Text("还没有记录。开启读页面或通知权限后，xiavis会在这里显示实际采集到的内容。")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            } else {
                BacktapeLibrary(layout: layout)
            }
        }
        // History: the timeline. As Senses, its settings are one button away; from the settings
        // page's own History row it has none (one way in to each control).
        // The history is the Senses page (the owner, Nov 21 2026): one title, wherever it opens from.
        .navigationTitle(AppLocalization.text("Senses"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if asSenses {
                ToolbarItem(placement: .primaryAction) {
                    // The same page as Settings › Screen History, not a copy (the owner, Nov 21 2026).
                    // History is already open here, or off, so it opens at once.
                    NavigationLink {
                        HistoryGate(whenOff: true) { ScreenHistorySettingsView().settingsPage() }
                    } label: {
                        Label("Screen History Settings", systemImage: "gearshape")
                    }
                    .accessibilityIdentifier("senses.settings")
                }
            }
        }
        // No Ask Poki bar on Senses (the owner, Nov 21 2026): the timeline is the whole page, with the
        // zoom bar BacktapeLibrary puts at its foot.
        .task(id: "\(capture.changes) \(lock.unlocked)") { await load() }
    }

    private func load() async {
        guard lock.unlocked else { layout = BacktapeLayout(); loaded = false; return }
        await XiaNotificationInbox.shared.drain()
        await capture.tidy()
        let entries = await HistoryStore.shared.recent()
        guard lock.unlocked, !Task.isCancelled else { return }
        layout = BacktapeLayout.build(entries)
        loaded = true
    }
}

// MARK: Settings

/// Screen History's one settings page (the owner, Nov 21 2026): Settings › Screen History and the gear
/// on Senses open this same view, so both show and change one set of settings. Its switch and status,
/// what the history is used for, which apps are read, how long it is kept (on the page, not one row
/// further), the loopback shortcut it needs, and Clear History, which asks twice: which part, then the
/// system prompt. Callers put it behind `HistoryGate(whenOff: true)`.
struct ScreenHistorySettingsView: View {
    @ObservedObject private var capture = HistoryCapture.shared
    @ObservedObject private var lock = HistoryLock.shared
    @State private var size: (entries: Int, bytes: Int64) = (0, 0)
    @State private var clearing = false
    @State private var cleared = 0
    @State private var needsShortcut = false
    @State private var warnsRisk = false

    /// The switch, with the shortcut's check, and the warning first on an iPhone without Face ID or
    /// Touch ID (the owner, Nov 21 2026: Senses is not available there until it is acknowledged).
    private var enabled: Binding<Bool> {
        let gated = HistoryReconnect.gated($capture.enabled, refused: $needsShortcut)
        return Binding(get: { gated.wrappedValue }, set: { on in
            if on, lock.needsRiskAcknowledgement { warnsRisk = true } else { gated.wrappedValue = on }
        })
    }

    /// Only while Screen History is on: off, the switch above already says so.
    private var recordingStatus: String {
        if capture.status == .reading { return AppLocalization.text(LocalizedStringResource("Recording")) }
        // A run that waits says why: the iPhone is locked, an agent's task, or no local connection.
        if capture.isRunning, let held = capture.held { return AppLocalization.text(LocalizedStringResource(String.LocalizationValue(HistoryNames.status(held)))) }
        return AppLocalization.text(LocalizedStringResource("Paused, Waiting to Resume"))
    }

    var body: some View {
        List {
            Section {
                Toggle(isOn: enabled) {
                    SettingsRow(title: "Screen History", symbol: "rectangle.stack")
                }
                .accessibilityIdentifier("screenHistory.enabled")
                .alert("Set Up the Shortcut First", isPresented: $needsShortcut) {
                    Button("OK", role: .cancel) {}
                } message: {
                    Text("请创建并运行「xiavis回环」，再开启读页面。")
                }
                if capture.enabled {
                    SettingsRow(title: "Status", symbol: "dot.radiowaves.left.and.right", value: recordingStatus)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("screenHistory.status")
                }
            } footer: {
                Group {
                    Text("页面和通知保存在本机。每个 App 的采集、摘要和原文权限在下方设置。")
                }
                .settingsFooter()
            }

            SensesUseSection()

            Section {
                NavigationLink {
                    HistoryGate { XiaHistoryPermissionsPage().settingsPage() }
                } label: {
                    SettingsRow(title: "App 权限", symbol: "lock.shield")
                }
                .accessibilityIdentifier("screenHistory.excludedApps")
            }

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

            // Always here: Screen History cannot be turned on before the shortcut ran once.
            CellularShortcutSection()

            Section {
                Button(role: .destructive) {
                    clearing = true
                } label: {
                    Text("Clear History").frame(maxWidth: .infinity)
                }
                .disabled(size.entries == 0 || lock.asking)
                .accessibilityIdentifier("screenHistory.clear")
            }
        }
        .navigationTitle(AppLocalization.text("Screen History"))
        .navigationBarTitleDisplayMode(.inline)
        .sensoryFeedback(.success, trigger: cleared)
        .task(id: capture.changes) { size = await HistoryStore.shared.size() }
        .alert(isPresented: $warnsRisk) {
            Alert(title: HistoryRiskText.title, message: HistoryRiskText.body,
                  primaryButton: .destructive(Text("Turn On Anyway")) {
                      lock.acceptRisk()
                      HistoryReconnect.gated($capture.enabled, refused: $needsShortcut).wrappedValue = true
                  },
                  secondaryButton: .cancel())
        }
        .confirmationDialog("Clear History", isPresented: $clearing, titleVisibility: .visible) {
            Button("Last 10 Minutes", role: .destructive) { clear { await capture.clear(last: 600) } }
            Button("Last Hour", role: .destructive) { clear { await capture.clear(last: 3600) } }
            Button("Last Day", role: .destructive) { clear { await capture.clear(last: 86_400) } }
            Button("Everything", role: .destructive) { clear { await capture.clearEverything() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("What is cleared cannot be brought back.")
        }
    }

    /// The second ask: the system prompt, then the clearing.
    private func clear(_ work: @escaping () async -> Void) {
        Task {
            guard await lock.confirm(AppLocalization.text("Clear Screen History")) else { return }
            await work()
            cleared += 1
        }
    }
}
