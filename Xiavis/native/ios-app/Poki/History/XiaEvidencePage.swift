import SwiftUI

/// This is local navigation, independent of permission to return originals over MCP.
@MainActor
struct XiaEvidenceLink: View {
    let evidence: XiaTodayEvidence
    var label = "核对原文"
    var showStamp = true
    var showRelated = false

    var body: some View {
        NavigationLink {
            XiaEvidencePage(target: .record(evidence), showRelated: showRelated)
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(label)
                if showStamp {
                    Text(XiaTodayPresentation.evidenceLabel(evidence))
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
    }
}

@MainActor
struct XiaEvidencePage: View {
    enum Target: Equatable {
        case record(XiaTodayEvidence)
        case latest(app: String, kind: String, at: Date)
    }
    let target: Target
    var showRelated = true

    @Environment(\.scenePhase) private var phase
    @ObservedObject private var lock = HistoryLock.shared
    @ObservedObject private var capture = HistoryCapture.shared
    @State private var entry: HistoryEntry?
    @State private var message: String?
    @State private var store = XiaTodayStore.shared
    private struct Addition: Identifiable {
        let source: XiaTodayEvidence
        var id: Int64 { source.record.id }
    }
    @State private var adding: Addition?
    @State private var selected: XiaTodayItem?
    @State private var reviewing: XiaInvitation?

    var body: some View {
        HistoryGate {
            List {
                if let entry, allowed(app: entry.app, kind: entry.source) {
                    let source: XiaTodayEvidence = entry.source == "notification"
                        ? .notification(entryID: entry.id, appBundleID: entry.app, at: entry.at)
                        : .history(entryID: entry.id, appBundleID: entry.app, at: entry.at)
                    let kind = entry.source == "screen" ? "页面文字" :
                        (entry.notification?.preview == true ? "通知预览" : "通知")
                    let stamp = entry.at.formatted(date: .abbreviated, time: .standard)
                    Section {
                        if showRelated { related(source) }
                        if !entry.title.isEmpty { Text(verbatim: entry.title).font(.headline) }
                        if let subtitle = entry.notification?.subtitle, !subtitle.isEmpty { Text(verbatim: subtitle) }
                        if !entry.text.isEmpty {
                            Text(verbatim: entry.text).textSelection(.enabled)
                                .lineSpacing(4).foregroundStyle(XiaStyle.ink)
                                .accessibilityIdentifier("history.savedText")
                        }
                    } header: {
                        Text("\(XiaChatActivityRows.appName(entry.app)) · \(kind) · \(stamp)")
                            .textCase(nil)
                    } footer: {
                        Text(entry.source == "screen" ? "仅显示当时读到的页面文字，可能不完整。" : "仅显示当时收到的通知内容，可能只有预览。")
                    }
                    .listRowBackground(XiaStyle.paper)
                } else if let message {
                    ContentUnavailableView("无法查看原文", systemImage: "doc.text.magnifyingglass",
                                           description: Text(message))
                } else {
                    ProgressView("正在核对本机记录")
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(XiaStyle.canvas)
            .tint(XiaStyle.accent)
        }
        .navigationTitle("已保存的文字")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $adding) { XiaTodayQuickAdd(evidence: $0.source) }
        .sheet(item: $selected) { XiaTodayDetail(itemID: $0.id) }
        .sheet(item: $reviewing) { XiaTodayQuickAdd(reviewing: $0) }
        .task(id: "\(phase) \(lock.canViewOnDevice) \(capture.changes) \(HistoryCapture.accessRevision)") {
            await load()
        }
        .onDisappear { entry = nil }
    }

    @ViewBuilder private func related(_ source: XiaTodayEvidence) -> some View {
        let tasks = store.items.filter { $0.references(source) && !$0.inactive(at: .now) && XiaTodayCommand.visible($0) }
        let drafts = store.invitations.filter {
            $0.evidence == source && $0.expiresAt > .now && XiaInvitationRefresh.sourceAllowed($0.evidence)
        }
        ForEach(tasks) { item in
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
        ForEach(drafts) { draft in
            Button { reviewing = draft } label: {
                XiaHistoryStatusLine(title: "待确认 · \(draft.title)", kind: .review)
            }
        }
        if tasks.isEmpty, drafts.isEmpty {
            Button("从这条记录添加待办", systemImage: "plus.circle") { adding = Addition(source: source) }
                .accessibilityIdentifier("history.addFromRecord")
        }
    }

    private func allowed(app: String, kind: String) -> Bool {
        guard phase == .active, lock.canViewOnDevice else { return false }
        if kind == "notification" { return XiaHistoryPolicy.allows(.notification, app: app) }
        return kind == "screen" && capture.enabled && capture.keeps(app)
    }

    private func load() async {
        entry = nil
        message = nil
        guard phase == .active, lock.canViewOnDevice else { return }
        let history = HistoryStore.shared
        let revision = HistoryCapture.accessRevision
        let evidence: XiaTodayEvidence?
        switch target {
        case .record(let saved): evidence = saved
        case let .latest(app, kind, at):
            guard allowed(app: app, kind: kind) else { message = "此来源已关闭。"; return }
            evidence = await history.latestChatEvidence(for: app, source: kind, at: at)
        }
        guard !Task.isCancelled else { return }
        guard let evidence else { message = "原记录已清理。"; return }
        let ref = evidence.record
        guard allowed(app: ref.app, kind: ref.kind) else { message = "此来源已关闭。"; return }
        let originals = await history.xiaOriginals(ids: [ref.id], apps: [ref.app.lowercased()])
        guard !Task.isCancelled else { return }
        guard allowed(app: ref.app, kind: ref.kind), revision == HistoryCapture.accessRevision else {
            message = "来源或权限已变化，请返回重试。"
            return
        }
        guard let row = originals.first(where: { evidence.matches($0) }),
              !row.text.isEmpty || !row.title.isEmpty || row.notification?.subtitle?.isEmpty == false else {
            message = "原文已清理或已过保留期。"
            return
        }
        let parts = [row.title, row.notification?.subtitle ?? "", row.text]
        guard !XiaHistoryPolicy.containsCredentials(parts),
              !parts.contains(where: { XiaHistoryPolicy.hasBareCode($0) }) else {
            message = "这条记录可能含有敏感信息，已隐藏。"
            return
        }
        entry = row
    }
}
