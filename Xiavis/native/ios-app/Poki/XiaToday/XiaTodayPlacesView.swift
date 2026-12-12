import MapKit
import SwiftUI
import UIKit

/// The leading symbol stays small as the text grows. Titles and details share one column.
private struct XiaPlaceLine<Detail: View>: View {
    let title: Text
    let symbol: String
    var hue: Color = XiaStyle.accent
    @ViewBuilder var detail: Detail
    @ScaledMetric(relativeTo: .body) private var scaled: CGFloat = 36

    var body: some View {
        let side = min(44, max(34, scaled))
        HStack(spacing: 13) {
            Image(systemName: symbol)
                .font(.system(size: side * 0.48, weight: .medium))
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(hue)
                .frame(width: side, height: side)
                .background {
                    let shape = RoundedRectangle(cornerRadius: side / 3, style: .continuous)
                    shape.fill(hue.opacity(0.09))
                        .overlay { shape.strokeBorder(hue.opacity(0.12), lineWidth: 0.7) }
                }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                title.font(.body.weight(.medium)).foregroundStyle(XiaStyle.ink)
                detail.font(.footnote).monospacedDigit().foregroundStyle(XiaStyle.secondary)
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .padding(.vertical, 3)
        .contentShape(Rectangle())
    }
}

@MainActor
struct XiaTodayPlacesView: View {
    var embedded = false

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var store = XiaTodayStore.shared
    @State private var lifecycle = XiaTodayLifecycle.shared
    @State private var travel = XiaTravelStore.shared
    @State private var addingPlace = false
    @State private var choosingTrip = false
    @State private var name = ""
    @State private var error: String?

    init(embedded: Bool = false) { self.embedded = embedded }

    var body: some View {
        Group {
            if embedded {
                content
            } else {
                NavigationStack {
                    content
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
                }
            }
        }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            lifecycle.start()
            travel.reloadIfNeeded()
            if !travel.plans.isEmpty { await lifecycle.refreshTravelNotificationAccess() }
        }
        .sheet(isPresented: $choosingTrip) {
            XiaTravelTicketPicker { choosingTrip = false }
        }
        .alert("添加手动地点", isPresented: $addingPlace) {
            TextField("地点名称", text: $name)
            Button("取消", role: .cancel) { name = "" }
            Button("保存") {
                update { try store.addPlace(label: name) }
                name = ""
            }
            .disabled(!(1...80).contains(name.trimmingCharacters(in: .whitespacesAndNewlines).count))
        } message: {
            Text("只保存名称，不使用定位。点已保存地点即可手动记录到达或离开。")
        }
    }

    private var content: some View {
        List {
            Section {
                if lifecycle.travelNotificationsDenied && travel.plans.contains(where: { plan in
                    plan.ticket.sourceAllowed && plan.pendingPlaceIDs(at: .now).contains { lifecycle.mode(for: $0) == .arrivals }
                }) {
                    XiaTravelNotificationStatus()
                }
                ForEach(sortedPlans) { plan in
                    NavigationLink {
                        XiaTravelPlanDetail(id: plan.id)
                    } label: {
                        if plan.ticket.sourceAllowed {
                            XiaPlaceLine(title: Text("\(plan.ticket.kind.label) \(plan.ticket.service)"),
                                         symbol: plan.ticket.kind == .rail ? "tram" : "airplane") {
                                Text(plan.departureSummary)
                                if let status = status(for: plan) {
                                    Text(status).font(.caption)
                                }
                            }
                        } else {
                            XiaPlaceLine(title: Text("已暂停的行程"), symbol: "bell.slash", hue: XiaStyle.secondary) {
                                Text("票据来源权限已关闭")
                            }
                        }
                    }
                    .listRowBackground(XiaStyle.paper)
                    .listRowSeparatorTint(XiaStyle.hairline)
                    .swipeActions(allowsFullSwipe: false) {
                        Button("移除行程", role: .destructive) {
                            update {
                                try travel.remove(plan.id)
                                lifecycle.removeTravelNotifications(plan.id)
                            }
                        }
                    }
                }
                Button("查找遗漏的票据", systemImage: "magnifyingglass") { choosingTrip = true }
                    .accessibilityIdentifier("places.addTrip")
                if let problem = travel.loadError { Text(problem).foregroundStyle(.secondary) }
            } header: {
                Text("行程")
            } footer: {
                if travel.plans.isEmpty {
                    Text("已允许的页面和通知里有明确出票信息时，会自动整理到「今天」的待出行。地点只用于到达提醒。")
                }
            }
            Section("添加地点") {
                XiaTravelPlaceButton(title: "在地图上搜索地点")
                    .accessibilityIdentifier("places.searchMap")
                XiaTravelPlaceButton(title: "使用当前位置", useCurrent: true)
                Button("只保存名称", systemImage: "pencil") { addingPlace = true }
                if let problem = error ?? lifecycle.locationError {
                    Text(problem).foregroundStyle(.secondary)
                    if error == nil && lifecycle.locationPermissionMissing {
                        XiaTravelSettingsButton()
                    }
                }
            }
            if !store.places.isEmpty {
                Section("已保存地点") {
                    ForEach(store.places) { place in
                        NavigationLink {
                            XiaSavedPlaceView(place: place)
                        } label: {
                            XiaPlaceLine(title: Text(place.label),
                                         symbol: lifecycle.mode(for: place.id) == .arrivals ? "location.circle" : "mappin.and.ellipse") {
                                if let radius = lifecycle.radius(for: place.id) {
                                    Text("到达检测 · 约 \(radius) 米")
                                } else {
                                    Text(lifecycle.mode(for: place.id)?.label ?? "手动记录")
                                }
                            }
                        }
                        .listRowBackground(XiaStyle.paper)
                        .listRowSeparatorTint(XiaStyle.hairline)
                    }
                }
            }
            if !store.visits.isEmpty {
                Section("到访记录") {
                    ForEach(store.visits.reversed()) { visit in
                        if let place = store.places.first(where: { $0.id == visit.placeID }) {
                            NavigationLink {
                                XiaTodayVisitDetail(visit: visit, place: place)
                            } label: {
                                XiaPlaceLine(title: Text("\(visit.kind.label) \(place.label)"),
                                             symbol: visit.kind == .arrival ? "arrow.down.left" : "arrow.up.right",
                                             hue: visit.kind == .arrival ? XiaStyle.waiting : XiaStyle.secondary) {
                                    Text(visit.at, format: .dateTime.month().day().hour().minute())
                                }
                            }
                            .listRowBackground(XiaStyle.paper)
                            .listRowSeparatorTint(XiaStyle.hairline)
                            .contextMenu { correctionMenu(visit) }
                        }
                    }
                }
            }
        }
        .xiaInsetSettingsList()
        .navigationTitle("地点")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var sortedPlans: [XiaTravelPlan] {
        let now = Date.now
        return travel.plans.sorted { left, right in
            let past = left.isPast(at: now) || left.destinationSeenAt != nil
            if past != (right.isPast(at: now) || right.destinationSeenAt != nil) { return !past }
            let a = left.departureAt ?? left.nextTripChange ?? .distantFuture
            let b = right.departureAt ?? right.nextTripChange ?? .distantFuture
            return past ? a > b : a < b
        }
    }

    private func status(for plan: XiaTravelPlan) -> String? {
        if plan.cancelledAt != nil { return "已取消" }
        if plan.destinationSeenAt != nil { return "已到目的地附近" }
        if plan.isPast(at: .now) { return "提醒时段已结束" }
        if plan.pendingPlaceIDs(at: .now).contains(where: { lifecycle.mode(for: $0) != .arrivals }) {
            return "有地点未开启到达检测，点此设置"
        }
        return plan.boardingSeenAt == nil ? nil : "已到出发地附近"
    }

    @ViewBuilder
    private func correctionMenu(_ visit: XiaTodayVisit) -> some View {
        Menu("这个地点认错了", systemImage: "location.slash") {
            ForEach(store.places.filter { $0.id != visit.placeID }) { place in
                Button(place.label) { update { try store.correctVisit(id: visit.id, to: place.id) } }
            }
            Button("移除这条记录", role: .destructive) { update { try store.correctVisit(id: visit.id, to: nil) } }
        }
    }

    private func update(_ work: () throws -> Void) {
        do { try work(); error = nil }
        catch { self.error = error.localizedDescription }
    }
}

@MainActor
struct XiaSavedPlaceView: View {
    let place: XiaTodayPlace
    @Environment(\.dismiss) private var dismiss
    @State private var lifecycle = XiaTodayLifecycle.shared
    @State private var confirmStop = false
    @State private var problem: String?

    var body: some View {
        List {
            Section {
                if let radius = lifecycle.radius(for: place.id) {
                    LabeledContent("到达检测", value: "约 \(radius) 米")
                        .monospacedDigit()
                } else {
                    Text(lifecycle.mode(for: place.id)?.label ?? "目前只手动记录到达和离开")
                }
                XiaTravelPlaceButton(title: "在地图上选择位置", existing: place)
                XiaTravelPlaceButton(title: "使用当前位置", existing: place, useCurrent: true)
                if lifecycle.mode(for: place.id) != nil {
                    Button("停止自动记录", systemImage: "location.slash", role: .destructive) { confirmStop = true }
                }
            } header: {
                Text("位置和提醒")
            } footer: {
                Text("行程和地点待办需要开启到达检测。仅记录到访时，系统可能稍后才更新。")
            }
            Section("手动记录") {
                Button("确认已到达", systemImage: "location") { visit(.arrival) }
                Button("确认已离开", systemImage: "arrow.up.right") { visit(.departure) }
            }
            if let problem { Text(problem).foregroundStyle(.secondary) }
        }
        .xiaInsetSettingsList()
        .navigationTitle(place.label)
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("停止自动记录？", isPresented: $confirmStop, titleVisibility: .visible) {
            Button("停止自动记录", role: .destructive) {
                do { try lifecycle.stopMonitoring(place.id); problem = nil }
                catch { problem = error.localizedDescription }
            }
        } message: {
            Text("保留已保存的记录。与此地点关联的行程和待办将无法再自动检测到达。")
        }
    }

    private func visit(_ kind: XiaTodayVisitKind) {
        do {
            try XiaTodayStore.shared.recordVisit(placeID: place.id, kind: kind)
            lifecycle.refreshReminders()
            dismiss()
        } catch { problem = error.localizedDescription }
    }
}

@MainActor
struct XiaTravelSettingsButton: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button("打开系统设置", systemImage: "gearshape") {
            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
        }
    }
}

@MainActor
struct XiaTravelNotificationStatus: View {
    var body: some View {
        Text("系统通知已关闭。行程已保存，到站时收不到提醒。").foregroundStyle(.secondary)
        XiaTravelSettingsButton()
    }
}

// Both entry points use the same search → confirmation flow. A search alone never requests location.
@MainActor
struct XiaTravelPlaceButton: View {
    let title: String
    var existing: XiaTodayPlace? = nil
    var useCurrent = false
    var saved: (XiaTodayPlace) -> Void = { _ in }

    @State private var searching = false
    @State private var confirming = false
    @State private var pin: XiaTodayMapSearch.Result?

    var body: some View {
        Button(title, systemImage: useCurrent ? "location.circle" : "map") {
            pin = nil
            if useCurrent { confirming = true } else { searching = true }
        }
        .sheet(isPresented: $searching, onDismiss: {
            if pin != nil { confirming = true }
        }) {
            XiaTodayMapSearch(query: existing?.label ?? "") { pin = $0 }
        }
        .sheet(isPresented: $confirming) {
            XiaTravelPlaceSetup(existing: existing, pin: pin, saved: saved)
        }
    }
}

@MainActor
private struct XiaTravelPlaceSetup: View {
    let existing: XiaTodayPlace?
    let pin: XiaTodayMapSearch.Result?
    let saved: (XiaTodayPlace) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var lifecycle = XiaTodayLifecycle.shared
    @State private var name: String
    @State private var mode = XiaTodayPlaceMode.arrivals
    @State private var working = false
    @State private var problem: String?
    @State private var showSettings = false

    init(existing: XiaTodayPlace?, pin: XiaTodayMapSearch.Result?, saved: @escaping (XiaTodayPlace) -> Void) {
        self.existing = existing
        self.pin = pin
        self.saved = saved
        _name = State(initialValue: existing?.label ?? String((pin?.name ?? "").prefix(80)))
    }

    private var validName: Bool {
        (1...80).contains(name.trimmingCharacters(in: .whitespacesAndNewlines).count)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if let pin {
                        let center = CLLocationCoordinate2D(latitude: pin.coordinates.latitude, longitude: pin.coordinates.longitude)
                        Map(initialPosition: .region(MKCoordinateRegion(center: center, latitudinalMeters: 1_400,
                                                                      longitudinalMeters: 1_400)),
                            interactionModes: [.pan, .zoom]) {
                            MapCircle(center: center, radius: 500)
                                .foregroundStyle(XiaStyle.accent.opacity(0.12))
                            Marker(pin.name, coordinate: center).tint(XiaStyle.accent)
                        }
                        .frame(height: 155)
                        .clipShape(.rect(cornerRadius: 16))
                        .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(XiaStyle.hairline, lineWidth: 0.5) }
                        .accessibilityLabel("到达范围，\(pin.name)")
                        if let address = pin.address { Text(address).font(.subheadline).foregroundStyle(XiaStyle.secondary) }
                    }
                    if let existing {
                        LabeledContent("地点名称", value: existing.label)
                    } else {
                        TextField("地点名称，例如上海虹桥站", text: $name)
                            .accessibilityLabel("地点名称")
                    }
                } header: {
                    Text(pin == nil ? "当前位置" : "地图位置")
                }
                Section {
                    if pin == nil {
                        Picker("用途", selection: $mode) {
                            Text("到达检测").tag(XiaTodayPlaceMode.arrivals)
                            Text("仅记录到访").tag(XiaTodayPlaceMode.visits)
                        }
                        .pickerStyle(.segmented)
                    }
                    if mode == .arrivals {
                        Text("进入约 \(pin == nil ? 150 : 500) 米范围时，系统会检测到达。已关联的行程和待办可据此提醒你。")
                    } else {
                        Text("系统识别停留和离开后记一笔，不触发行程提醒。")
                    }
                    if let existing, lifecycle.mode(for: existing.id) != nil {
                        Text("保存后将替换「\(existing.label)」的位置和自动记录方式，相关行程和待办也会使用新设置。")
                            .foregroundStyle(.secondary)
                    }
                } footer: {
                    Text("后台检测需要「始终」允许位置并打开「精确位置」。不连续记录路线。")
                }
                Section {
                    if working {
                        ProgressView("正在设置地点…")
                    } else {
                        Button(mode == .arrivals ? "保存并开启到达检测" : "保存并记录到访", action: configure)
                            .font(.body.weight(.semibold))
                            .accessibilityIdentifier("places.confirm")
                            .disabled(!validName)
                    }
                    if let problem { Text(problem).foregroundStyle(.secondary) }
                    if showSettings { XiaTravelSettingsButton() }
                    if problem != nil && existing == nil {
                        Button("只保存名称，不开启定位", action: saveNameOnly).disabled(!validName)
                    }
                }
            }
            .disabled(working)
            .scrollContentBackground(.hidden)
            .background(XiaStyle.canvas)
            .tint(XiaStyle.accent)
            .navigationTitle("确认地点")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() }.disabled(working) }
            }
        }
        .interactiveDismissDisabled(working)
    }

    private func saveNameOnly() {
        do {
            let place = try XiaTodayStore.shared.addPlace(label: name)
            guard lifecycle.mode(for: place.id) == nil else {
                throw XiaTodayLifecycle.SetupError.duplicateName
            }
            saved(place)
            dismiss()
        } catch { problem = error.localizedDescription }
    }

    private func configure() {
        guard !working else { return }
        working = true
        problem = nil
        showSettings = false
        Task {
            defer { working = false }
            do {
                let place = try await lifecycle.configure(place: existing, label: name, mode: mode, pin: pin?.coordinates)
                if mode == .arrivals, XiaTravelStore.shared.plans.contains(where: {
                    $0.ticket.sourceAllowed && $0.pendingPlaceIDs(at: .now).contains(place.id)
                }) {
                    await lifecycle.requestReminderAuthorization()
                    lifecycle.checkTravelAtConfiguredPlace(place.id)
                }
                saved(place)
                dismiss()
            } catch {
                problem = error.localizedDescription
                if let reason = error as? XiaTodayLifecycle.SetupError {
                    showSettings = reason == .authorization || reason == .preciseLocation
                }
            }
        }
    }
}

@MainActor
private struct XiaTodayVisitDetail: View {
    let visit: XiaTodayVisit
    let place: XiaTodayPlace

    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var capture = HistoryCapture.shared
    @State private var entries: [HistoryEntry] = []
    @State private var source: HistoryEntry?
    private let store = XiaTodayStore.shared

    var body: some View {
        List {
            Section {
                LabeledContent(visit.kind.label, value: visit.at.formatted(date: .abbreviated, time: .shortened))
                if let departure { LabeledContent("离开", value: departure.formatted(date: .abbreviated, time: .shortened)) }
            }
            if departure != nil {
                Section("这段停留的记录") {
                    let allowed = entries.filter { entry in
                        entry.source == "notification"
                            ? XiaHistoryPolicy.allows(.notification, app: entry.app)
                            : entry.source == "screen" && capture.enabled && capture.keeps(entry.app)
                    }
                    ForEach(allowed) { entry in
                        Button { source = entry } label: {
                            XiaPlaceLine(title: Text(entry.title.isEmpty ? HistoryNames.app(entry.app) : entry.title),
                                         symbol: entry.source == "notification" ? "bell" : "doc.text") {
                                Text(entry.at, format: .dateTime.hour().minute())
                            }
                        }
                        .listRowBackground(XiaStyle.paper)
                        .listRowSeparatorTint(XiaStyle.hairline)
                    }
                    if allowed.isEmpty { Text("这段停留没有可关联的记录。").foregroundStyle(.secondary) }
                }
            }
        }
        .xiaInsetSettingsList()
        .navigationTitle(place.label)
        .task(id: scenePhase) {
            guard scenePhase == .active, UIApplication.shared.isProtectedDataAvailable else {
                if scenePhase == .background {
                    source = nil
                    entries = []
                }
                return
            }
            entries = []
            guard let departure else { return }
            let captured = await HistoryStore.shared.entries(from: visit.at, to: departure)
            guard !Task.isCancelled, UIApplication.shared.isProtectedDataAvailable else { return }
            entries = Array(captured.suffix(40).reversed())
        }
        .sheet(item: $source) { entry in
            let evidence: XiaTodayEvidence = entry.source == "notification"
                ? .notification(entryID: entry.id, appBundleID: entry.app, at: entry.at)
                : .history(entryID: entry.id, appBundleID: entry.app, at: entry.at)
            XiaTodayQuickAdd(suggestedTitle: entry.title, evidence: evidence)
        }
    }

    private var departure: Date? {
        guard visit.kind == .arrival else { return nil }
        return store.visits.first {
            $0.placeID == place.id && $0.historical == visit.historical && $0.kind == .departure && $0.at > visit.at
        }?.at
    }
}
