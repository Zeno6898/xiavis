import SwiftUI
import UniformTypeIdentifiers
import XiaCore

struct RootView: View {
    @Bindable var model: AppModel

    var body: some View {
        TabView {
            RecordsView(model: model)
                .tabItem { Label("记录", systemImage: "tray") }
            FollowUpsView(model: model)
                .tabItem { Label("待办", systemImage: "checklist") }
            SourcesView(model: model)
                .tabItem { Label("设置", systemImage: "gearshape") }
        }
        .tint(Color(red: 0.15, green: 0.43, blue: 0.36))
        .alert("操作未完成", isPresented: Binding(get: { model.latestError != nil },
                                                    set: { if !$0 { model.latestError = nil } })) {
            Button("好", role: .cancel) { model.latestError = nil }
        } message: { Text(model.latestError ?? "") }
    }
}

private struct RecordsView: View {
    @Bindable var model: AppModel

    var body: some View {
        NavigationStack {
            List {
                if model.records.isEmpty {
                    ContentUnavailableView(
                        model.filter.isEmpty ? "还没有记录" : "找不到匹配记录",
                        systemImage: "tray",
                        description: model.filter.isEmpty ? Text("在设置中授权 App，再用快捷指令保存通知或记住当前页。") : nil
                    )
                    .listRowBackground(Color.clear)
                }
                ForEach(model.records) { record in
                    NavigationLink { RecordView(model: model, record: record) } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(record.conversation ?? record.contact ?? record.sourceName).font(.headline)
                            Text(record.summary).foregroundStyle(.secondary).lineLimit(2)
                            Text("\(record.sourceName) · \(record.kind.label) · \(record.capturedAt.formatted(date: .abbreviated, time: .shortened))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            .navigationTitle("xiavis")
            .searchable(text: $model.filter, prompt: "搜索联系人、关键词或事项")
            .task(id: model.filter) {
                if !model.filter.isEmpty { try? await Task.sleep(for: .milliseconds(220)) }
                if !Task.isCancelled { await model.refresh() }
            }
            .refreshable { await model.refresh() }
        }
    }
}

private struct RecordView: View {
    let model: AppModel
    let record: RecordSummary
    @State private var original: OriginalRecord?
    @State private var originalRequested = false
    @State private var showTaskForm = false
    @State private var confirmDeletion = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            Section("来源") {
                LabeledContent("App", value: record.sourceName)
                LabeledContent("类型", value: record.kind.label)
                LabeledContent("范围", value: record.scope.label)
                LabeledContent("时间", value: record.capturedAt.formatted(date: .abbreviated, time: .shortened))
                if record.timeBasis == .receivedOnDevice { Text("时间为本机收到时记录").font(.caption).foregroundStyle(.secondary) }
                if let contact = record.contact { LabeledContent("联系人", value: contact) }
            }
            Section("摘要") {
                Text(record.summary)
                ForEach(Array(record.fields.enumerated()), id: \.offset) { _, field in
                    LabeledContent(field.kind.label, value: field.value)
                }
            }
            Section("本机原文") {
                if let original {
                    if let title = original.title { Text(title).font(.headline) }
                    if let subtitle = original.subtitle { Text(subtitle).foregroundStyle(.secondary) }
                    ForEach(Array(original.segments.enumerated()), id: \.offset) { _, segment in
                        VStack(alignment: .leading, spacing: 4) {
                            if segment.certainty != .clear {
                                Label(segment.certainty == .missing ? "缺段" : "识别不确定", systemImage: "exclamationmark.circle")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            if !segment.text.isEmpty { Text(segment.text).textSelection(.enabled) }
                        }
                    }
                } else if originalRequested { Text("记录已删除或不可读").foregroundStyle(.secondary) }
                else {
                    Button("显示本机原文") {
                        Task {
                            original = await model.original(for: record)
                            originalRequested = true
                        }
                    }
                }
            }
            Section {
                Button("用此记录创建地点待办", systemImage: "checklist") { showTaskForm = true }
                if let conversation = record.conversation {
                    Button("删除此会话的记录", role: .destructive) { confirmDeletion = true }
                        .confirmationDialog("删除会话「\(conversation)」的全部记录？", isPresented: $confirmDeletion,
                                            titleVisibility: .visible) {
                            Button("删除记录", role: .destructive) {
                                Task {
                                    await model.delete(.conversation(sourceID: record.sourceID, conversation: conversation))
                                    dismiss()
                                }
                            }
                        }
                }
            }
        }
        .navigationTitle(record.conversation ?? record.sourceName)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showTaskForm) { TaskForm(model: model, record: record) }
    }
}

private struct SourcesView: View {
    let model: AppModel
    @State private var showEntry = false
    @State private var showDeletion = false
    @State private var showInventoryImport = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(model.sources) { source in
                        NavigationLink { SourceView(model: model, sourceID: source.id) } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(source.name)
                                Text(source.id).font(.caption).foregroundStyle(.secondary)
                                if source.isInstalled == false {
                                    Text("上次同步时未安装").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    Button("添加 App", systemImage: "plus") { showEntry = true }
                    Button("导入 Duo 安装名单", systemImage: "square.and.arrow.down") { showInventoryImport = true }
                } header: { Text("App 权限") } footer: {
                    if let date = model.lastInventorySync {
                        Text("上次同步 \(date.formatted(date: .abbreviated, time: .shortened))")
                    } else {
                        Text("安装名单尚未同步。可手动登记 Bundle Identifier，新增权限均默认关闭。")
                    }
                }
                Section("采集") {
                    LabeledContent("前台自动读屏", value: "等待读屏连接")
                    NavigationLink("配置通知与记住当前页") { ShortcutGuide() }
                }
                Section("本机数据") {
                    Button("按时间段删除记录", role: .destructive) { showDeletion = true }
                }
            }
            .navigationTitle("设置")
            .sheet(isPresented: $showEntry) { SourceForm(model: model) }
            .sheet(isPresented: $showDeletion) { DateDeletionForm(model: model) }
            .fileImporter(isPresented: $showInventoryImport, allowedContentTypes: [.json]) { result in
                Task { await model.importInventory(result) }
            }
        }
    }
}

private struct SourceView: View {
    let model: AppModel
    let sourceID: String
    @State private var confirmDeletion = false

    var body: some View {
        if let source = model.sources.first(where: { $0.id == sourceID }) {
            List {
                Section {
                    Toggle("读页面", isOn: permission(.readPages, current: source.permissions.readPages))
                    Toggle("收通知", isOn: permission(.receiveNotifications, current: source.permissions.receiveNotifications))
                    Toggle("允许 Nora 取原文", isOn: permission(.allowOriginals, current: source.permissions.allowOriginals))
                } footer: {
                    Text("Nora 的查询只显示当前开放采集的来源。原文须另外授权。")
                }
                Section {
                    Button("删除此 App 的记录", role: .destructive) { confirmDeletion = true }
                }
            }
            .navigationTitle(source.name)
            .confirmationDialog("删除「\(source.name)」的全部记录？", isPresented: $confirmDeletion, titleVisibility: .visible) {
                Button("删除记录", role: .destructive) { Task { await model.delete(.app(source.id)) } }
            }
        }
    }

    private func permission(_ permission: SourcePermission, current: Bool) -> Binding<Bool> {
        Binding(get: { current }, set: { enabled in
            Task { await model.changePermission(permission, enabled: enabled, sourceID: sourceID) }
        })
    }
}

private struct SourceForm: View {
    let model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var id = ""

    var body: some View {
        NavigationStack {
            Form {
                TextField("App 名称", text: $name)
                TextField("Bundle Identifier", text: $id)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
            }
            .navigationTitle("添加 App")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        Task {
                            await model.addSource(id: id, name: name)
                            if model.latestError == nil { dismiss() }
                        }
                    }
                    .disabled(name.isEmpty || id.isEmpty)
                }
            }
        }
    }
}

private struct DateDeletionForm: View {
    let model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var from = Calendar.current.startOfDay(for: .now)
    @State private var through = Date.now
    @State private var confirm = false

    var body: some View {
        NavigationStack {
            Form {
                DatePicker("开始", selection: $from)
                DatePicker("结束", selection: $through)
                Button("删除范围内的记录", role: .destructive) { confirm = true }.disabled(through < from)
            }
            .navigationTitle("按时间段删除")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
            .confirmationDialog("删除所选时间段的全部记录？", isPresented: $confirm, titleVisibility: .visible) {
                Button("删除记录", role: .destructive) {
                    Task {
                        await model.delete(.time(from: from, through: through))
                        dismiss()
                    }
                }
            }
        }
    }
}

private struct ShortcutGuide: View {
    var body: some View {
        List {
            Section("通知 · iOS 27") {
                Text("在快捷指令中为已授权 App 配置收到通知时立即运行。添加「保存通知到xiavis」，把通知的来源 App → Bundle Identifier、标题、副标题、正文和日期逐项关联。")
                Text("短信可用「收到信息」触发，来源填 com.apple.MobileSMS。隐藏预览时保持「仅有预览或范围不明」开启。")
            }
            Section("记住当前页") {
                Text("在快捷指令中把截屏动作连接到「记住当前页」。先确认提供的截图与所选 App 一致，再填写会话或截屏区域。可在辅助功能里为快捷指令绑定轻点背面。")
            }
            Section("Nora") {
                Text("快捷指令的「为 Nora 查询记录」在本机认证后返回 JSON。你可以主动把这次查询结果交给 Nora。")
            }
        }
        .navigationTitle("快捷指令")
    }
}

private struct FollowUpsView: View {
    let model: AppModel
    @State private var showPlaceForm = false

    var body: some View {
        NavigationStack {
            List {
                Section("进行中") {
                    let pending = model.tasks.filter { $0.completion == nil }
                    if pending.isEmpty {
                        Text("可从一条记录创建地点待办。").foregroundStyle(.secondary)
                    }
                    ForEach(pending) { task in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(task.title).font(.headline)
                            Text("\(label(for: task.placeID)) · \(task.reminderStatus.label)")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                        .contextMenu {
                            Button("标记完成", systemImage: "checkmark") { Task { await model.complete(task) } }
                            if task.reminderStatus == .queued || task.reminderStatus == .scheduled {
                                Button("这次不用", systemImage: "bell.slash") { Task { await model.skip(task, permanently: false) } }
                            }
                            Button("以后别提醒", systemImage: "bell.slash") { Task { await model.skip(task, permanently: true) } }
                        }
                        .swipeActions { Button("完成", systemImage: "checkmark") { Task { await model.complete(task) } }.tint(.green) }
                    }
                }
                Section("地点") {
                    ForEach(model.places) { place in
                        NavigationLink { PlaceView(model: model, place: place) } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(place.label)
                                Text(model.locationMode(for: place)?.label ?? "手动确认")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    Button("添加地点", systemImage: "plus") { showPlaceForm = true }
                    Text(model.locationStatus).foregroundStyle(.secondary).font(.caption)
                }
                let complete = model.tasks.filter { $0.completion != nil }
                if !complete.isEmpty {
                    Section("已完成") {
                        ForEach(complete) { task in Label(task.title, systemImage: "checkmark.circle") }
                    }
                }
            }
            .navigationTitle("待办")
            .refreshable { await model.refresh() }
            .sheet(isPresented: $showPlaceForm) { PlaceForm(model: model) }
        }
    }

    private func label(for placeID: UUID) -> String { model.places.first { $0.id == placeID }?.label ?? "已确认地点" }
}

private struct PlaceView: View {
    let model: AppModel
    let place: SavedPlace
    @State private var visitToCorrect: VisitEvent?

    var body: some View {
        List {
            Section {
                Button("已到达", systemImage: "location.circle") { Task { await model.recordVisit(place, kind: .arrival) } }
                Button("已离开", systemImage: "arrow.up.right.circle") { Task { await model.recordVisit(place, kind: .departure) } }
            }
            Section {
                Button("在此设置到达提醒", systemImage: "bell") {
                    Task { await model.monitorExistingPlace(place, mode: .arrivalReminder) }
                }
                Button("在此设置到访记录", systemImage: "clock") {
                    Task { await model.monitorExistingPlace(place, mode: .visits) }
                }
                if model.locationMode(for: place) != nil {
                    Button("关闭自动监测", role: .destructive) { Task { await model.stopMonitoring(place) } }
                }
            } footer: {
                Text("在地点现场设置，需始终允许访问精确位置。坐标只存本机。")
            }
            Section("时间线") {
                ForEach(model.visits.reversed().filter { $0.placeID == place.id }) { visit in
                    Button {
                        visitToCorrect = visit
                    } label: {
                        LabeledContent(visit.kind == .arrival ? "到达" : "离开", value: visit.at.formatted(date: .abbreviated, time: .shortened))
                    }.tint(.primary)
                }
            }
        }
        .navigationTitle(place.label)
        .sheet(item: $visitToCorrect) { visit in
            NavigationStack {
                List {
                    ForEach(model.places.filter { $0.id != visit.placeID }) { other in
                        Button(other.label) {
                            Task {
                                await model.correct(visit, to: other)
                                visitToCorrect = nil
                            }
                        }
                    }
                    Button("地点认错了，移除此条", role: .destructive) {
                        Task {
                            await model.correct(visit, to: nil)
                            visitToCorrect = nil
                        }
                    }
                }
                .navigationTitle("更正地点")
                .navigationBarTitleDisplayMode(.inline)
            }
        }
    }
}

private struct PlaceForm: View {
    let model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""

    var body: some View {
        NavigationStack {
            Form { TextField("地点名称，例如办公室", text: $name) }
                .navigationTitle("添加地点")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("保存") {
                            Task {
                                await model.addPlace(label: name)
                                if model.latestError == nil { dismiss() }
                            }
                        }.disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
        }
    }
}

private struct TaskForm: View {
    let model: AppModel
    let record: RecordSummary
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var placeID: UUID?
    @State private var placeLabel = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("任务") {
                    TextField("例如回办公室发报价", text: $title)
                    LabeledContent("关联记录", value: record.conversation ?? record.sourceName)
                }
                Section("提醒地点") {
                    Picker("地点", selection: $placeID) {
                        Text("请选择").tag(nil as UUID?)
                        ForEach(model.places) { place in Text(place.label).tag(Optional(place.id)) }
                    }
                    if model.places.isEmpty {
                        TextField("先添加地点名称", text: $placeLabel)
                        Button("添加地点") {
                            Task { await model.addPlace(label: placeLabel); placeID = model.places.first?.id }
                        }.disabled(placeLabel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
            .navigationTitle("地点待办")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("创建") {
                        guard let placeID else { return }
                        Task {
                            await model.addTask(title: title, placeID: placeID, recordID: record.id)
                            if model.latestError == nil { dismiss() }
                        }
                    }.disabled(placeID == nil || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}

private extension CaptureKind {
    var label: String {
        switch self {
        case .notification: "通知"
        case .accessibility: "无障碍文本"
        case .ocr: "截图识别"
        }
    }
}

private extension CaptureScope {
    var label: String {
        switch self {
        case .preview: "通知预览或范围不明"
        case .systemPayload: "系统提供的通知字段"
        case .page: "当前页面"
        case .partialPage: "局部页面"
        }
    }
}

private extension ExtractedFieldKind {
    var label: String {
        switch self {
        case .orderNumber: "订单号"
        case .pickupNumber: "取餐或取件号"
        case .trainNumber: "车次"
        case .deadline: "截止日期"
        }
    }
}

private extension ReminderStatus {
    var label: String {
        switch self {
        case .waiting: "等待到达"
        case .queued: "待送达"
        case .scheduled: "已交给系统"
        case .skipped: "已跳过"
        case .disabled: "提醒已关闭"
        }
    }
}
