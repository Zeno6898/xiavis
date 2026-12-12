import SwiftUI
import UserNotifications
import UIKit

/// A day-only task stays current through local midnight. A precise deadline
/// moves to overdue as soon as the time passes. Never date an old chat by guess.
struct XiaTodayAgenda {
    private(set) var today: [XiaTodayItem] = []
    private(set) var overdue: [XiaTodayItem] = []
    private(set) var upcoming: [XiaTodayItem] = []
    private(set) var completed: [XiaTodayItem] = []
    private(set) var waiting: [XiaTodayItem] = []
    private(set) var review: [XiaTodayItem] = []
    private(set) var withdrawn: [XiaTodayItem] = []
    private(set) var nextChange: Date
    private(set) var priorities: [XiaTodayItem] = []
    private(set) var conflict: [XiaTodayItem] = []
    private(set) var priorityReason: String?
    private(set) var priorityChange = Date.distantFuture
    private(set) var conflictsToday: [XiaTodayItem] = []
    private(set) var conflictsTomorrow: [XiaTodayItem] = []
    private(set) var checkBack: [XiaTodayItem] = []

    // The hero and "今天先做什么" share one priority order. Tomorrow's
    // conflict must not suppress today's card. Never feature a review or wait.
    var featured: XiaTodayItem? {
        guard conflictsToday.isEmpty, let first = priorities.first,
              today.contains(where: { $0.id == first.id }) else { return nil }
        return first
    }

    var pickups: [XiaTodayItem] {
        (today + overdue + upcoming).filter { $0.follow?.kind == .pickup || $0.follow?.kind == .parcel }
    }

    var commitments: [XiaTodayItem] {
        (today + overdue + upcoming).filter { $0.follow?.kind == .commitment }
    }

    init(items: [XiaTodayItem], now: Date, calendar: Calendar = .current, visits: [XiaTodayVisit] = []) {
        let start = calendar.startOfDay(for: now)
        let end = calendar.dateInterval(of: .day, for: now)?.end ?? now.addingTimeInterval(3600)
        nextChange = end
        for item in items {
            if item.inactive(at: now) { continue }
            if !item.isCompleted, let expiry = item.follow?.expiresAt, expiry > now {
                nextChange = min(nextChange, expiry)
            }
            if item.cancelled {
                withdrawn.append(item)
            } else if item.isCompleted {
                completed.append(item)
            } else if item.needsReview {
                review.append(item)
            } else if item.awaitingProgress {
                waiting.append(item)
                if let deadline = item.expectedProgress(calendar: calendar) {
                    if deadline <= now { checkBack.append(item) }
                    else { nextChange = min(nextChange, deadline) }
                }
            } else if let date = item.placementDate, date >= end {
                upcoming.append(item)
            } else if let date = item.placementDate, date < start || (item.dueAt != nil && date <= now) {
                overdue.append(item)
            } else {
                today.append(item)
                if let due = item.dueAt { nextChange = min(nextChange, due) }
            }
        }
        today.sort(by: Self.earlierFirst)
        upcoming.sort(by: Self.earlierFirst)
        waiting.sort(by: Self.earlierFirst)
        checkBack.sort(by: Self.earlierFirst)
        if !checkBack.isEmpty {
            let earlierIDs = Set(checkBack.map(\.id))
            waiting = checkBack + waiting.filter { !earlierIDs.contains($0.id) }
        }
        review.sort { $0.createdAt > $1.createdAt }
        withdrawn.sort { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }
        overdue.sort { ($0.placementDate ?? .distantPast) > ($1.placementDate ?? .distantPast) }
        completed.sort { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }

        // Explicit clocks only. A day or a period of the day never stands for midnight.
        let horizon = calendar.date(byAdding: .day, value: 1, to: end) ?? end
        let timed = (today + upcoming).filter { ($0.dueAt ?? .distantFuture) < horizon }
        for (a, b) in zip(timed, timed.dropFirst()) {
            if let t1 = a.dueAt, let t2 = b.dueAt, t2.timeIntervalSince(t1) < 1800 {
                if conflict.isEmpty { conflict = [a, b] }
                if t1 < end && conflictsToday.isEmpty { conflictsToday = [a, b] }
                if t2 >= end && conflictsTomorrow.isEmpty { conflictsTomorrow = [a, b] }
            }
        }
        let ordered = today + overdue
        priorities = ordered
        let arrival = visits.last { !$0.historical && $0.at <= now }
        let soon = today.first { $0.dueAt != nil }
        if let clock = soon?.dueAt, clock.timeIntervalSince(now) > 3600 {
            priorityChange = clock.addingTimeInterval(-3600)
        }
        let pick: XiaTodayItem?
        if let soon, let clock = soon.dueAt, clock.timeIntervalSince(now) <= 3600 {
            pick = soon
            priorityReason = "一小时内到点"
        } else if let arrival, arrival.kind == .arrival, now.timeIntervalSince(arrival.at) < 7200,
                  let nearby = ordered.first(where: { $0.placeID == arrival.placeID && $0.createdAt <= arrival.at }) {
            pick = nearby
            priorityReason = "刚到过相关地点"
            priorityChange = min(priorityChange, arrival.at.addingTimeInterval(7200))
        } else if let meal = today.first(where: { $0.follow?.kind == .pickup }) {
            pick = meal
            priorityReason = "餐品已备好"
        } else if let late = overdue.first {
            pick = late
            priorityReason = "已过时间"
        } else {
            pick = soon ?? ordered.first
        }
        if let pick {
            priorities = [pick] + ordered.filter { $0.id != pick.id }
            if priorityReason != nil, today.contains(where: { $0.id == pick.id }) {
                today = [pick] + today.filter { $0.id != pick.id }
            }
        }
    }

    private static func earlierFirst(_ a: XiaTodayItem, _ b: XiaTodayItem) -> Bool {
        let first = a.placementDate ?? .distantFuture
        let second = b.placementDate ?? .distantFuture
        return first == second ? a.createdAt > b.createdAt : first < second
    }
}

@MainActor
enum XiaTodayAction {
    static func ignore(_ id: UUID) throws {
        try XiaTodayStore.shared.ignoreFollowUp(id)
        XiaTodayLifecycle.shared.cancelReminder(id: id)
    }

    static func accept(_ id: UUID) throws {
        try XiaTodayStore.shared.acceptFollowUp(id)
        if let item = XiaTodayStore.shared.items.first(where: { $0.id == id }),
           (item.dueAt ?? .distantPast) > .now || item.placeID != nil {
            Task { await XiaTodayLifecycle.shared.requestReminderAuthorization() }
        }
    }

    static func setCompleted(_ completed: Bool, id: UUID) throws {
        try XiaTodayStore.shared.setCompleted(id: id, completed: completed)
        if completed { XiaTodayLifecycle.shared.cancelReminder(id: id) }
        else { XiaTodayLifecycle.shared.refreshReminders() }
    }
}

@MainActor
struct XiaTodayView: View {
    let openChat: () -> Void
    let openVoice: () -> Void
    let openSenses: () -> Void
    let openMemory: () -> Void
    let openPlaces: () -> Void
    let openSettings: () -> Void

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.openURL) private var openURL
    @State private var store = XiaTodayStore.shared
    @State private var lifecycle = XiaTodayLifecycle.shared
    @State private var travel = XiaTravelStore.shared
    @State private var controlUnavailable = false
    @State private var expandedTrips = false
    @State private var adding = false
    @State private var selectedItem: XiaTodayItem?
    @State private var editing: XiaTodayItem?
    @State private var reviewing: XiaInvitation?
    @State private var confirmingInvitation: String?
    @State private var showingCompleted = false
    @State private var showingAllWaiting = false
    @State private var showingWithdrawn = false
    @State private var comparing = false
    @State private var showingAllOverdue = false
    @State private var showingAllInvitations = false
    @State private var showingAllUpcoming = false
    @State private var latestChange: XiaTodayItem?
    @State private var reusedID: UUID?
    @State private var asOf = Date.now
    @State private var error: String?

    var body: some View {
        let agenda = XiaTodayAgenda(items: store.items.filter { XiaTodayCommand.visible($0) }, now: asOf, visits: store.visits)
        let invitations = store.invitations.filter { $0.expiresAt > asOf && XiaInvitationRefresh.sourceAllowed($0.evidence) }
        let trips = XiaTravelStore.active(travel.plans, now: asOf)
        let nextTrip = trips.flatMap { [$0.departureAt, $0.nextTripChange] }
            .compactMap { $0 }.filter { $0 > asOf }.min() ?? .distantFuture
        let nextChange = min(agenda.nextChange, agenda.priorityChange, invitations.map(\.expiresAt).min() ?? .distantFuture, nextTrip)
        ScrollView {
            VStack(alignment: .leading, spacing: 19) {
                VStack(alignment: .leading, spacing: 0) {
                    heading
                    XiaCaptureSetupHint()
                }
                if !agenda.waiting.isEmpty || !agenda.review.isEmpty || !agenda.conflict.isEmpty {
                    Text("今天 \(agenda.today.count) 件 · 等进展 \(agenda.waiting.count) 件")
                        .font(.subheadline.weight(.medium)).monospacedDigit()
                        .foregroundStyle(XiaStyle.secondary)
                        .padding(.bottom, -6)
                }
                if !agenda.conflict.isEmpty { compareTimes(agenda.conflict) }
                if let open = agenda.checkBack.first {
                    Button { selectedItem = open } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Label("可以跟进 · " + open.title, systemImage: XiaStatusGlyph.Kind.waiting.symbol)
                                .font(.subheadline.weight(.semibold)).foregroundStyle(XiaStyle.waiting)
                            Text("已过约定时间，已保存的记录里还没看到结果。")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .padding(15).xiaSurface(radius: 17)
                    }.buttonStyle(.plain)
                }
                if !trips.isEmpty { tripSection(trips) }
                if let problem = travel.loadError {
                    Label("行程暂时无法读取 · " + problem, systemImage: "exclamationmark.circle")
                        .font(.allo(.footnote)).foregroundStyle(.secondary)
                }
                if let error = store.loadError {
                    Label("待办暂时无法读取 · \(error)", systemImage: "exclamationmark.circle")
                        .font(.allo(.footnote)).foregroundStyle(.secondary)
                } else if !agenda.today.isEmpty {
                    todayCards(agenda)
                } else if agenda.overdue.isEmpty && invitations.isEmpty && agenda.review.isEmpty && agenda.waiting.isEmpty && trips.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "checkmark.circle")
                            .font(.system(size: 27, weight: .regular))
                            .foregroundStyle(XiaStyle.waiting)
                            .frame(width: 56, height: 56)
                            .background(XiaStyle.waiting.opacity(0.08), in: Circle())
                            .accessibilityHidden(true)
                        Text("今天暂无待办").font(.body.weight(.medium)).foregroundStyle(XiaStyle.secondary)
                    }
                    .padding(.vertical, 40)
                    .frame(maxWidth: .infinity)
                }

                if !agenda.overdue.isEmpty {
                    taskSection("逾期", tasks: agenda.overdue, expanded: $showingAllOverdue)
                }
                if !agenda.waiting.isEmpty {
                    taskSection("等进展", tasks: agenda.waiting, expanded: $showingAllWaiting)
                }
                if !invitations.isEmpty || !agenda.review.isEmpty { invitationCard(invitations, suggestions: agenda.review) }
                if !agenda.upcoming.isEmpty {
                    taskSection("之后", tasks: agenda.upcoming, expanded: $showingAllUpcoming)
                }
                if !agenda.withdrawn.isEmpty {
                    DisclosureGroup("已取消 \(agenda.withdrawn.count)", isExpanded: $showingWithdrawn) {
                        taskCard(agenda.withdrawn).padding(.top, 8)
                    }
                    .font(.allo(.subheadline, .semibold))
                }
                if !agenda.completed.isEmpty {
                    DisclosureGroup("已完成 \(agenda.completed.count)", isExpanded: $showingCompleted) {
                        taskCard(agenda.completed).padding(.top, 8)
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
            .padding(.horizontal, 19)
            .padding(.top, 18)
            .padding(.bottom, 20)
            .frame(maxWidth: .infinity)
        }
        .background(XiaStyle.canvas.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .tint(XiaStyle.accent)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                if let action = store.reviewChange, store.canUndo(action) {
                    reviewResult(action)
                } else if let change = latestChange,
                   let item = store.items.first(where: { $0.id == change.id && $0.completedAt == change.completedAt }),
                   XiaTodayCommand.visible(item) {
                    resultBar(item)
                }
                actions
            }
        }
        .sheet(isPresented: $adding) {
            XiaTodayQuickAdd(onAdded: { reusedID = nil; latestChange = $0 }, onExisting: {
                reusedID = $0.id
                latestChange = $0
            })
        }
        .sheet(item: $selectedItem) { item in XiaTodayDetail(itemID: item.id) }
        .sheet(item: $editing) { item in XiaTodayQuickAdd(editing: item) }
        .sheet(item: $reviewing) { invitation in
            XiaTodayQuickAdd(reviewing: invitation, onAdded: { latestChange = $0 })
        }
        .alert("待办", isPresented: .init(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("好", role: .cancel) {}
        } message: { Text(error ?? "") }
        .onAppear { asOf = .now }
        .onChange(of: store.reviewChange?.id) { _, token in
            if token != nil { latestChange = nil; reusedID = nil }
        }
        .onChange(of: latestChange?.id) { _, id in
            if id != nil, let token = store.reviewChange?.id { store.clearDecision(token) }
        }
        .onChange(of: store.items) { _, _ in asOf = .now }
        .onChange(of: store.visits.last) { _, _ in asOf = .now }
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active {
                asOf = .now
                lifecycle.start()
            }
        }
        .task(id: nextChange) {
            // Wake only when an item changes sections, an invitation expires or the day changes.
            let delay = max(0, nextChange.timeIntervalSinceNow)
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            asOf = .now
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            asOf = .now
            XiaInvitationRefresh.shared.schedule()
            XiaTripRefresh.shared.schedule()
            XiaFollowRefresh.shared.schedule()
        }
    }

    private var heading: some View {
        let layout = typeSize >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(alignment: .top))
        return layout {
            VStack(alignment: .leading, spacing: 4) {
                Text("今天").font(.largeTitle.weight(.semibold)).foregroundStyle(XiaStyle.ink)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("today.title")
                Text(asOf, format: .dateTime.month().day().weekday(.wide))
                    .font(.subheadline).foregroundStyle(XiaStyle.secondary)
            }
            if typeSize < .xxLarge { Spacer(minLength: 12) }
            headingActions.padding(.top, 4)
        }
    }

    private var headingActions: some View {
        HStack(spacing: 8) {
            NavigationLink {
                XiaLocalSummaryPage()
            } label: {
                Label("本地摘要", systemImage: "text.alignleft")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(XiaStyle.ink)
                    .padding(.horizontal, 13)
                    .frame(minHeight: 38)
                    .xiaSurface(radius: 21)
                    .frame(minHeight: 44).contentShape(Rectangle())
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
                Divider()
                Button("打开控机 App", systemImage: "arrow.up.forward.app") {
                    // App-specific external handoff. The in-app URL handler also understands
                    // legacy session links, so use the system here and pass no user content.
                    guard let url = URL(string: "poki://chat") else { return }
                    UIApplication.shared.open(url, options: [:]) { opened in
                        if !opened { controlUnavailable = true }
                    }
                }
                .accessibilityHint("切换至独立应用，不传入对话、待办或录音")
                .accessibilityIdentifier("today.open.companion")
            } label: {
                Image(systemName: "ellipsis")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(XiaStyle.ink)
                    .frame(width: 38, height: 38).xiaSurface(radius: 19)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("更多")
            .accessibilityIdentifier("today.more")
            .alert("未能打开控机 App", isPresented: $controlUnavailable) {
                Button("知道了", role: .cancel) {}
            } message: {
                Text("请确认原来的控机 App 已安装且可以打开。xiavis 的待办、语音和外部授权仍可单独使用。")
            }
        }
    }

    @ViewBuilder
    private func inputLabel(_ title: LocalizedStringKey, symbol: String) -> some View {
        if typeSize.isAccessibilitySize {
            Label(title, systemImage: symbol).labelStyle(.iconOnly)
        } else {
            ViewThatFits(in: .horizontal) {
                Label(title, systemImage: symbol).fixedSize()
                Text(title).fixedSize()
            }
        }
    }

    private var actions: some View {
        HStack(spacing: 10) {
            Button(action: openVoice) {
                inputLabel("语音", symbol: "waveform")
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .foregroundStyle(.white)
                    .background(XiaStyle.navy, in: Capsule())
            }
            .accessibilityLabel("语音")
            .accessibilityIdentifier("today.voice")
            Button(action: openChat) {
                inputLabel("对话", symbol: "bubble.left")
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .foregroundStyle(XiaStyle.ink)
                    .xiaSurface(radius: 25)
            }
            .accessibilityLabel("对话")
            .accessibilityIdentifier("today.chat")
            Button { adding = true } label: {
                Image(systemName: "plus").font(.title3.weight(.regular))
                    .foregroundStyle(XiaStyle.ink)
                    .frame(width: 50, height: 50).xiaSurface(radius: 25)
            }
            .accessibilityLabel("添加待办")
            .accessibilityIdentifier("today.add")
        }
        .font(.body.weight(.medium))
        .buttonStyle(.plain)
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .frame(maxWidth: 620)
        .padding(.horizontal, 19)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background(.regularMaterial)
    }

    private func tripSection(_ plans: [XiaTravelPlan]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            let inProgress = plans.contains { ($0.departureAt ?? .distantFuture) <= asOf }
            sectionHeader(inProgress ? "行程" : "待出行", count: plans.count, limit: 2, expanded: $expandedTrips)
            ForEach(expandedTrips ? plans : Array(plans.prefix(2))) { plan in
                NavigationLink {
                    XiaTravelPlanDetail(id: plan.id)
                } label: {
                    XiaTripCard(plan: plan, now: asOf)
                        .padding(16)
                        .xiaSurface()
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("查看行程与票据来源")
                .accessibilityIdentifier("today.trip")
            }
        }
    }

    private func reviewResult(_ change: XiaTodayStore.ReviewChange) -> some View {
        HStack(spacing: 12) {
            Text(change.label).foregroundStyle(XiaStyle.ink)
            Spacer(minLength: 4)
            Button("撤销") {
                update {
                    if let id = try store.undoDecision(change.id) { lifecycle.cancelReminder(id: id) }
                    lifecycle.refreshReminders()
                    XiaFollowRefresh.shared.schedule()
                }
            }
            .frame(minWidth: 44, minHeight: 44)
            .accessibilityIdentifier("today.review-undo")
        }
        .font(.subheadline.weight(.medium))
        .padding(.horizontal, 18)
        .frame(maxWidth: 620)
        .xiaSurface(radius: 16)
        .padding(.horizontal, 16)
        .padding(.bottom, 6)
    }

    private func resultBar(_ item: XiaTodayItem) -> some View {
        let verb = item.isCompleted ? "已完成" : reusedID == item.id ? "已在待办中" : "已添加"
        return HStack {
            Label(verb + " · " + item.title, systemImage: "checkmark.circle.fill")
                .lineLimit(1)
            Spacer(minLength: 8)
            if item.isCompleted {
                Button("撤销") {
                    update {
                        guard store.items.contains(where: { $0.id == item.id && $0.completedAt == item.completedAt }) else { return }
                        try XiaTodayAction.setCompleted(false, id: item.id)
                        latestChange = nil
                    }
                }
                .frame(minHeight: 44)
                .accessibilityIdentifier("today.undo")
            } else {
                Button("查看") {
                    latestChange = nil
                    selectedItem = item
                }
                .frame(minHeight: 44)
                .accessibilityIdentifier("today.view-added")
            }
        }
        .font(.allo(.subheadline, .medium))
        .padding(.horizontal, 20)
        .frame(maxWidth: 620)
        .background(.regularMaterial, in: .rect(cornerRadius: 16))
        .padding(.horizontal, 16)
        .padding(.bottom, 6)
        .task(id: item.completedAt ?? item.createdAt) {
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled, latestChange?.id == item.id { latestChange = nil }
        }
    }

    private func sectionHeader(_ name: String, count: Int, limit: Int, expanded: Binding<Bool>) -> some View {
        HStack {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text(name).font(.subheadline.weight(.semibold)).foregroundStyle(XiaStyle.ink)
                Text("\(count)").font(.footnote.weight(.medium)).monospacedDigit().foregroundStyle(XiaStyle.secondary)
            }
            .padding(.leading, 3)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Spacer()
            if count > limit {
                Button(expanded.wrappedValue ? "收起" : "查看全部") {
                    expanded.wrappedValue.toggle()
                }
                .frame(minHeight: 44)
                .accessibilityLabel(expanded.wrappedValue ? "收起\(name)" : "查看全部\(name)")
            }
        }
        .font(.allo(.subheadline, .semibold))
    }

    private func taskSection(_ name: String, tasks: [XiaTodayItem], expanded: Binding<Bool>) -> some View {
        let limit = 3
        return VStack(alignment: .leading, spacing: 8) {
            sectionHeader(name, count: tasks.count, limit: limit, expanded: expanded)
            taskCard(expanded.wrappedValue ? tasks : Array(tasks.prefix(limit)))
        }
    }

    private func compareTimes(_ tasks: [XiaTodayItem]) -> some View {
        let title = tasks.first?.dueAt == tasks.last?.dueAt ? "时间重叠" : "时间靠得很近"
        return DisclosureGroup(isExpanded: $comparing) {
            ForEach(tasks) { item in
                Button { selectedItem = item } label: {
                    Label(XiaTodayCommand.headline(item), systemImage: "clock")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .multilineTextAlignment(.leading)
                }
            }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Label(title, systemImage: "calendar.badge.exclamationmark").font(.headline)
                if !comparing {
                    Text(tasks.map { XiaTodayCommand.headline($0) }.joined(separator: "\n"))
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
        }
        .tint(XiaStyle.review)
        .foregroundStyle(XiaStyle.review)
        .padding(16).background(XiaStyle.review.opacity(0.085), in: .rect(cornerRadius: 18))
    }

    private func invitationCard(_ invitations: [XiaInvitation], suggestions: [XiaTodayItem]) -> some View {
        let limit = 2
        let remaining = max(0, limit - invitations.count)
        return VStack(alignment: .leading, spacing: 10) {
            sectionHeader("待确认", count: invitations.count + suggestions.count, limit: limit, expanded: $showingAllInvitations)
            ForEach(showingAllInvitations ? invitations : Array(invitations.prefix(limit))) { invitation in
                invitationRow(invitation).disabled(confirmingInvitation != nil)
            }
            ForEach(showingAllInvitations ? suggestions : Array(suggestions.prefix(remaining))) { item in
                suggestionRow(item)
            }
        }
    }

    private func pendingDetail(_ item: XiaTodayItem) -> String {
        let time = XiaTodayPresentation.timeLabel(dueAt: item.dueAt, day: item.scheduleDay, wording: item.scheduleText)
        let timing = time.map { item.scheduleDateUnverified ? $0 + "（待核对）" : $0 }
        let source = item.allEvidence.last.map { evidence in
            let record = evidence.record
            let stamp = Calendar.current.isDateInToday(record.at)
                ? record.at.formatted(date: .omitted, time: .shortened)
                : record.at.formatted(date: .abbreviated, time: .omitted)
            return HistoryNames.app(record.app) + " · " + stamp
        }
        let place: String? = item.invitationPlace.flatMap { item.title.contains($0) ? nil : $0 }
        return [timing, place, source].compactMap { $0 }.joined(separator: " · ")
    }

    private func suggestionRow(_ item: XiaTodayItem) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { selectedItem = item } label: {
                XiaPendingLine(kind: .review, title: XiaTodayPresentation.actionTitle(for: item), detail: pendingDetail(item))
                    .padding(.horizontal, 15).padding(.vertical, 12).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("查看待确认事项和原文")
            XiaReviewActions {
                Button("加入待办") {
                    update { try XiaTodayAction.accept(item.id) }
                }.frame(minWidth: 44, minHeight: 44)
                if item.follow?.direction != nil {
                    Button("等对方") { update { try store.acceptFollowUp(item.id, waiting: true) } }
                        .frame(minWidth: 44, minHeight: 44)
                }
                if typeSize < .xxLarge { Spacer(minLength: 0) }
                Button("忽略") { update { try XiaTodayAction.ignore(item.id) } }
                    .foregroundStyle(XiaStyle.secondary).frame(minWidth: 44, minHeight: 44)
            }
        }
        .xiaSurface()
    }

    private func invitationRow(_ invitation: XiaInvitation) -> some View {
        let time = XiaTodayPresentation.timeLabel(dueAt: invitation.dueAt, day: invitation.scheduleDay, wording: invitation.timeText)
        let title = XiaTodayPresentation.headline(invitation.title, time: time, unverified: invitation.scheduleDateUnverified)
        let venue: String? = (invitation.place ?? invitation.address).flatMap { invitation.title.contains($0) ? nil : $0 }
        let detail = [venue, XiaTodayPresentation.evidenceLabel(invitation.evidence)].compactMap { $0 }.joined(separator: " · ")
        return VStack(alignment: .leading, spacing: 0) {
            Button { reviewing = invitation } label: {
                XiaPendingLine(kind: .review, title: title, detail: detail)
                    .padding(.horizontal, 15).padding(.vertical, 12).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("核对来源或修改安排")
            XiaReviewActions {
                Button("加入待办") { confirm(invitation) }.frame(minHeight: 44)
                if confirmingInvitation == invitation.id { ProgressView() }
                else {
                    XiaEvidenceLink(evidence: invitation.evidence, label: "核对原文", showStamp: false)
                        .frame(minHeight: 44)
                }
                if typeSize < .xxLarge { Spacer(minLength: 0) }
                Button("忽略") { update { try store.dismissInvitation(id: invitation.id) } }
                    .foregroundStyle(XiaStyle.secondary).frame(minWidth: 44, minHeight: 44)
            }
        }
        .xiaSurface()
    }

    private func confirm(_ invitation: XiaInvitation) {
        guard confirmingInvitation == nil else { return }
        confirmingInvitation = invitation.id
        Task {
            defer { confirmingInvitation = nil }
            do {
                try await XiaInvitationRefresh.confirm(invitation, title: invitation.title, dueAt: invitation.dueAt)
                latestChange = store.items.first(where: { $0.invitationID == invitation.id })
                if let due = invitation.dueAt, due > .now { await lifecycle.requestReminderAuthorization() }
            } catch { self.error = error.localizedDescription }
        }
    }


    @ViewBuilder private func todayCards(_ agenda: XiaTodayAgenda) -> some View {
        if let first = agenda.featured {
            XiaNextCard(item: first, reason: agenda.priorityReason,
                        open: { selectedItem = first }, finish: { toggleCompletion(first) })
                .contextMenu { taskOptions(first) }
            let rest = agenda.today.filter { $0.id != first.id }
            if !rest.isEmpty { taskCard(rest) }
        } else {
            taskCard(agenda.today)
        }
    }

    private func taskCard(_ tasks: [XiaTodayItem]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(tasks) { task in
                if task.id != tasks.first?.id {
                    Rectangle().fill(XiaStyle.hairline).frame(height: 0.7)
                        .padding(.leading, task.awaitingProgress ? 63 : 51)
                }
                if task.awaitingProgress {
                    waitingRow(task)
                } else {
                    taskRow(task)
                }
            }
        }
        .xiaSurface()
    }

    private func waitingRow(_ item: XiaTodayItem) -> some View {
        HStack(spacing: 0) {
            Button { selectedItem = item } label: {
                XiaPendingLine(kind: .waiting, title: XiaTodayPresentation.actionTitle(for: item), detail: pendingDetail(item))
                    .padding(.leading, 15).padding(.trailing, 4).padding(.vertical, 12).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("查看等进展事项和原文")
            .contextMenu { taskOptions(item) }
            Button { toggleCompletion(item) } label: {
                Image(systemName: "checkmark").font(.footnote.weight(.semibold))
                    .foregroundStyle(XiaStyle.waiting)
                    .frame(width: 28, height: 28)
                    .overlay { Circle().strokeBorder(XiaStyle.waiting.opacity(0.29), lineWidth: 1) }
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.trailing, 5)
            .accessibilityLabel("完成 \(item.title)")
        }
    }

    private func toggleCompletion(_ item: XiaTodayItem) {
        update {
            try XiaTodayAction.setCompleted(!item.isCompleted, id: item.id)
            latestChange = item.isCompleted ? nil : store.items.first(where: { $0.id == item.id })
        }
    }

    @ViewBuilder private func taskOptions(_ item: XiaTodayItem) -> some View {
        Button("编辑待办", systemImage: "pencil") { editing = item }
        if item.follow != nil {
            Button("与我无关", systemImage: "eye.slash") { update { try XiaTodayAction.ignore(item.id) } }
        }
        if !item.isCompleted, !item.awaitingProgress, item.reminderEnabled, (item.dueAt ?? .distantPast) > .now || item.placeID != nil {
            Button("停止提醒", systemImage: "bell.slash") {
                update {
                    try store.stopReminding(id: item.id)
                    lifecycle.cancelReminder(id: item.id)
                }
            }
        }
    }

    private func taskRow(_ item: XiaTodayItem) -> some View {
        let time = XiaTodayPresentation.timeLabel(dueAt: item.dueAt, day: item.scheduleDay, wording: item.scheduleText)
        let headline = XiaTodayPresentation.headline(
            XiaTodayPresentation.actionTitle(for: item), time: time, unverified: item.scheduleDateUnverified
        )
        return HStack(spacing: 3) {
            Button { toggleCompletion(item) } label: {
                Image(systemName: item.cancelled ? "arrow.uturn.backward.circle" : item.isCompleted ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(item.isCompleted ? XiaStyle.waiting : XiaStyle.accent)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.leading, 5)
            .accessibilityLabel(item.isCompleted ? "重新打开 \(item.title)" : "完成 \(item.title)")
            Button { selectedItem = item } label: {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(headline)
                            .font(.body.weight(.medium))
                            .lineLimit(typeSize.isAccessibilitySize ? nil : 3)
                            .strikethrough(item.isCompleted)
                            .foregroundStyle(item.isCompleted ? XiaStyle.secondary : XiaStyle.ink)
                        if let info = item.followCaption {
                            Text(info).font(.footnote).foregroundStyle(XiaStyle.secondary)
                        }
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(XiaStyle.secondary)
                        .accessibilityHidden(true)
                }
                .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
                .padding(.vertical, 10).padding(.trailing, 15)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel([headline, item.followCaption].compactMap { $0 }.joined(separator: "，"))
            .accessibilityHint("查看待办详情")
            .contextMenu { taskOptions(item) }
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
        case automatic, recorded, today, tonight, tomorrow, dayOnly, precise, unspecified
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(AppModel.self) private var model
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
    @State private var input = XiaVoiceInput()
    @State private var active = false
    @State private var pendingStart: UUID?
    @State private var silence: Task<Void, Never>?
    @State private var saveFinal = false
    @State private var submitted = false
    private var listening: Bool { input.phase == .listening }
    private var speechBusy: Bool { input.phase == .asking || input.phase == .finishing }
    private var quick: Bool { editing == nil && invitation == nil && evidence == nil }
    @State private var dictationPrefix = ""
    @State private var savingInvitation = false
    @State private var showDetails = false
    private let invitation: XiaInvitation?
    private let evidence: XiaTodayEvidence?
    private let editing: XiaTodayItem?
    private var onAdded: ((XiaTodayItem) -> Void)?
    private var onExisting: ((XiaTodayItem) -> Void)?
    @State private var store = XiaTodayStore.shared
    private let lifecycle = XiaTodayLifecycle.shared

    init(suggestedTitle: String = "", evidence: XiaTodayEvidence? = nil, onAdded: ((XiaTodayItem) -> Void)? = nil,
         onExisting: ((XiaTodayItem) -> Void)? = nil) {
        self.onExisting = onExisting
        _title = State(initialValue: suggestedTitle)
        _scheduleChoice = State(initialValue: evidence == nil ? .automatic : .unspecified)
        _date = State(initialValue: Self.initialTime(on: nil))
        _venue = State(initialValue: "")
        _address = State(initialValue: "")
        _note = State(initialValue: "")
        self.evidence = evidence
        self.onAdded = onAdded
        invitation = nil
        editing = nil
    }

    init(reviewing invitation: XiaInvitation, onAdded: ((XiaTodayItem) -> Void)? = nil) {
        _title = State(initialValue: invitation.title)
        _scheduleChoice = State(initialValue: invitation.dueAt != nil ? .precise :
            (invitation.scheduleDay != nil || !invitation.timeText.isEmpty ? .recorded : .unspecified))
        _date = State(initialValue: invitation.dueAt ?? Self.initialTime(on: invitation.scheduleDay, wording: invitation.timeText))
        _showDetails = State(initialValue: invitation.place != nil || invitation.address != nil)
        _venue = State(initialValue: invitation.place ?? "")
        _address = State(initialValue: invitation.address ?? "")
        _note = State(initialValue: "")
        evidence = invitation.evidence
        self.invitation = invitation
        self.onAdded = onAdded
        editing = nil
    }

    init(editing item: XiaTodayItem) {
        _title = State(initialValue: XiaTodayPresentation.actionTitle(for: item))
        _scheduleChoice = State(initialValue: Self.scheduleOption(for: item))
        _date = State(initialValue: item.dueAt ?? Self.initialTime(on: item.scheduleDay, wording: item.scheduleText))
        _showDetails = State(initialValue: item.invitationPlace != nil || item.address != nil || item.placeID != nil || item.note != nil)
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
                        Group {
                            if quick {
                                TextField("例如 明天 14:00 开会", text: $title)
                                    .submitLabel(.done)
                                    .onSubmit { if !listening && !speechBusy { save() } }
                            } else {
                                TextField("要做什么？", text: $title, axis: .vertical)
                                    .lineLimit(2...5)
                            }
                        }
                        .font(.title3.weight(.medium))
                        .foregroundStyle(XiaStyle.ink)
                        .padding(.top, 8)
                        .focused($focused)
                        .disabled(listening || speechBusy)
                        .accessibilityIdentifier("today.quick-add.title")
                        Button(listening ? "结束听写" : "听写", systemImage: listening ? "stop.circle.fill" : "mic") {
                            toggleDictation()
                        }
                        .labelStyle(.iconOnly)
                        .frame(minWidth: 44, minHeight: 44)
                        .background(XiaStyle.accent.opacity(0.08), in: Circle())
                        .buttonStyle(.borderless)
                        .disabled(speechBusy)
                    }
                    if listening {
                        Label("正在听写，停顿后结束", systemImage: "waveform").foregroundStyle(.secondary)
                    } else if speechBusy {
                        ProgressView(input.phase == .asking ? "准备听写…" : "正在核对文字…")
                    }
                }
                scheduleSection
                if let evidence, editing == nil {
                    Section("来源") { XiaEvidenceLink(evidence: evidence) }
                }
                optionalDetails
            }
            .scrollContentBackground(.hidden)
            .background(XiaStyle.canvas)
            .tint(XiaStyle.accent)
            .disabled(savingInvitation)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(editing?.needsReview == true ? "核对事项" : editing != nil ? "编辑待办" : invitation != nil ? "核对邀约" : "添加待办")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }.disabled(savingInvitation)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(editing?.needsReview == true || invitation != nil ? "加入待办" : editing == nil ? "添加" : "保存") {
                        if listening { finishDictation(saveAfter: true) }
                        else { save() }
                    }
                    .accessibilityIdentifier("today.quick-add.save")
                    .disabled((clean(title) == nil && !listening) || speechBusy || savingInvitation)
                }
            }
        }
        .interactiveDismissDisabled(savingInvitation)
        .alert("待办", isPresented: .init(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("好", role: .cancel) {}
        } message: { Text(error ?? "") }
        .task { if title.isEmpty { focused = true } }
        .onChange(of: scheduleChoice) { old, new in
            focused = false
            guard new == .precise || new == .dayOnly else { return }
            switch old {
            case .automatic:
                let inferred = XiaInvitation.manualSchedule(in: title)
                date = XiaInvitation.manualDueDate(in: title) ?? Self.initialTime(on: inferred.day, wording: inferred.text)
            case .recorded:
                date = Self.initialTime(on: recordedDay, wording: recordedText)
            case .today, .tonight, .tomorrow:
                date = Self.initialTime(on: day(for: old), wording: old == .tonight ? "今晚" : nil)
            case .precise, .dayOnly, .unspecified:
                break
            }
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            active = phase == .active
            if phase == .active, let id = pendingStart { beginDictation(id) }
            else if phase == .background || (phase == .inactive && dictation != nil) { stopDictation() }
        }
        .onDisappear { stopDictation() }
    }

    private var optionalDetails: some View {
        Section {
            DisclosureGroup("地点与备注（选填）", isExpanded: $showDetails) {
                TextField("地点名称", text: $venue)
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
                TextField("备注", text: $note, axis: .vertical).lineLimit(1...5)
            }
        }
        .onChange(of: showDetails) { _, expanded in
            if expanded { focused = false }
        }
    }

    private var scheduleSection: some View {
        let plan = schedule
        return Section {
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
                Text("仅选日期").tag(ScheduleOption.dayOnly)
                Text("具体时间").tag(ScheduleOption.precise)
                Text("未安排").tag(ScheduleOption.unspecified)
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier("today.quick-add.schedule")
            if scheduleChoice == .precise {
                DatePicker("日期和时间", selection: $date, displayedComponents: [.date, .hourAndMinute])
            } else if scheduleChoice == .dayOnly {
                DatePicker("日期", selection: $date, displayedComponents: .date)
            } else if scheduleChoice == .automatic {
                if let label = XiaTodayPresentation.timeLabel(dueAt: plan.dueAt, day: plan.day, wording: plan.text) {
                    LabeledContent(plan.dueAt != nil ? "定时提醒" : plan.day == nil ? "日期待核对" : "已识别时段", value: label)
                }
            }
        } footer: {
            if scheduleChoice == .automatic && clean(title) == nil {
                Text("写一句话，按键盘「完成」即可添加。")
            } else if scheduleChoice == .recorded && recordedDay == nil {
                Text("原消息的日期待核对，暂不发送定时通知。")
            } else if scheduleChoice == .precise {
                if editing?.isCompleted == true { Text("已完成的待办不会提醒。") }
                else if editing?.reminderStopped == true { Text("提醒已暂停。保存后可在详情里恢复。") }
                else if date > .now { Text("到时发送通知提醒。") }
            } else if scheduleChoice == .automatic && plan.day == nil && plan.text == nil {
                Text("未识别到时间，可以直接添加或选择安排。")
            } else if scheduleChoice != .unspecified && plan.dueAt == nil {
                Text("只记录安排，不发送定时通知。")
            }
        }
    }

    private var recordedDay: Date? { editing?.scheduleDay ?? invitation?.scheduleDay }
    private var recordedText: String? { clean(editing?.scheduleText ?? invitation?.timeText ?? "") }

    private var recordedLabel: String? {
        guard editing?.dueAt == nil, invitation?.dueAt == nil else { return nil }
        return XiaTodayPresentation.timeLabel(dueAt: nil, day: recordedDay, wording: recordedText)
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
        case .dayOnly:
            return (nil, Calendar.current.startOfDay(for: date), nil)
        case .precise:
            let unchanged = date == (editing?.dueAt ?? invitation?.dueAt)
            if unchanged { return (date, recordedDay, recordedText) }
            return (Calendar.current.dateInterval(of: .minute, for: date)?.start ?? date, nil, nil)
        case .unspecified:
            return (nil, nil, nil)
        }
    }

    private static func scheduleOption(for item: XiaTodayItem) -> ScheduleOption {
        if item.dueAt != nil { return .precise }
        if item.scheduleDay != nil || item.scheduleText != nil { return .recorded }
        return .unspecified
    }

    static func initialTime(on day: Date?, wording: String? = nil, now: Date = .now, calendar: Calendar = .current) -> Date {
        let nextHour = calendar.dateInterval(of: .minute, for: now)?.start.addingTimeInterval(3600) ?? now.addingTimeInterval(3600)
        // Only the picker needs an initial position. Keep an unverified invitation undated
        // until the owner actually switches to a date/time and saves.
        let anchor = day ?? XiaInvitation.manualSchedule(in: wording ?? "", now: now, calendar: calendar).day
        guard let day = anchor, let interval = calendar.dateInterval(of: .day, for: day) else { return nextHour }
        let hour: Int
        switch XiaTodayPresentation.timePeriod(in: wording ?? "") {
        case "晚上": hour = 18
        case "下午": hour = 15
        case "中午": hour = 12
        default: hour = 9
        }
        guard let start = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day) else { return nextHour }
        if interval.end <= now { return nextHour }
        return min(interval.end.addingTimeInterval(-60), max(start, nextHour))
    }

    private func day(for option: ScheduleOption) -> Date? {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        switch option {
        case .automatic: return XiaInvitation.manualSchedule(in: title).day
        case .recorded: return recordedDay
        case .today, .tonight: return today
        case .tomorrow: return calendar.date(byAdding: .day, value: 1, to: today)
        case .precise, .dayOnly, .unspecified: return nil
        }
    }

    private func clean(_ value: String) -> String? {
        let value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    private func save() {
        guard !submitted, !savingInvitation, let title = clean(title) else { return }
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
            do {
                guard let latest = store.items.first(where: { $0.id == editing.id }),
                      latest.needsReview == editing.needsReview,
                      XiaTodayCommand.visible(latest), !latest.inactive(at: .now) else {
                    throw XiaTodayError.missingItem
                }
                // A new chat message can refine a task while its editor is open.
                // Preserve each untouched field, including a newly resolved deadline or venue.
                let changedTime = editing.dueAt != plan.dueAt || editing.scheduleDay != plan.day || editing.scheduleText != plan.text
                let changedTitle = title != XiaTodayPresentation.actionTitle(for: editing)
                let savedTitle = changedTitle || changedTime ? title : latest.title
                let due = changedTime ? plan.dueAt : latest.dueAt
                let savedVenue = venue == editing.invitationPlace ? latest.invitationPlace : venue
                let savedAddress = address == editing.address ? latest.address : address
                let coordinates = savedVenue == latest.invitationPlace && savedAddress == latest.address ? latest.coordinates : nil
                let savedPlace = placeID == editing.placeID ? latest.placeID : placeID
                let changedReminder = latest.needsReview || latest.dueAt != due || latest.placeID != savedPlace
                try store.updateItem(
                    id: editing.id, title: savedTitle, dueAt: due, scheduleDay: changedTime ? plan.day : latest.scheduleDay,
                    scheduleText: changedTime ? plan.text : latest.scheduleText,
                    invitationPlace: savedVenue, address: savedAddress, coordinates: coordinates,
                    note: note == editing.note ? latest.note : note, placeID: savedPlace,
                    acceptReview: editing.needsReview
                )
                dismiss()
                if changedReminder {
                    lifecycle.cancelReminder(id: editing.id)
                    if (due ?? .distantPast) > .now || savedPlace != nil,
                       let updated = store.items.first(where: { $0.id == editing.id }),
                       updated.reminderEnabled, !updated.isCompleted, !updated.awaitingProgress {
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
                    if let item = store.items.first(where: { $0.invitationID == invitation.id }) { onAdded?(item) }
                    dismiss()
                    if wantsReminder { await lifecycle.requestReminderAuthorization() }
                } catch { self.error = error.localizedDescription }
            }
            return
        }
        if quick, scheduleChoice == .automatic, venue == nil, address == nil, note == nil, placeID == nil {
            let reply = XiaTodayCommand.saveDraft(title)
            guard let item = store.items.first(where: { $0.id == reply.itemID }) else {
                error = reply.message
                return
            }
            submitted = true
            if reply.kind == .existing { (onExisting ?? onAdded)?(item) }
            else { onAdded?(item) }
            dismiss()
            return
        }
        do {
            // Keep the typed text intact while switching back and forth in the picker.
            let manual = scheduleChoice != .automatic && scheduleChoice != .unspecified
            let savedTitle = manual ? XiaTodayPresentation.rescheduledTitle(title) : title
            let item = try store.add(title: savedTitle, dueAt: plan.dueAt, placeID: placeID, evidence: evidence, details: details)
            submitted = true
            onAdded?(item)
            dismiss()
            if wantsReminder { Task { await lifecycle.requestReminderAuthorization() } }
        } catch { self.error = error.localizedDescription }
    }


    private func finishDictation(saveAfter: Bool) {
        guard let id = input.key, input.finish(id) else { return }
        saveFinal = saveAfter
        silence?.cancel()
        speechTask?.cancel()
        speechTask = Task {
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled, input.key == id else { return }
            stopDictation()
            error = "没有听完整，已保留草稿，请核对后添加。"
        }
        dictation?.endInput()
    }

    private func stopDictation() {
        input.cancel()
        speechTask?.cancel()
        silence?.cancel()
        pendingStart = nil
        saveFinal = false
        if let engine = dictation {
            engine.onHeard = nil
            engine.onRecognitionEnded = nil
            engine.cancel()
            dictation = nil
            model.background.resumeAudio()
        }
    }

    private func toggleDictation() {
        if listening { finishDictation(saveAfter: false); return }
        guard input.key == nil, active else { return }
        focused = false
        let id = input.request()
        let base = title.trimmingCharacters(in: .whitespacesAndNewlines)
        dictationPrefix = base.isEmpty ? "" : base + " "
        speechTask = Task {
            let granted = await Dictation.allowed()
            guard !Task.isCancelled, input.key == id else { return }
            guard granted else {
                stopDictation()
                error = "请允许麦克风和语音识别权限，或直接输入。"
                return
            }
            if active { beginDictation(id) }
            else { pendingStart = id }
        }
    }

    private func beginDictation(_ id: UUID) {
        guard input.begin(id) else { return }
        pendingStart = nil
        guard !model.voice.isOn, UIApplication.shared.isProtectedDataAvailable else {
            stopDictation()
            error = "请先结束实时语音，或直接输入。"
            return
        }
        let engine = Dictation()
        dictation = engine
        model.background.pauseAudio()
        engine.onHeard = { heard in
            guard input.partial(heard, key: id) else { return }
            title = dictationPrefix + heard
            silence?.cancel()
            silence = Task {
                try? await Task.sleep(for: .milliseconds(1800))
                guard !Task.isCancelled, input.key == id else { return }
                finishDictation(saveAfter: false)
            }
        }
        engine.onRecognitionEnded = { heard in
            guard input.key == id else { return }
            let result = input.takeFinal(heard, key: id)
            let shouldSave = saveFinal
            stopDictation()
            guard active, let result else {
                error = "没听完整，请核对草稿或直接输入。"
                return
            }
            title = dictationPrefix + result
            if shouldSave { save() }
        }
        do {
            try engine.listenOnDevice()
            speechTask = Task {
                try? await Task.sleep(for: .seconds(30))
                guard !Task.isCancelled, input.key == id else { return }
                finishDictation(saveAfter: false)
            }
        } catch {
            stopDictation()
            self.error = "当前语言的本机听写不可用，可以直接打字。"
        }
    }
}
