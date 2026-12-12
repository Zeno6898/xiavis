import SwiftUI
import UIKit

@MainActor
struct XiaTravelTicketPicker: View {
    let close: () -> Void

    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var capture = HistoryCapture.shared
    @State private var travel = XiaTravelStore.shared
    @State private var proposals: [XiaTravelPlan] = []
    @State private var selected: XiaTravelTicket?
    @State private var loaded = false
    @State private var locked = false
    @State private var checkingPermissions = false
    @State private var refreshID = UUID()

    var body: some View {
        NavigationStack {
            List {
                if locked {
                    Text("请解锁 iPhone 后重新查找票据。")
                } else if !loaded {
                    ProgressView("正在查找车票和机票…")
                } else if allowedTickets.isEmpty {
                    Section {
                        ContentUnavailableView("暂未找到票据", systemImage: "ticket",
                            description: Text("在已允许读屏的购票 App 查看出票成功页，读到明确车次或航班号后会自动整理到「今天」。"))
                    }
                } else {
                    Section("近期已出票据") {
                        ForEach(allowedTickets) { suggestion in
                            let ticket = suggestion.ticket
                            if let plan = travel.plans.first(where: { $0.ticket.sourceAllowed && $0.represents(suggestion) }) {
                                NavigationLink {
                                    XiaTravelPlanDetail(id: plan.id)
                                } label: {
                                    ticketRow(ticket, added: true)
                                }
                            } else {
                                Button { selected = ticket } label: { ticketRow(ticket, added: false) }
                            }
                        }
                    }
                }
                if loaded || locked {
                    Section {
                        Button("重新查找票据", systemImage: "arrow.clockwise") { refreshID = UUID() }
                        Button("检查购票 App 权限", systemImage: "slider.horizontal.3") { checkingPermissions = true }
                    } footer: {
                        Text("仅查找近 30 天已获允许的页面和通知。待付款、已取消或车次不明确的记录不会列出。")
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(XiaStyle.canvas)
            .tint(XiaStyle.accent)
            .navigationTitle("近期票据")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(item: $selected) { ticket in
                XiaTravelEditor(ticket: ticket, proposal: proposals.first { $0.sameReceipt(ticket) }, finished: close)
            }
            .navigationDestination(isPresented: $checkingPermissions) {
                XiaHistoryPermissionsPage().settingsPage()
            }
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭", action: close) } }
        }
        .task(id: refreshID) { await load() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { refreshID = UUID() }
            if phase == .background {
                proposals = []
                loaded = false
            }
        }
        .onChange(of: checkingPermissions) { _, open in
            if !open { refreshID = UUID() }
        }
    }

    private var allowedTickets: [XiaTravelPlan] {
        proposals.filter { $0.ticket.sourceAllowed && !$0.isPast(at: .now) }
    }

    private func ticketRow(_ ticket: XiaTravelTicket, added: Bool) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Label("\(ticket.kind.label) \(ticket.service)", systemImage: ticket.kind == .rail ? "tram" : "airplane")
                .font(.headline.monospacedDigit())
                .foregroundStyle(XiaStyle.ink)
            XiaTravelSourceLabel(ticket: ticket)
            if added {
                Text("已添加 · 查看行程").font(.caption.weight(.medium)).foregroundStyle(XiaStyle.accent)
            }
        }
        .multilineTextAlignment(.leading)
        .padding(.vertical, 5)
    }

    private func load() async {
        let refresh = refreshID
        locked = !UIApplication.shared.isProtectedDataAvailable
        guard !locked else { proposals = []; return }
        loaded = false
        let since = Date().addingTimeInterval(-30 * 86_400)
        let screenApps: Set<String>
        if !capture.enabled {
            screenApps = []
        } else if capture.listMode == .include {
            screenApps = capture.selectedScreenIDs
        } else {
            let observed = await HistoryStore.shared.recentSourceIDs(since: since)
            screenApps = observed.filter { capture.keeps($0) }
        }
        let entries = await HistoryStore.shared.travelTicketEntries(
            since: since,
            notificationApps: XiaHistoryPolicy.allowedApps(.notification), screenApps: screenApps
        )
        guard !Task.isCancelled, refreshID == refresh, scenePhase != .background else { return }
        locked = !UIApplication.shared.isProtectedDataAvailable
        guard !locked else { proposals = []; return }
        let results = await Task.detached(priority: .utility) {
            var plans: [XiaTravelPlan] = []
            XiaTripImport.apply(entries.compactMap(XiaTicketObservation.read), to: &plans, places: [], ignored: [], now: .now)
            return plans
        }.value
        guard !Task.isCancelled, refreshID == refresh, scenePhase != .background else { return }
        locked = !UIApplication.shared.isProtectedDataAvailable
        guard !locked else { proposals = []; return }
        travel.reloadIfNeeded()
        proposals = XiaTravelStore.upcoming(results, now: .now)
        loaded = true
    }
}

@MainActor
private struct XiaTravelEditor: View {
    let ticket: XiaTravelTicket
    let finished: () -> Void
    let original: XiaTravelPlan?
    let proposal: XiaTravelPlan?

    init(ticket: XiaTravelTicket, original: XiaTravelPlan? = nil, proposal: XiaTravelPlan? = nil, finished: @escaping () -> Void) {
        self.ticket = ticket
        self.finished = finished
        self.original = original
        self.proposal = proposal
        _departurePlace = State(initialValue: original?.departurePlaceID)
        _departureAt = State(initialValue: original?.departureAt ?? proposal?.departureAt)
        _destinationPlace = State(initialValue: original?.destinationAt == nil ? nil : original?.destinationPlaceID)
        _destinationAt = State(initialValue: original?.destinationAt ?? proposal?.destinationAt)
    }

    @State private var store = XiaTodayStore.shared
    @State private var lifecycle = XiaTodayLifecycle.shared
    @State private var departurePlace: UUID?
    @State private var destinationPlace: UUID?
    @State private var departureAt: Date?
    @State private var destinationAt: Date?
    @State private var saving = false
    @State private var errorMessage: String?

    private var places: [XiaTodayPlace] { store.places }

    private var automaticPlaces: [UUID] {
        [departurePlace, destinationPlace].compactMap { $0 }.filter { lifecycle.mode(for: $0) == .arrivals }
    }

    // Looking at an existing ticket is not an edit. Saving an unchanged form would
    // mark it as manual, losing later automatic itinerary and cancellation updates.
    private var unchanged: Bool {
        guard let original else { return false }
        return departureAt == original.departureAt && departurePlace == original.departurePlaceID &&
            destinationPlace == (original.destinationAt == nil ? nil : original.destinationPlaceID) &&
            (destinationPlace == nil || destinationAt == original.destinationAt)
    }

    private var ready: Bool {
        guard ticket.sourceAllowed, let departureAt, departureAt > .now else { return false }
        if let departurePlace, !places.contains(where: { $0.id == departurePlace }) { return false }
        guard let destinationPlace else { return true }
        return places.contains(where: { $0.id == destinationPlace }) && destinationPlace != departurePlace &&
            (destinationAt ?? .distantPast) > departureAt
    }

    var body: some View {
        Form {
            if ticket.sourceAllowed {
                Section {
                    if let route = (original ?? proposal)?.itinerary?.route {
                        Text(route).font(.title3.weight(.semibold)).foregroundStyle(XiaStyle.ink)
                            .padding(.vertical, 4)
                    }
                    XiaTravelTicketFields(ticket: ticket)
                    XiaTravelSourceLabel(ticket: ticket)
                } header: {
                    Text("核对票面信息")
                }
                .listRowBackground(XiaStyle.paper)
                Section {
                    XiaTravelTimeField(title: "出发时间", minimum: .now, value: $departureAt,
                                       preferredZoneID: (original ?? proposal)?.itinerary?.zoneID)
                    placePicker("到站提醒", empty: "不提醒", choice: $departurePlace, options: places)
                    mapButton("为出发地设置到站提醒（可选）", choice: $departurePlace)
                        .accessibilityIdentifier("trip.departureMap")
                } header: {
                    Text("出发")
                } footer: {
                    Text(ticket.kind == .rail ? "发车前 3 小时内到站，提醒你核对票面信息。" : "起飞前 6 小时内到机场，提醒你核对票面信息。")
                }
                Section {
                    placePicker("目的地", empty: "不提醒", choice: $destinationPlace, options: places.filter { $0.id != departurePlace })
                    mapButton("为目的地设置到达提醒（可选）", choice: $destinationPlace)
                        .accessibilityIdentifier("trip.destinationMap")
                    if destinationPlace != nil {
                        XiaTravelTimeField(title: "预计抵达", minimum: departureAt ?? .now, value: $destinationAt,
                                           preferredZoneID: (original ?? proposal)?.itinerary?.destinationZoneID)
                    }
                } header: {
                    Text("到达关怀（可选）")
                } footer: {
                    Text("到达目的地附近时，按手机时间送上出行提示。出发和抵达分别按票面时区显示，无法识别时使用手机时区。")
                }
                Section {
                    if lifecycle.locationPermissionMissing && !automaticPlaces.isEmpty {
                        Text("位置权限不足，行程到达检测已暂停。请允许「始终」使用位置，并打开「精确位置」。")
                        XiaTravelSettingsButton()
                    }
                    if saving {
                        ProgressView("正在保存…")
                    } else {
                        Button(unchanged ? "完成" : "保存行程", action: save)
                            .disabled(!ready && !unchanged)
                            .accessibilityIdentifier("trip.save")
                    }
                    if let errorMessage { Text(errorMessage).foregroundStyle(.secondary) }
                } footer: {
                    if original?.automatic == true && !unchanged {
                        Text("保存修改后，后续改签或退票需自行核对。")
                    }
                    if departureAt == nil {
                        Text("只需补上出发时间，地点可以留空。")
                    } else if let departureAt, departureAt <= .now {
                        Text("出发时间已过，请核对日期和时区。")
                    } else if destinationPlace != nil && destinationAt == nil {
                        Text("请填写预计抵达时间，或取消目的地提醒。")
                    } else {
                        if automaticPlaces.count < [departurePlace, destinationPlace].compactMap({ $0 }).count {
                            Text("可以直接保存行程。标有「无提醒」的地点没有开启到达检测，以后可在行程详情中设置。")
                        } else {
                            Text("仅保存上方的行程和票面字段。到达提醒需要系统通知权限。")
                        }
                    }
                }
            } else {
                Text("票据来源权限已关闭，请返回检查购票 App 权限。")
            }
        }
        .scrollContentBackground(.hidden)
        .background(XiaStyle.canvas)
        .tint(XiaStyle.accent)
        .disabled(saving)
        .interactiveDismissDisabled(saving)
        .navigationBarBackButtonHidden(saving)
        .navigationTitle(ticket.sourceAllowed ? "\(ticket.kind.label) \(ticket.service)" : "行程")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: departurePlace) { _, current in
            if destinationPlace == current { destinationPlace = nil }
            errorMessage = nil
        }
        .onChange(of: destinationPlace) { _, current in
            if current == nil { destinationAt = nil }
            errorMessage = nil
        }
        .onChange(of: departureAt) { _, current in
            if let current, let destinationAt, destinationAt <= current { self.destinationAt = nil }
            errorMessage = nil
        }
    }

    @ViewBuilder
    private func placePicker(_ title: String, empty: String, choice: Binding<UUID?>, options: [XiaTodayPlace]) -> some View {
        if !options.isEmpty {
            Picker(title, selection: choice) {
                Text(empty).tag(nil as UUID?)
                ForEach(options) { place in
                    let active = lifecycle.mode(for: place.id) == .arrivals
                    Text(active ? place.label : "\(place.label) · 无提醒").tag(Optional(place.id))
                }
            }
        }
    }

    private func mapButton(_ title: String, choice: Binding<UUID?>) -> some View {
        let existing = places.first { $0.id == choice.wrappedValue && lifecycle.mode(for: $0.id) != .arrivals }
        let label = existing.map { "为「\($0.label)」设置到达检测" } ?? title
        return XiaTravelPlaceButton(title: label, existing: existing) { place in choice.wrappedValue = place.id }
    }

    private func save() {
        guard !saving, ticket.sourceAllowed else { return }
        if unchanged {
            finished()
            return
        }
        guard ready, let departureAt else {
            errorMessage = "请重新核对出发日期和抵达时间。"
            return
        }
        var plan = original ?? proposal ?? XiaTravelPlan(ticket: ticket, departurePlaceID: nil, departureAt: departureAt,
                                               destinationPlaceID: nil, destinationAt: nil)
        if proposal != nil { plan.edited = true }
        plan.departurePlaceID = departurePlace
        plan.departureAt = departureAt
        plan.destinationPlaceID = destinationPlace
        plan.destinationAt = destinationPlace == nil ? nil : destinationAt
        saving = true
        errorMessage = nil
        Task {
            defer { saving = false }
            do {
                if let original { try XiaTravelStore.shared.amend(plan, original: original) }
                else { try await XiaTravelStore.shared.add(plan) }
                if !automaticPlaces.isEmpty {
                    await lifecycle.requestReminderAuthorization()
                    if let id = plan.departurePlaceID, automaticPlaces.contains(id) {
                        lifecycle.checkTravelAtConfiguredPlace(id)
                    }
                }
                finished()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

// A suggested wheel position is never a confirmed departure or arrival.
@MainActor
private struct XiaTravelTimeField: View {
    let title: String
    let minimum: Date
    @Binding var value: Date?
    let preferredZoneID: String?

    private var displayZone: TimeZone {
        preferredZoneID.flatMap { TimeZone(identifier: $0) } ?? .current
    }

    @State private var selecting = false
    @State private var draft = Date()
    @State private var zone = TimeZone.current

    private var zones: [TimeZone] {
        var result = [TimeZone.current]
        if !result.contains(displayZone) { result.append(displayZone) }
        for id in ["Asia/Shanghai", "Asia/Ho_Chi_Minh"] {
            if let candidate = TimeZone(identifier: id), !result.contains(candidate) { result.append(candidate) }
        }
        return result
    }

    private func label(for zone: TimeZone) -> String {
        if zone == TimeZone.current {
            let name = zone.localizedName(for: .shortGeneric, locale: .current) ?? zone.identifier
            return "手机时区 · \(name)"
        }
        if zone.identifier == "Asia/Shanghai" { return "中国 · 北京时间" }
        if zone.identifier == "Asia/Ho_Chi_Minh" { return "越南 · 当地时间" }
        return zone.localizedName(for: .shortGeneric, locale: .current) ?? zone.identifier
    }

    var body: some View {
        Button {
            zone = displayZone
            draft = value.flatMap { $0 > minimum ? $0 : nil } ?? minimum.addingTimeInterval(3_600)
            selecting = true
        } label: {
            LabeledContent(title) {
                if let value {
                    Text(value, format: .dateTime.year().month().day().hour().minute().timeZone())
                        .environment(\.timeZone, displayZone)
                        .monospacedDigit()
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("按票面选择")
                }
            }
        }
        .sheet(isPresented: $selecting) {
            NavigationStack {
                Form {
                    Section {
                        Picker("票面时区", selection: $zone) {
                            ForEach(zones, id: \.self) { option in Text(label(for: option)).tag(option) }
                        }
                        DatePicker(title, selection: $draft, in: minimum...)
                            .datePickerStyle(.graphical)
                            .environment(\.timeZone, zone)
                    } footer: {
                        Text("先选票面时区，再按票面核对日期和时间。")
                    }
                    Section {
                        LabeledContent("手机时间") {
                            Text(draft, format: .dateTime.year().month().day().hour().minute())
                        }
                    }
                }
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { selecting = false }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("确认") {
                            value = minute
                            selecting = false
                        }
                        .disabled(minute <= minimum)
                    }
                }
            }
        }
    }

    private var minute: Date {
        Calendar.current.dateInterval(of: .minute, for: draft)?.start ?? draft
    }
}

@MainActor
struct XiaTravelPlanDetail: View {
    let id: UUID

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var travel = XiaTravelStore.shared
    @ObservedObject private var capture = HistoryCapture.shared
    @State private var places = XiaTodayStore.shared
    @State private var lifecycle = XiaTodayLifecycle.shared
    @State private var removing = false
    @State private var editing: XiaTravelPlan?
    @State private var problem: String?

    var body: some View {
        List {
            if let plan = travel.plans.first(where: { $0.id == id }) {
                if plan.ticket.sourceAllowed {
                    Section {
                        XiaTripCard(plan: plan, now: .now, opensDetail: false)
                            .padding(16)
                            .xiaSurface()
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                    }
                    Section {
                        LabeledContent(plan.automatic ? "出发" : "出发 · 手机时间") {
                            Text(plan.departureSummary)
                                .monospacedDigit()
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if let at = plan.destinationAt {
                            LabeledContent("预计抵达") {
                                Text(at, format: .dateTime.month().day().hour().minute().timeZone())
                                    .monospacedDigit()
                                    .environment(\.timeZone, plan.itinerary?.destinationZoneID.flatMap { TimeZone(identifier: $0) } ?? .current)
                            }
                        } else if plan.automatic, let clock = plan.itinerary?.destinationText {
                            LabeledContent("抵达 · 票面时间", value: clock)
                        }
                        if plan.ticket.gate == nil {
                            LabeledContent(plan.ticket.kind == .rail ? "检票口" : "登机口") {
                                Text("尚未读到").foregroundStyle(XiaStyle.review)
                            }
                        }
                        XiaEvidenceLink(evidence: plan.ticket.evidence, label: "查看票据来源")
                    } header: {
                        Text(plan.cancelledAt != nil ? "已取消" : plan.automatic ? "票面自动整理" : "行程")
                    } footer: {
                        Text("检票口和登机口可能变动，请以现场屏幕或承运方通知为准。")
                    }
                    .listRowBackground(XiaStyle.paper)
                    Section {
                        if let from = plan.departurePlaceID { locationRow("出发地", id: from, plan: plan) }
                        if let to = plan.destinationPlaceID { locationRow("目的地", id: to, plan: plan) }
                        if !plan.isPast(at: .now), (plan.departureAt ?? .distantFuture) > .now {
                            Button("调整时间或到达提醒", systemImage: "slider.horizontal.3") { editing = plan }
                        }
                    } footer: {
                        if plan.automatic && plan.cancelledAt == nil {
                            if plan.departureAt == nil {
                                Text("已保留读到的票面信息。出发日期、时间或时区不明确，暂不触发到达提醒。")
                            } else if plan.pendingPlaceIDs(at: .now).isEmpty && !plan.isPast(at: .now) {
                                Text("行程已保存。匹配到已开启到达检测的地点后，才会在附近提醒。")
                            }
                        }
                    }
                    .listRowBackground(XiaStyle.paper)
                    if plan.cancelledAt != nil {
                        Label("已识别到取消信息，行程提醒已停止。", systemImage: "bell.slash")
                            .font(.subheadline).foregroundStyle(XiaStyle.secondary)
                    } else if let arrival = plan.destinationSeenAt {
                        Section("已到目的地附近") { Text(XiaTravelPlan.Phase.destination.notificationBody(at: arrival)) }
                    } else if plan.isPast(at: .now) {
                        Text("行程提醒时段已结束。").foregroundStyle(.secondary)
                    } else if plan.boardingSeenAt != nil {
                        Label("已到出发地附近", systemImage: "location")
                    }
                    if plan.pendingPlaceIDs(at: .now).contains(where: { lifecycle.mode(for: $0) == .arrivals }) {
                        if lifecycle.travelNotificationsDenied { XiaTravelNotificationStatus() }
                        if lifecycle.locationPermissionMissing {
                            Text("到达检测已暂停。请允许「始终」使用位置，并打开「精确位置」。")
                            XiaTravelSettingsButton()
                        }
                    }
                } else {
                    Text("来源的采集权限已关闭，行程提示已停用。").foregroundStyle(.secondary)
                    NavigationLink("检查购票 App 权限") { XiaHistoryPermissionsPage().settingsPage() }
                }
                Section {
                    Button("移除行程", role: .destructive) { removing = true }
                    if let problem { Text(problem).foregroundStyle(.secondary) }
                }
            } else {
                ContentUnavailableView("行程已移除", systemImage: "ticket")
            }
        }
        .scrollContentBackground(.hidden)
        .background(XiaStyle.canvas)
        .tint(XiaStyle.accent)
        .navigationTitle("行程详情")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let plan = travel.plans.first(where: { $0.id == id }), plan.ticket.sourceAllowed,
               !plan.isPast(at: .now), (plan.departureAt ?? .distantFuture) > .now {
                ToolbarItem(placement: .primaryAction) {
                    Button("编辑") { editing = plan }
                        .accessibilityIdentifier("trip.detail.edit")
                }
            }
        }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            lifecycle.start()
            travel.reloadIfNeeded()
            await lifecycle.refreshTravelNotificationAccess()
        }
        .onChange(of: travel.plans.first(where: { $0.id == id }).map { $0.ticket.sourceAllowed && $0.cancelledAt == nil }) { _, available in
            if available != true { editing = nil }
        }
        .sheet(item: $editing) { plan in
            NavigationStack {
                XiaTravelEditor(ticket: plan.ticket, original: plan) { editing = nil }
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { editing = nil } } }
            }
        }
        .confirmationDialog("移除这趟行程和相关提醒？", isPresented: $removing, titleVisibility: .visible) {
            Button("移除行程", role: .destructive) {
                do {
                    try travel.remove(id)
                    lifecycle.removeTravelNotifications(id)
                    dismiss()
                } catch { problem = error.localizedDescription }
            }
        }
    }

    @ViewBuilder
    private func locationRow(_ title: String, id: UUID, plan: XiaTravelPlan) -> some View {
        if let place = places.places.first(where: { $0.id == id }) {
            NavigationLink {
                XiaSavedPlaceView(place: place)
            } label: {
                VStack(alignment: .leading) {
                    LabeledContent(title, value: place.label)
                    if plan.pendingPlaceIDs(at: .now).contains(id), lifecycle.mode(for: id) != .arrivals {
                        Text("未开启到达检测，点此设置").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        } else {
            LabeledContent(title, value: "地点不可用")
        }
    }
}

private struct XiaTravelSourceLabel: View {
    let ticket: XiaTravelTicket

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(ticket.source == "notification" ? "来自 \(HistoryNames.app(ticket.app)) 的通知" : "来自 \(HistoryNames.app(ticket.app)) 的页面")
            Text(ticket.capturedAt, format: .dateTime.year().month().day().hour().minute()).monospacedDigit()
        }
        .font(.caption)
        .foregroundStyle(XiaStyle.secondary)
    }
}

private struct XiaTravelTicketFields: View {
    let ticket: XiaTravelTicket

    var body: some View {
        LabeledContent(ticket.kind.label, value: ticket.service)
        LabeledContent(ticket.kind == .rail ? "检票口" : "登机口", value: ticket.gate ?? "票面未提供")
        LabeledContent("楼层", value: ticket.floor ?? "票面未提供")
        switch ticket.kind {
        case .rail:
            if let platform = ticket.platform { LabeledContent("站台", value: platform) }
            if let coach = ticket.coach { LabeledContent("车厢", value: coach) }
        case .flight:
            if let terminal = ticket.terminal { LabeledContent("航站楼", value: terminal) }
            if let counter = ticket.checkInCounter { LabeledContent("值机柜台", value: counter) }
        }
        LabeledContent("座位", value: ticket.seat ?? "票面未提供")
    }
}
