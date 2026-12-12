import Speech
import SwiftUI
import UserNotifications
import UIKit

@MainActor
struct XiaTodayView: View {
    let openChat: () -> Void
    let openVoice: () -> Void
    let openSenses: () -> Void
    let openMemory: () -> Void
    let openPlaces: () -> Void
    let openSettings: () -> Void

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @State private var store = XiaTodayStore.shared
    @State private var lifecycle = XiaTodayLifecycle.shared
    @State private var adding = false
    @State private var selectedItem: XiaTodayItem?
    @State private var reviewing: XiaInvitation?
    @State private var confirmingInvitation: String?
    @State private var showingCompleted = false
    @State private var currentDay = Calendar.current.startOfDay(for: .now)
    @State private var error: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                heading
                if let error = store.loadError {
                    Label("待办暂时无法读取 · \(error)", systemImage: "exclamationmark.circle")
                        .font(.allo(.footnote)).foregroundStyle(.secondary)
                } else if pendingToday.isEmpty && invitations.isEmpty {
                    Label("今天暂无待办", systemImage: "checkmark.circle")
                        .font(.allo(.body)).foregroundStyle(.secondary)
                        .padding(.vertical, 22)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else if !pendingToday.isEmpty { taskCard(pendingToday) }

                if !invitations.isEmpty { invitationCard }
                if !upcoming.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("之后").font(.allo(.subheadline, .semibold)).foregroundStyle(.secondary)
                        taskCard(upcoming)
                    }
                }
                if !completed.isEmpty {
                    DisclosureGroup("已完成 \(completed.count)", isExpanded: $showingCompleted) {
                        taskCard(completed).padding(.top, 8)
                    }
                    .font(.allo(.subheadline, .semibold))
                }
                if let problem = lifecycle.reminderError {
                    Button {
                        Task {
                            let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
                            if status == .denied, let url = URL(string: UIApplication.openSettingsURLString) {
                                openURL(url)
                            } else {
                                await lifecycle.requestReminderAuthorization()
                            }
                        }
                    } label: {
                        Label(problem, systemImage: "bell.slash")
                            .font(.allo(.footnote))
                    }
                    .tint(Tint.blueText)
                }
            }
            .frame(maxWidth: 620)
            .padding(.horizontal, 24)
            .padding(.top, 24)
            .padding(.bottom, 20)
            .frame(maxWidth: .infinity)
        }
        .background(Tint.page.ignoresSafeArea())
        .safeAreaInset(edge: .bottom, spacing: 0) { actions }
        .sheet(isPresented: $adding) { XiaTodayQuickAdd() }
        .sheet(item: $selectedItem) { item in XiaTodayDetail(itemID: item.id) }
        .sheet(item: $reviewing) { invitation in XiaTodayQuickAdd(reviewing: invitation) }
        .alert("待办", isPresented: .init(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("好", role: .cancel) {}
        } message: { Text(error ?? "") }
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active {
                currentDay = Calendar.current.startOfDay(for: .now)
                lifecycle.start()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            currentDay = Calendar.current.startOfDay(for: .now)
            XiaInvitationRefresh.shared.schedule()
        }
    }

    private var heading: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 3) {
                Text("今天").font(.allo(.largeTitle, .bold))
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("today.title")
                Text(currentDay, format: .dateTime.month().day().weekday(.wide))
                    .font(.allo(.subheadline)).foregroundStyle(Tint.homeSecondary)
            }
            Spacer(minLength: 12)
            NavigationLink {
                XiaLocalSummaryPage()
            } label: {
                Label("本地摘要", systemImage: "text.alignleft")
                    .font(.allo(.subheadline, .medium))
                    .frame(minHeight: 44)
            }
            .accessibilityIdentifier("today.summaries")
            Menu {
                Button("感知", systemImage: "waveform.path", action: openSenses)
                    .accessibilityIdentifier("today.open.senses")
                Button("记忆", systemImage: "sparkles", action: openMemory)
                    .accessibilityIdentifier("today.open.memory")
                Button("地点", systemImage: "location", action: openPlaces)
                    .accessibilityIdentifier("today.open.places")
                Button("设置", systemImage: "gearshape", action: openSettings)
                    .accessibilityIdentifier("today.open.settings")
            } label: {
                Image(systemName: "ellipsis")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Tint.sidebarInk)
                    .frame(width: 44, height: 44)
                    .background(Tint.fill, in: .circle)
            }
            .accessibilityLabel("更多")
            .accessibilityIdentifier("today.more")
        }
    }

    private var actions: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                addButton
                Button("聊天", systemImage: "bubble", action: openChat).buttonStyle(.bordered)
                Button("语音", systemImage: "waveform", action: openVoice).buttonStyle(.bordered)
            }
            HStack(spacing: 10) {
                addButton
                Button(action: openChat) { Image(systemName: "bubble") }
                    .buttonStyle(.bordered).accessibilityLabel("聊天")
                Button(action: openVoice) { Image(systemName: "waveform") }
                    .buttonStyle(.bordered).accessibilityLabel("语音")
            }
        }
        .tint(Tint.blue)
        .controlSize(.large)
        .frame(maxWidth: 620)
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(.bar)
    }

    private var addButton: some View {
        Button { adding = true } label: {
            Label("添加待办", systemImage: "plus").frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .accessibilityIdentifier("today.add")
    }

    private var pendingToday: [XiaTodayItem] {
        let end = Calendar.current.dateInterval(of: .day, for: .now)?.end ?? .now
        return store.items.filter { !$0.isCompleted && ($0.placementDate ?? .distantPast) < end }.sorted(by: taskOrder)
    }

    private var upcoming: [XiaTodayItem] {
        let end = Calendar.current.dateInterval(of: .day, for: .now)?.end ?? .now
        return store.items.filter { !$0.isCompleted && ($0.placementDate ?? .distantPast) >= end }.sorted(by: taskOrder)
    }

    private var completed: [XiaTodayItem] {
        store.items.filter(\.isCompleted).sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }
    }

    private func taskOrder(_ a: XiaTodayItem, _ b: XiaTodayItem) -> Bool {
        let first = a.placementDate ?? .distantFuture
        let second = b.placementDate ?? .distantFuture
        return first == second ? a.createdAt < b.createdAt : first < second
    }

    private var invitations: [XiaInvitation] {
        let now = Date.now
        return store.invitations.filter { $0.expiresAt > now && XiaInvitationRefresh.sourceAllowed($0.evidence) }
    }

    private var invitationCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("待确认").font(.allo(.subheadline, .semibold)).foregroundStyle(.secondary)
            ForEach(invitations) { invitation in
                VStack(alignment: .leading, spacing: 8) {
                    Button { reviewing = invitation } label: {
                        HStack {
                            Text(XiaTodayPresentation.headline(
                                invitation.title,
                                time: XiaTodayPresentation.timeLabel(
                                    dueAt: invitation.dueAt, day: invitation.scheduleDay, wording: invitation.timeText
                                ),
                                unverified: invitation.scheduleDateUnverified
                            ))
                            .font(.allo(.body, .medium))
                            .lineLimit(1)
                            .foregroundStyle(.primary)
                            Spacer(minLength: 8)
                            Image(systemName: "chevron.right").foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Text(XiaTodayPresentation.evidenceLabel(invitation.evidence))
                        .foregroundStyle(.secondary)
                    HStack(spacing: 12) {
                        Button("加入待办") { confirm(invitation) }
                            .buttonStyle(.borderedProminent)
                            .disabled(confirmingInvitation != nil)
                        Button("忽略") { update { try store.dismissInvitation(id: invitation.id) } }
                            .buttonStyle(.borderless)
                    }
                }
                .font(.allo(.footnote))
                .padding(14)
                .background(Tint.fill, in: .rect(cornerRadius: 16))
            }
        }
    }

    private func confirm(_ invitation: XiaInvitation) {
        confirmingInvitation = invitation.id
        Task {
            defer { confirmingInvitation = nil }
            do {
                try await XiaInvitationRefresh.confirm(invitation, title: invitation.title, dueAt: invitation.dueAt)
                if let due = invitation.dueAt, due > .now { await lifecycle.requestReminderAuthorization() }
            } catch { self.error = error.localizedDescription }
        }
    }


    private func taskCard(_ tasks: [XiaTodayItem]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(tasks) { task in
                if task.id != tasks.first?.id { Divider().padding(.leading, 50) }
                taskRow(task)
            }
        }
        .background(Tint.fill, in: .rect(cornerRadius: 20))
        .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(Tint.line.opacity(0.7), lineWidth: 1) }
    }

    private func taskRow(_ item: XiaTodayItem) -> some View {
        let time = XiaTodayPresentation.timeLabel(dueAt: item.dueAt, day: item.scheduleDay, wording: item.scheduleText)
        let headline = XiaTodayPresentation.headline(item.title, time: time, unverified: item.scheduleDateUnverified,
                                                      recorded: item.dueAt == nil ? nil : item.scheduleText)
        return HStack(alignment: .center, spacing: 3) {
            Button {
                update {
                    try store.setCompleted(id: item.id, completed: !item.isCompleted)
                    if item.isCompleted { lifecycle.refreshReminders() }
                    else { lifecycle.cancelReminder(id: item.id) }
                }
            } label: {
                Image(systemName: item.isCompleted ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(item.isCompleted ? Tint.greenInk : Tint.blueText)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(item.isCompleted ? "重新打开 \(item.title)" : "完成 \(item.title)")
            Button {
                selectedItem = item
            } label: {
                HStack(spacing: 8) {
                    Text(headline)
                        .font(.allo(.body, .medium))
                        .lineLimit(1)
                        .strikethrough(item.isCompleted)
                        .foregroundStyle(item.isCompleted ? .secondary : .primary)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .padding(.trailing, 15)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(headline)
            .accessibilityHint("查看待办详情")

            .contextMenu {
                if !item.isCompleted, item.reminderEnabled, item.dueAt != nil || item.placeID != nil {
                    Button("以后别提醒", systemImage: "bell.slash") {
                        update {
                            try store.stopReminding(id: item.id)
                            lifecycle.cancelReminder(id: item.id)
                        }
                    }
                }
            }
        }
    }

    private func update(_ work: () throws -> Void) {
        do { try work() }
        catch { self.error = error.localizedDescription }
    }
}

@MainActor
struct XiaTodayQuickAdd: View {
    private enum ScheduleOption: Hashable {
        case automatic, recorded, today, tonight, tomorrow, precise, unspecified
    }

    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool
    @State private var title: String
    @State private var scheduleChoice: ScheduleOption
    @State private var date: Date
    @State private var venue: String
    @State private var address: String
    @State private var note: String
    @State private var placeID: UUID?
    @State private var error: String?
    @State private var dictation: Dictation?
    @State private var speechTask: Task<Void, Never>?
    @State private var listening = false
    @State private var startingSpeech = false
    @State private var dictationPrefix = ""
    @State private var savingInvitation = false
    private let invitation: XiaInvitation?
    private let evidence: XiaTodayEvidence?
    private let editing: XiaTodayItem?
    @State private var store = XiaTodayStore.shared
    private let lifecycle = XiaTodayLifecycle.shared

    init(suggestedTitle: String = "", evidence: XiaTodayEvidence? = nil) {
        _title = State(initialValue: suggestedTitle)
        _scheduleChoice = State(initialValue: evidence == nil ? .automatic : .unspecified)
        _date = State(initialValue: Date.now.addingTimeInterval(3600))
        _venue = State(initialValue: "")
        _address = State(initialValue: "")
        _note = State(initialValue: "")
        self.evidence = evidence
        invitation = nil
        editing = nil
    }

    init(reviewing invitation: XiaInvitation) {
        _title = State(initialValue: invitation.title)
        _scheduleChoice = State(initialValue: invitation.dueAt != nil ? .precise :
            (invitation.scheduleDay != nil || !invitation.timeText.isEmpty ? .recorded : .unspecified))
        _date = State(initialValue: invitation.dueAt ?? Self.initialTime(on: invitation.scheduleDay))
        _venue = State(initialValue: invitation.place ?? "")
        _address = State(initialValue: invitation.address ?? "")
        _note = State(initialValue: "")
        evidence = invitation.evidence
        self.invitation = invitation
        editing = nil
    }

    init(editing item: XiaTodayItem) {
        _title = State(initialValue: item.title)
        _scheduleChoice = State(initialValue: Self.scheduleOption(for: item))
        _date = State(initialValue: item.dueAt ?? Self.initialTime(on: item.scheduleDay))
        _venue = State(initialValue: item.invitationPlace ?? "")
        _address = State(initialValue: item.address ?? "")
        _note = State(initialValue: item.note ?? "")
        _placeID = State(initialValue: item.placeID)
        evidence = item.evidence
        invitation = nil
        editing = item
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(alignment: .top, spacing: 8) {
                        TextField("要做什么？", text: $title, axis: .vertical)
                            .focused($focused)
                            .lineLimit(2...5)
                            .accessibilityIdentifier("today.quick-add.title")
                        Button(listening ? "结束听写" : "听写", systemImage: listening ? "stop.circle.fill" : "mic") {
                            toggleDictation()
                        }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .disabled(startingSpeech)
                    }
                }
                Section("时间") {
                    Picker("安排", selection: $scheduleChoice) {
                        if editing == nil && invitation == nil {
                            Text("从标题识别").tag(ScheduleOption.automatic)
                        }
                        if let label = recordedLabel {
                            Text("保留 \(label)").tag(ScheduleOption.recorded)
                        }
                        Text("今天").tag(ScheduleOption.today)
                        Text("今晚").tag(ScheduleOption.tonight)
                        Text("明天").tag(ScheduleOption.tomorrow)
                        Text("具体时间").tag(ScheduleOption.precise)
                        Text("未安排").tag(ScheduleOption.unspecified)
                    }
                    .pickerStyle(.menu)
                    .accessibilityIdentifier("today.quick-add.schedule")
                    if scheduleChoice == .precise {
                        DatePicker("日期和时间", selection: $date, displayedComponents: [.date, .hourAndMinute])
                    } else if scheduleChoice == .automatic {
                        let plan = schedule
                        if let label = XiaTodayPresentation.timeLabel(dueAt: plan.dueAt, day: plan.day, wording: plan.text) {
                            LabeledContent(plan.dueAt == nil ? "安排（未设闹钟）" : "将于此时提醒", value: label)
                        }
                    }
                }
                Section("地点") {
                    TextField("餐馆或地点名称", text: $venue)
                    TextField("地址", text: $address)
                    if !store.places.isEmpty || placeID != nil {
                        Picker("到达提醒", selection: $placeID) {
                            Text("无").tag(nil as UUID?)
                            ForEach(store.places) { place in
                                let automatic = lifecycle.mode(for: place.id) == .arrivals
                                Text(automatic ? place.label : "\(place.label)（手动确认到达）").tag(Optional(place.id))
                            }
                            if let placeID, !store.places.contains(where: { $0.id == placeID }) {
                                Text("地点已移除").tag(Optional(placeID))
                            }
                        }
                    }
                }
                Section("备注") {
                    TextField("补充信息", text: $note, axis: .vertical)
                        .lineLimit(2...5)
                }
                if let evidence, editing == nil {
                    Section("来源") { XiaEvidenceLink(evidence: evidence) }
                }
                if let error { Text(error).foregroundStyle(.secondary) }
            }
            .navigationTitle(editing == nil ? "添加待办" : "编辑待办")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(editing == nil ? "添加" : "保存", action: save)
                        .accessibilityIdentifier("today.quick-add.save")
                        .disabled(clean(title) == nil || startingSpeech || savingInvitation)
                }
            }
        }
        .task { if title.isEmpty { focused = true } }
        .onChange(of: scheduleChoice) { old, new in
            if new == .precise, old != .precise, let day = day(for: old) {
                date = Self.initialTime(on: day)
            }
        }
        .onDisappear {
            speechTask?.cancel()
            dictation?.cancel()
        }
    }

    private var recordedDay: Date? { editing?.scheduleDay ?? invitation?.scheduleDay }
    private var recordedText: String? { clean(editing?.scheduleText ?? invitation?.timeText ?? "") }

    private var recordedLabel: String? {
        XiaTodayPresentation.timeLabel(dueAt: nil, day: recordedDay, wording: recordedText)
    }

    private var schedule: (dueAt: Date?, day: Date?, text: String?) {
        switch scheduleChoice {
        case .automatic:
            let now = Date.now
            let inferred = XiaInvitation.manualSchedule(in: title, now: now)
            let due = XiaInvitation.manualDueDate(in: title, now: now)
            return (due, inferred.day, inferred.text)
        case .recorded:
            return (nil, recordedDay, recordedText)
        case .today:
            return (nil, day(for: .today), "今天")
        case .tonight:
            return (nil, day(for: .tonight), "今晚")
        case .tomorrow:
            return (nil, day(for: .tomorrow), "明天")
        case .precise:
            let unchanged = date == (editing?.dueAt ?? invitation?.dueAt)
            return (date, unchanged ? recordedDay : nil, unchanged ? recordedText : nil)
        case .unspecified:
            return (nil, nil, nil)
        }
    }

    private static func scheduleOption(for item: XiaTodayItem) -> ScheduleOption {
        if item.dueAt != nil { return .precise }
        if item.scheduleDay != nil || item.scheduleText != nil { return .recorded }
        return .unspecified
    }

    private static func initialTime(on day: Date?) -> Date {
        let nextHour = Date.now.addingTimeInterval(3600)
        guard let day, let time = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: day) else {
            return nextHour
        }
        return max(time, nextHour)
    }

    private func day(for option: ScheduleOption) -> Date? {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        switch option {
        case .automatic: return XiaInvitation.manualSchedule(in: title).day
        case .recorded: return recordedDay
        case .today, .tonight: return today
        case .tomorrow: return calendar.date(byAdding: .day, value: 1, to: today)
        case .precise, .unspecified: return nil
        }
    }

    private func clean(_ value: String) -> String? {
        let value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    private func save() {
        guard let title = clean(title) else { return }
        let plan = schedule
        let previousDue = editing?.dueAt ?? invitation?.dueAt
        if let due = plan.dueAt, due != previousDue, due <= .now {
            error = "请选择未来的提醒时间。"
            return
        }
        let venue = clean(venue)
        let address = clean(address)
        let note = clean(note)
        let wantsReminder = plan.dueAt.map { $0 > .now } == true || placeID != nil
        if let editing {
            let coordinates = venue == editing.invitationPlace && address == editing.address ? editing.coordinates : nil
            let changedReminder = editing.dueAt != plan.dueAt || editing.placeID != placeID
            do {
                try store.updateItem(
                    id: editing.id, title: title, dueAt: plan.dueAt, scheduleDay: plan.day, scheduleText: plan.text,
                    invitationPlace: venue, address: address, coordinates: coordinates, note: note, placeID: placeID
                )
                dismiss()
                if changedReminder {
                    lifecycle.cancelReminder(id: editing.id)
                    if wantsReminder, let updated = store.items.first(where: { $0.id == editing.id }),
                       updated.reminderEnabled, !updated.isCompleted {
                        Task { await lifecycle.requestReminderAuthorization() }
                    }
                }
            } catch { self.error = error.localizedDescription }
            return
        }

        let details = XiaTodayDetails(
            scheduleDay: plan.day, scheduleText: plan.text, invitationPlace: venue, address: address, note: note
        )
        if let invitation {
            savingInvitation = true
            Task {
                defer { savingInvitation = false }
                do {
                    try await XiaInvitationRefresh.confirm(invitation, title: title, dueAt: plan.dueAt, placeID: placeID, details: details)
                    dismiss()
                    if wantsReminder { await lifecycle.requestReminderAuthorization() }
                } catch { self.error = error.localizedDescription }
            }
            return
        }
        do {
            try store.add(title: title, dueAt: plan.dueAt, placeID: placeID, evidence: evidence, details: details)
            dismiss()
            if wantsReminder { Task { await lifecycle.requestReminderAuthorization() } }
        } catch { self.error = error.localizedDescription }
    }


    private func toggleDictation() {
        if let dictation, listening {
            listening = false
            speechTask = Task {
                let heard = await dictation.finish()
                guard !Task.isCancelled else { return }
                if !heard.isEmpty { title = dictationPrefix + heard }
                self.dictation = nil
            }
            return
        }
        startingSpeech = true
        let base = title.trimmingCharacters(in: .whitespacesAndNewlines)
        dictationPrefix = base.isEmpty ? "" : base + " "
        speechTask = Task {
            defer { startingSpeech = false }
            guard await Dictation.allowed(), !Task.isCancelled else {
                if !Task.isCancelled { error = "请允许麦克风和语音识别权限。" }
                return
            }
            guard let recognizer = SFSpeechRecognizer(), recognizer.supportsOnDeviceRecognition else {
                error = "当前语言的本地听写不可用。"
                return
            }
            let engine = Dictation()
            engine.onHeard = { heard in if !heard.isEmpty { title = dictationPrefix + heard } }
            do {
                try engine.listen()
                dictation = engine
                listening = true
                error = nil
            } catch { self.error = error.localizedDescription }
        }
    }
}
