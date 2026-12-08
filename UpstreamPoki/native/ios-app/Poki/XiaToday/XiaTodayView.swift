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
    @State private var editing: XiaTodayItem?
    @State private var reviewing: XiaInvitation?
    @State private var confirmingInvitation: String?
    @State private var showingCompleted = false
    @State private var error: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                heading
                if let error = store.loadError {
                    Label("待办暂时无法读取 · \(error)", systemImage: "exclamationmark.circle")
                        .font(.allo(.footnote)).foregroundStyle(.secondary)
                } else if pendingToday.isEmpty {
                    Label("没有待办", systemImage: "checkmark.circle")
                        .font(.allo(.body)).foregroundStyle(.secondary)
                        .padding(.vertical, 22)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else { taskCard(pendingToday) }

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
        .sheet(item: $editing) { item in XiaTodayQuickAdd(editing: item) }
        .sheet(item: $reviewing) { invitation in XiaTodayQuickAdd(reviewing: invitation) }
        .alert("待办", isPresented: .init(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("好", role: .cancel) {}
        } message: { Text(error ?? "") }
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active { lifecycle.start() }
        }
    }

    private var heading: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 3) {
                Text("今天").font(.allo(.largeTitle, .bold))
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("today.title")
                Text(Date.now, format: .dateTime.month().day().weekday(.wide))
                    .font(.allo(.subheadline)).foregroundStyle(Tint.homeSecondary)
            }
            Spacer(minLength: 12)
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
    }

    private var pendingToday: [XiaTodayItem] {
        let end = Calendar.current.dateInterval(of: .day, for: .now)?.end ?? .now
        return store.items.filter { !$0.isCompleted && ($0.dueAt ?? .distantPast) < end }.sorted(by: taskOrder)
    }

    private var upcoming: [XiaTodayItem] {
        let end = Calendar.current.dateInterval(of: .day, for: .now)?.end ?? .now
        return store.items.filter { !$0.isCompleted && ($0.dueAt ?? .distantPast) >= end }.sorted(by: taskOrder)
    }

    private var completed: [XiaTodayItem] {
        store.items.filter(\.isCompleted).sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }
    }

    private func taskOrder(_ a: XiaTodayItem, _ b: XiaTodayItem) -> Bool {
        let first = a.dueAt ?? .distantFuture
        let second = b.dueAt ?? .distantFuture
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
                        VStack(alignment: .leading, spacing: 4) {
                            Text(invitation.title).font(.allo(.body, .medium)).foregroundStyle(.primary)
                            Label(invitation.place, systemImage: "location")
                            if let due = invitation.dueAt {
                                Label(due.formatted(date: .abbreviated, time: .shortened), systemImage: "calendar")
                            } else {
                                Label("\(invitation.timeText) · 日期或时段待核对", systemImage: "calendar")
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    HStack(spacing: 12) {
                        if let due = invitation.dueAt {
                            Button("加入待办") { confirm(invitation, due: due) }
                                .buttonStyle(.borderedProminent)
                                .disabled(confirmingInvitation != nil)
                        } else {
                            Button("核对时间") { reviewing = invitation }
                                .buttonStyle(.bordered)
                        }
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

    private func confirm(_ invitation: XiaInvitation, due: Date) {
        confirmingInvitation = invitation.id
        Task {
            defer { confirmingInvitation = nil }
            do {
                try await XiaInvitationRefresh.confirm(invitation, title: invitation.title, dueAt: due)
                await lifecycle.requestReminderAuthorization()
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
        HStack(alignment: .center, spacing: 3) {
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
                editing = item
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.title)
                        .font(.allo(.body, .medium))
                        .strikethrough(item.isCompleted)
                        .foregroundStyle(item.isCompleted ? .secondary : .primary)
                    if let due = item.dueAt {
                        Label(due.formatted(date: .abbreviated, time: .shortened), systemImage: "calendar")
                            .font(.allo(.caption)).foregroundStyle(.secondary)
                    }
                    if let place = item.invitationPlace {
                        Label(place, systemImage: "mappin").font(.allo(.caption)).foregroundStyle(.secondary)
                    }
                    if let id = item.placeID, let place = store.places.first(where: { $0.id == id }), place.label != item.invitationPlace {
                        Label(place.label, systemImage: "location").font(.allo(.caption)).foregroundStyle(.secondary)
                    }
                    if let evidence = item.evidence {
                        switch evidence {
                        case .history(_, _, let at):
                            Label("屏幕历史 · \(at.formatted(date: .abbreviated, time: .shortened))", systemImage: "rectangle.on.rectangle")
                                .foregroundStyle(.secondary)
                        case .notification(_, _, let at):
                            Label("通知 · \(at.formatted(date: .abbreviated, time: .shortened))", systemImage: "bell")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .font(.allo(.caption))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 10)
                .padding(.trailing, 15)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("编辑待办")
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
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool
    @State private var title: String
    @State private var date = Date.now.addingTimeInterval(3600)
    @State private var timed = false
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
    private let store = XiaTodayStore.shared
    private let lifecycle = XiaTodayLifecycle.shared

    init(suggestedTitle: String = "", evidence: XiaTodayEvidence? = nil) {
        _title = State(initialValue: suggestedTitle)
        self.evidence = evidence
        self.invitation = nil
        editing = nil
    }

    init(reviewing invitation: XiaInvitation) {
        _title = State(initialValue: invitation.title)
        if let due = invitation.dueAt {
            _date = State(initialValue: due)
            _timed = State(initialValue: true)
        }
        evidence = invitation.evidence
        self.invitation = invitation
        editing = nil
    }

    init(editing item: XiaTodayItem) {
        _title = State(initialValue: item.title)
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
                            .focused($focused).lineLimit(2...5)
                        Button(listening ? "结束听写" : "听写", systemImage: listening ? "stop.circle.fill" : "mic") {
                            toggleDictation()
                        }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .disabled(startingSpeech)
                    }
                }
                if let place = editing?.invitationPlace ?? invitation?.place {
                    Section {
                        Label(place, systemImage: "mappin")
                        if let invitation, invitation.dueAt == nil {
                            Text("消息写的是「\(invitation.timeText)」。请设置确认后的日期和时间。")
                                .font(.allo(.footnote)).foregroundStyle(.secondary)
                        }
                    }
                }
                if let item = editing {
                    if item.dueAt != nil || item.placeID != nil {
                        Section("提醒") {
                            if let dueAt = item.dueAt {
                                Text(dueAt, format: .dateTime.month().day().hour().minute())
                            }
                            if let id = item.placeID, let place = store.places.first(where: { $0.id == id }) {
                                Label(place.label, systemImage: "location")
                            }
                            if !item.isCompleted, item.reminderEnabled {
                                Button("停止提醒", systemImage: "bell.slash") {
                                    do {
                                        try store.stopReminding(id: item.id)
                                        lifecycle.cancelReminder(id: item.id)
                                    } catch { self.error = error.localizedDescription }
                                }
                                .disabled(store.items.first(where: { $0.id == item.id })?.reminderEnabled != true)
                            }
                        }
                    }
                } else {
                    Section {
                        Toggle("定时提醒", isOn: $timed)
                        if timed {
                            DatePicker("提醒时间", selection: $date, in: .now..., displayedComponents: [.date, .hourAndMinute])
                        } else if invitation == nil, let proposed = XiaTodayInput.proposedDate(in: title) {
                            Button {
                                date = proposed
                                timed = true
                            } label: { Label(proposed.formatted(date: .abbreviated, time: .shortened), systemImage: "calendar.badge.plus") }
                        }
                        Picker("到达提醒", selection: $placeID) {
                            Text("无").tag(nil as UUID?)
                            ForEach(store.places) { place in Text(place.label).tag(Optional(place.id)) }
                        }
                        if placeID == nil, let proposed = store.places.first(where: { title.contains($0.label) }) {
                            Button("到达 \(proposed.label) 时提醒", systemImage: "location") { placeID = proposed.id }
                        }
                    }
                }
                if let error { Text(error).foregroundStyle(.secondary) }
            }
            .navigationTitle(editing == nil ? "添加待办" : "编辑待办")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(editing == nil ? "添加" : "保存", action: save)
                        .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || startingSpeech || savingInvitation || (invitation != nil && !timed))
                }
            }
        }
        .task { if title.isEmpty { focused = true } }
        .onDisappear {
            speechTask?.cancel()
            dictation?.cancel()
        }
    }

    private func save() {
        if let editing {
            do {
                try store.rename(id: editing.id, title: title)
                dismiss()
            } catch { self.error = error.localizedDescription }
            return
        }
        if timed, date <= .now {
            error = "请选择未来的提醒时间。"
            return
        }
        if let invitation {
            savingInvitation = true
            Task {
                defer { savingInvitation = false }
                do {
                    try await XiaInvitationRefresh.confirm(invitation, title: title, dueAt: date, placeID: placeID)
                    dismiss()
                    await lifecycle.requestReminderAuthorization()
                } catch { self.error = error.localizedDescription }
            }
            return
        }
        do {
            try store.add(title: title, dueAt: timed ? date : nil, placeID: placeID, evidence: evidence)
            dismiss()
            if timed || placeID != nil { Task { await lifecycle.requestReminderAuthorization() } }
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

enum XiaTodayInput {
    static func proposedDate(in title: String, now: Date = .now, calendar: Calendar = .current) -> Date? {
        for (word, offset) in [("今天", 0), ("明天", 1), ("后天", 2)] {
            guard let range = title.range(of: word) else { continue }
            let following = String(title[range.upperBound...].prefix(12))
            if let day = calendar.date(byAdding: .day, value: offset, to: now),
               let clock = clock(in: following),
               let date = calendar.date(bySettingHour: clock.hour, minute: clock.minute, second: 0, of: day),
               date > now { return date }
        }
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue) else { return nil }
        let range = NSRange(title.startIndex..., in: title)
        guard let match = detector.firstMatch(in: title, range: range), let date = match.date, date > now else { return nil }
        let pieces = calendar.dateComponents([.hour, .minute], from: date)
        return pieces.hour == 0 && pieces.minute == 0 ? nil : date
    }

    private static func clock(in text: String) -> (hour: Int, minute: Int)? {
        let periods = [("凌晨", 6), ("早上", 9), ("上午", 9), ("中午", 12), ("下午", 15), ("傍晚", 18), ("晚上", 19)]
        let period = periods.first { text.hasPrefix($0.0) }
        let tail = period.map { String(text.dropFirst($0.0.count)) } ?? text
        let pattern = #"^\s*(\d{1,2})(?:点|时|[:：])(\d{1,2}|半)?"#
        if let matcher = try? NSRegularExpression(pattern: pattern),
           let match = matcher.firstMatch(in: tail, range: NSRange(tail.startIndex..., in: tail)),
           let hours = Range(match.range(at: 1), in: tail), let rawHour = Int(tail[hours]) {
            let hour = (period?.1 ?? 0) >= 12 && rawHour < 12 ? rawHour + 12 : rawHour
            let minutes = Range(match.range(at: 2), in: tail).map { String(tail[$0]) } ?? ""
            let minute = minutes == "半" ? 30 : Int(minutes) ?? 0
            return (0..<24).contains(hour) && (0..<60).contains(minute) ? (hour, minute) : nil
        }
        return period.map { ($0.1, 0) }
    }
}
