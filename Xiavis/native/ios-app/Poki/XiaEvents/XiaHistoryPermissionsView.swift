import SwiftUI
import UIKit

extension XiaCaptureCatalog {
    /// Quick choices are known identifiers, even before the installed list is available.
    /// Never count these placeholders as installed apps or as batch candidates.
    static var starterRows: [Row] {
        let chatRows = chats.map { Row(app: $0, title: $0.name ?? $0.id, group: .chat) }
        let travelRows = zip(travelApps, ["铁路 12306", "携程旅行"]).map { id, title in
            Row(app: .init(id: id, name: title, bundleName: nil), title: title, group: .other)
        }
        return chatRows + travelRows
    }
}

/// Keep the installed icon, bundled artwork and cache in the same order as AppIconView.
/// The permission list only uses artwork already available on the device.
@MainActor
struct XiaSourceArtwork: View {
    let row: XiaCaptureCatalog.Row
    var loadIfMissing = false
    @Environment(\.colorScheme) private var scheme
    @ScaledMetric(relativeTo: .body) private var scaled: CGFloat = 36

    private var fallback: String {
        switch row.group {
        case .chat: "bubble.left.and.bubble.right"
        case .downloaded: "square.grid.2x2"
        case .system: "gearshape"
        case .other:
            switch row.id {
            case "cn.12306.rails12306": "tram"
            case "ctrip.com": "airplane"
            default: "square.stack"
            }
        }
    }

    var body: some View {
        let side = min(44, max(32, scaled))
        let shape = RoundedRectangle(cornerRadius: side * 0.24, style: .continuous)
        let image = PerfSwitch.on(.iconsPlaceholder) ? nil : AppIconStore.shared.icon(row.app.id, dark: scheme == .dark)
        Group {
            if let image {
                Image(uiImage: image).resizable().interpolation(.high).scaledToFill()
            } else {
                Image(systemName: fallback)
                    .font(.system(size: side * 0.48, weight: .medium))
                    .foregroundStyle(row.group == .other ? XiaStyle.secondary : XiaStyle.accent)
                    .frame(width: side, height: side)
                    .background(XiaStyle.mist)
            }
        }
        .frame(width: side, height: side)
        .clipShape(shape)
        .overlay(shape.strokeBorder(XiaStyle.hairline, lineWidth: 0.5))
        .task(id: row.app.id) {
            if loadIfMissing, image == nil, row.group != .other, !PerfSwitch.on(.iconsPlaceholder) {
                await AppIconStore.shared.load(row.app.id)
            }
        }
        .accessibilityHidden(true)
    }
}

extension View {
    func xiaInsetSettingsList() -> some View {
        listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(XiaStyle.canvas)
            .tint(XiaStyle.accent)
            .labelStyle(.titleAndIcon)
            .environment(\.defaultMinListRowHeight, 48)
    }
}

struct XiaHistoryPermissionsPage: View {
    @State private var showingConnection = false
    @ObservedObject private var capture = HistoryCapture.shared
    @State private var inventory = InstalledApps.shared
    @State private var permissions: Set<String> = []
    @State private var search = ""
    @State private var selectedOnly = false
    @State private var detail: XiaCaptureCatalog.Row?
    @State private var batch = false
    @State private var replaceLegacy = false
    @State private var advanced = false
    @State private var typedBundleID = ""

    private var manualSource: String { typedBundleID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
    private var activeSearch: Bool { !search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var legacy: Bool { capture.listMode == .exclude }

    private var listStatus: String {
        switch inventory.availability {
        case .checking: return "正在检查连接"
        case .offline: return "本地连接未接通"
        case .notPaired: return "此 iPhone 尚未配对"
        case .pairingFailed: return "需要重新配对"
        case .ready:
            if inventory.isReading { return "正在更新 App 列表" }
            if inventory.lastProblem != nil { return "列表更新失败，请重试" }
            guard let list = inventory.inventory else { return "等待获取 App 列表" }
            return list.fresh ? "列表已更新" : "正在使用上次的列表"
        }
    }

    var body: some View {
        let catalog = XiaCaptureCatalog(apps: inventory.inventory?.apps ?? [], saved: capture.savedScreenIDs.union(permissions))
        let rows = catalog.rows.filter { $0.matches(search) && (!selectedOnly || capture.keeps($0.id)) }
        let downloaded = rows.filter { $0.group == .downloaded }
        let candidates = downloaded.filter { !capture.keeps($0.id) }
        let namedIDs = Set(catalog.rows.filter { $0.group != .other }.map(\.id))
        let pinned = XiaCaptureCatalog.starterRows.filter {
            !legacy && $0.group == .other && !namedIDs.contains($0.id) && capture.keeps($0.id)
        }
        let pinnedIDs = Set(pinned.map(\.id))
        let visiblePinned = pinned.filter { $0.matches(search) }
        List {
            if !activeSearch { controls }
            Section {
                Picker("显示范围", selection: $selectedOnly) {
                    Text("常用与下载").tag(false)
                    Text("已选读屏").tag(true)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("capture.filter")
            } footer: {
                if !activeSearch {
                    Text("开关控制读屏。点 ⓘ 设置通知和外部智能体权限。")
                        .font(.footnote).foregroundStyle(XiaStyle.secondary)
                }
            }
            group(rows.filter { $0.group == .chat }, title: "聊天")
            group(visiblePinned, title: "已选出行")
            if !downloaded.isEmpty {
                Section {
                    ForEach(downloaded) { row in sourceRow(row) }
                } header: {
                    HStack {
                        Text("已下载 · \(downloaded.count)")
                            .font(.subheadline.weight(.semibold)).monospacedDigit()
                            .foregroundStyle(XiaStyle.secondary)
                        Spacer()
                        if candidates.count > 1 {
                            Button("批量添加") { batch = true }
                                .font(.subheadline.weight(.medium))
                                .accessibilityIdentifier("capture.batch")
                        }
                    }
                }
            }
            if selectedOnly || activeSearch {
                group(rows.filter { $0.group == .system }, title: "系统 App")
                group(rows.filter { $0.group == .other && !pinnedIDs.contains($0.id) }, title: "其他来源")
                if rows.isEmpty && visiblePinned.isEmpty {
                    Section {
                        Text(activeSearch ? "没有找到匹配的 App" : "还没有选择读屏 App")
                            .foregroundStyle(.secondary)
                        if selectedOnly { Button("查看全部常用与下载") { selectedOnly = false } }
                    }
                }
            } else {
                moreSources(catalog, excluding: pinnedIDs)
            }
            if !selectedOnly || activeSearch { listInfo }
        }
        .xiaInsetSettingsList()
        .navigationTitle("选择 App")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search, prompt: "搜索 App 名称")
        .safeAreaInset(edge: .bottom) {
            if !capture.enabled && !legacy && capture.hasScreenSelection {
                Button("开启所选 \(capture.selectedScreenIDs.count) 个 App 的读屏") {
                    capture.setScreenReading(true)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .tint(XiaStyle.navy)
                .foregroundStyle(.white)
                .font(.body.weight(.semibold)).monospacedDigit()
                .controlSize(.large)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity)
                .background(.regularMaterial)
                .accessibilityIdentifier("capture.resume")
            }
        }
        .onAppear { reloadPermissions() }
        .refreshable {
            if inventory.availability == .ready { _ = await inventory.list(force: true) }
            reloadPermissions()
        }
        .task(id: inventory.availability) {
            if inventory.availability == .ready { _ = await inventory.list() }
        }
        .sheet(isPresented: $showingConnection) { XiaConnectionSheet() }
        .sheet(item: $detail, onDismiss: reloadPermissions) { row in
            NavigationStack {
                XiaSourceSettings(app: row.app, title: row.title)
                    .settingsPage()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("完成") { detail = nil } }
                    }
            }
        }
        .sheet(isPresented: $batch) {
            XiaBatchPicker(rows: candidates) { ids in
                capture.selectScreens(ids, allow: true)
            }
        }
        .confirmationDialog("以后只读取微信和 Zalo 的页面？", isPresented: $replaceLegacy, titleVisibility: .visible) {
            Button("改为只选微信和 Zalo") {
                capture.included = XiaCaptureCatalog.chats.map(\.id)
                capture.listMode = .include
                XiaInvitationRefresh.shared.schedule()
                XiaTripRefresh.shared.schedule()
                XiaFollowRefresh.shared.schedule()
            }
            Button("取消", role: .cancel) {}
        } message: { Text("其他 App 和以后安装的 App 都不会自动加入。读屏总开关、通知和分享权限保持原样。") }
    }

    private var controls: some View {
        let picked = capture.selectedScreenIDs
        let canStartChats = !legacy && picked.isSubset(of: XiaInvitation.chatApps)
        let both = XiaInvitation.chatApps.allSatisfy { capture.keeps($0) }
        return Section {
            if capture.hasScreenSelection || capture.enabled {
                Toggle(isOn: Binding(get: { capture.enabled }, set: { capture.setScreenReading($0) })) {
                    HStack(spacing: 12) {
                        Image(systemName: "viewfinder")
                            .font(.title3.weight(.medium))
                            .foregroundStyle(capture.enabled ? XiaStyle.accent : XiaStyle.secondary)
                            .frame(minWidth: 34, minHeight: 34)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("读屏").font(.body.weight(.semibold)).foregroundStyle(XiaStyle.ink)
                            Text(legacy ? "除排除名单外全部读取" : "已选 \(picked.count) 个 App")
                                .font(.footnote).monospacedDigit().foregroundStyle(XiaStyle.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.vertical, 4)
                }
                .accessibilityIdentifier("capture.enabled")
            }
            if legacy {
                Button("改为只选微信和 Zalo") { replaceLegacy = true }
            } else if !both {
                Button {
                    capture.selectScreens(XiaCaptureCatalog.chats.map(\.id), allow: true, start: canStartChats)
                    selectedOnly = false
                } label: {
                    Label(canStartChats && !capture.enabled ? "开启微信和 Zalo 读屏" : "加入微信和 Zalo", systemImage: "message")
                }
                .accessibilityIdentifier("capture.chats")
            }
            if !legacy && !XiaCaptureCatalog.travelApps.allSatisfy({ capture.keeps($0) }) {
                let start = !capture.enabled && picked.isSubset(of: Set(XiaCaptureCatalog.travelApps))
                Button {
                    capture.selectScreens(XiaCaptureCatalog.travelApps, allow: true, start: start)
                    selectedOnly = false
                } label: {
                    Label(start ? "开启铁路 12306 和携程旅行读屏" : "加入铁路 12306 和携程旅行", systemImage: "ticket")
                }
                .accessibilityIdentifier("capture.travel")
            }
            if capture.enabled && capture.hasScreenSelection {
                if XiaCaptureStatus.connectionProblem(capture, availability: inventory.availability) != nil {
                    connectionLink
                } else {
                    Text(verbatim: XiaCaptureStatus.text(capture))
                        .font(.subheadline).foregroundStyle(XiaStyle.secondary)
                }
            }
        } footer: {
            if legacy {
                Text("旧版会读取排除名单以外的 App，包括新安装的 App。列表只展示可识别的应用和已保存的来源。")
            } else if !capture.hasScreenSelection {
                Text("可按用途一次选好，也可单独选择。读到明确出票信息后自动整理行程。不会同时开启通知或对外分享。")
            } else if !capture.enabled {
                Text("读屏已暂停，选择会保留。开启后才会读取页面。")
            } else {
                Text("切换到已选 App 后才有页面可读。通知和对外分享需单独设置。")
            }
        }
    }

    private var connectionLink: some View {
        let problem = XiaCaptureStatus.connectionProblem(capture, availability: inventory.availability)
        let reason = problem ?? listStatus
        return Button { showingConnection = true } label: {
            Label(problem == nil && capture.nativeReadState == .connected ? "更新 App 列表需检查连接" : "\(reason) · 查看连接", systemImage: "link")
        }
        .accessibilityIdentifier("capture.connection")
    }

    @ViewBuilder
    private func group(_ rows: [XiaCaptureCatalog.Row], title: String) -> some View {
        if !rows.isEmpty {
            Section {
                ForEach(rows) { row in sourceRow(row) }
            } header: {
                Text(verbatim: title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(XiaStyle.secondary)
            }
        }
    }

    private func sourceRow(_ row: XiaCaptureCatalog.Row) -> some View {
        HStack(spacing: 6) {
            Toggle(isOn: Binding(get: { capture.keeps(row.id) }, set: { value in
                capture.selectScreens([row.app.id], allow: value)
            })) {
                HStack(spacing: 12) {
                    XiaSourceArtwork(row: row)
                    Text(verbatim: row.title)
                        .font(row.group == .other ? .subheadline : .body)
                        .foregroundStyle(XiaStyle.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .toggleStyle(.switch)
            .disabled(!XiaCaptureCatalog.selectable(row.id) && !capture.keeps(row.id))
            .accessibilityLabel(Text(verbatim: "\(row.title) 读屏"))
            .accessibilityIdentifier("capture.app." + row.id)
            Button { detail = row } label: {
                Image(systemName: "info.circle")
                    .font(.title3.weight(.regular))
                    .foregroundStyle(XiaStyle.accent)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(Text(verbatim: "\(row.title) 通知与分享"))
            .accessibilityIdentifier("capture.detail." + row.id)
        }
        .listRowBackground(XiaStyle.paper)
        .listRowSeparatorTint(XiaStyle.hairline)
    }

    private func moreSources(_ catalog: XiaCaptureCatalog, excluding pinnedIDs: Set<String>) -> some View {
        Section {
            DisclosureGroup("更多来源", isExpanded: $advanced) {
                let system = catalog.rows.filter { $0.group == .system }
                let other = catalog.rows.filter { $0.group == .other && !pinnedIDs.contains($0.id) }
                if !system.isEmpty {
                    DisclosureGroup("系统 App") {
                        ForEach(system) { row in sourceRow(row) }
                    }
                }
                if !other.isEmpty {
                    DisclosureGroup("其他与未识别来源") {
                        ForEach(other) { row in sourceRow(row) }
                    }
                }
                DisclosureGroup("手动添加通知来源") {
                    TextField("来源 App 的 Bundle ID", text: $typedBundleID)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button("允许此来源收通知") {
                        XiaHistoryPolicy.set(.notification, app: manualSource, allowed: true)
                        reloadPermissions()
                        XiaInvitationRefresh.shared.schedule()
                        XiaTripRefresh.shared.schedule()
                        XiaFollowRefresh.shared.schedule()
                        search = manualSource
                        typedBundleID = ""
                    }
                    .disabled(!XiaCaptureCatalog.selectable(manualSource))
                    Text("只在使用快捷指令导入通知且找不到来源时填写。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var listInfo: some View {
        Section {
            if inventory.availability == .ready {
                Button("刷新 App 列表") { Task { _ = await inventory.list(force: true) } }
                    .disabled(inventory.isReading)
            } else if inventory.availability != .checking &&
                        (activeSearch || XiaCaptureStatus.connectionProblem(capture, availability: inventory.availability) == nil) {
                connectionLink
            }
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text("App 列表 · \(listStatus)")
                if let list = inventory.inventory {
                    Text("上次读取 \(list.readAt.formatted(date: .abbreviated, time: .shortened))")
                } else {
                    Text("微信和 Zalo 可提前选择。连接后会自动加载其他 App。")
                }
            }
        }
    }

    private func reloadPermissions() {
        permissions = XiaHistorySharing.allCases.reduce(into: Set<String>()) { result, rule in
            result.formUnion(XiaHistoryPolicy.allowedApps(rule))
        }
    }
}

struct XiaSourceSettings: View {
    let app: InstalledApps.App
    let title: String

    init(app: InstalledApps.App, title: String) {
        self.app = app
        self.title = title
    }

    @State private var confirmingDeletion = false

    @ObservedObject private var capture = HistoryCapture.shared
    @ObservedObject private var originalAccess = XiaOriginalAccess.shared
    @State private var notifications = false
    @State private var copied = false
    @State private var summaries = false
    @State private var originals = false
    @State private var deleting = false
    @State private var authorization: Task<Void, Never>?
    @State private var authorizationFailed = false

    var body: some View {
        List {
            if !XiaCaptureCatalog.selectable(app.id) {
                Text("这是旧版保存的系统来源，只可撤销原有权限。").foregroundStyle(.secondary)
            }
            Section {
                Toggle("允许保存通知", isOn: $notifications)
                    .disabled(!notifications && !XiaCaptureCatalog.selectable(app.id))
                if notifications && XiaCaptureCatalog.selectable(app.id) {
                    Text("还需要在系统「快捷指令」创建「收到通知」自动化，添加「保存通知到 xiavis」，传入通知内容和下方来源标识。")
                        .font(.footnote).foregroundStyle(XiaStyle.secondary)
                    Text(verbatim: app.id)
                        .font(.system(.footnote, design: .monospaced))
                        .foregroundStyle(XiaStyle.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                    Button(copied ? "已复制来源标识" : "复制来源标识") {
                        UIPasteboard.general.string = app.id
                        copied = true
                    }
                }
            } footer: {
                Text("只读页面不需要快捷指令。这里单独管理通知导入。")
            }
            Section {
                Toggle("允许外部智能体查摘要", isOn: $summaries)
                    .disabled(!summaries && !XiaCaptureCatalog.selectable(app.id))
                Toggle("允许外部智能体取原文", isOn: $originals)
                    .disabled(!originals && !XiaCaptureCatalog.selectable(app.id))
                if let window = originalAccess.window, window.app == app.id.lowercased() {
                    LabeledContent("原文临时授权至", value: window.expiresAt.formatted(date: .omitted, time: .shortened))
                    Button("结束临时授权", role: .destructive) { originalAccess.revoke(app: app.id) }
                } else if originals && XiaCaptureCatalog.selectable(app.id) {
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
                Button("删除此 App 的全部记录", role: .destructive) { confirmingDeletion = true }
                    .disabled(deleting || !HistoryLock.shared.canViewOnDevice)
                    .confirmationDialog("删除此 App 的所有页面和通知记录？", isPresented: $confirmingDeletion, titleVisibility: .visible) {
                        Button("永久删除", role: .destructive) {
                            guard HistoryLock.shared.canViewOnDevice, !deleting else { return }
                            deleting = true
                            Task {
                                await capture.clearApp(app.id)
                                deleting = false
                            }
                        }
                        Button("取消", role: .cancel) {}
                    }
            }
        }
        .xiaInsetSettingsList()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            notifications = XiaHistoryPolicy.allows(.notification, app: app.id)
            summaries = XiaHistoryPolicy.allows(.summary, app: app.id)
            originals = XiaHistoryPolicy.allows(.original, app: app.id)
        }
        .onChange(of: notifications) { _, value in
            XiaHistoryPolicy.set(.notification, app: app.id, allowed: value)
            XiaInvitationRefresh.shared.schedule()
            XiaTripRefresh.shared.schedule()
            XiaFollowRefresh.shared.schedule()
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
