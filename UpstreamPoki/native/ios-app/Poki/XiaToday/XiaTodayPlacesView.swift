import SwiftUI
import UIKit

@MainActor
struct XiaTodayPlacesView: View {
    var embedded = false

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var store = XiaTodayStore.shared
    @State private var lifecycle = XiaTodayLifecycle.shared
    @State private var travel = XiaTravelStore.shared
    @State private var addingPlace = false
    @State private var choosingTrip = false
    @State private var configuring = false
    @State private var mapPlace: XiaTodayPlace?
    @State private var pendingPin: Pin?
    @State private var proposedPin: Pin?

    private struct Pin: Identifiable {
        let place: XiaTodayPlace
        let result: XiaTodayMapSearch.Result
        var id: UUID { place.id }
    }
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
        .task {
            lifecycle.start()
            travel.reloadIfNeeded()
        }
        .sheet(isPresented: $choosingTrip) {
            XiaTravelTicketPicker(places: travelPlaces) { choosingTrip = false }
        }
        .sheet(item: $mapPlace, onDismiss: {
            proposedPin = pendingPin
            pendingPin = nil
        }) { place in
            XiaTodayMapSearch(query: place.label) { result in
                pendingPin = Pin(place: place, result: result)
            }
        }
        .alert(item: $proposedPin) { pin in
            let address = [pin.result.name, pin.result.address].compactMap { $0 }.joined(separator: "\n")
            return Alert(title: Text("用作「\(pin.place.label)」的到达地点？"),
                         message: Text("\(address)\n将替换此地点原有的自动记录设置。由系统检测到达，范围约 500 米。"),
                         primaryButton: .default(Text("启用到达检测")) {
                             configure(pin.place.id, mode: .arrivals, pin: pin.result.coordinates)
                         }, secondaryButton: .cancel(Text("取消")))
        }
        .alert("命名地点", isPresented: $addingPlace) {
            TextField("例如上海虹桥站", text: $name)
            Button("取消", role: .cancel) { name = "" }
            Button("保存") {
                update { try store.addPlace(label: name) }
                name = ""
            }
        }
    }

    private var travelPlaces: [XiaTodayPlace] {
        store.places.filter { lifecycle.mode(for: $0.id) == .arrivals }
    }

    private var content: some View {
        List {
            Section("行程") {
                ForEach(travel.plans.sorted { $0.departureAt < $1.departureAt }) { plan in
                    NavigationLink {
                        XiaTravelPlanDetail(id: plan.id)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Label("\(plan.ticket.kind.label) \(plan.ticket.service)", systemImage: "ticket")
                            if plan.destinationSeenAt != nil {
                                Text("已匹配目的地附近").font(.caption).foregroundStyle(.secondary)
                            } else if plan.boardingSeenAt != nil {
                                Text("已到出发地点附近，可以核对票面信息").font(.caption).foregroundStyle(.secondary)
                            } else {
                                Text(plan.departureAt, format: .dateTime.month().day().hour().minute())
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .swipeActions(allowsFullSwipe: false) {
                        Button("移除行程", role: .destructive) {
                            update {
                                try travel.remove(plan.id)
                                lifecycle.removeTravelNotifications(plan.id)
                            }
                        }
                    }
                }
                Button("从近期票据添加行程", systemImage: "ticket") { choosingTrip = true }
                if let problem = travel.loadError { Text(problem).foregroundStyle(.secondary) }
            }
            Section("已确认地点") {
                ForEach(store.places) { place in
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(place.label)
                            if let mode = lifecycle.mode(for: place.id) {
                                if let radius = lifecycle.radius(for: place.id) {
                                    Text("到达检测 · 约 \(radius) 米").font(.caption).foregroundStyle(.secondary)
                                } else {
                                    Text(mode.label).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                        Spacer()
                        menu(for: place)
                    }
                }
                Button("命名地点", systemImage: "plus") { addingPlace = true }
                if let problem = error ?? lifecycle.locationError {
                    Text(problem).foregroundStyle(.secondary)
                    Button("打开系统设置") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                }
            }
            if !store.visits.isEmpty {
                Section("到访") {
                    ForEach(store.visits.reversed()) { visit in
                        if let place = store.places.first(where: { $0.id == visit.placeID }) {
                            NavigationLink {
                                XiaTodayVisitDetail(visit: visit, place: place)
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Label("\(visit.kind.label) \(place.label)", systemImage: visit.kind == .arrival ? "location" : "arrow.up.right")
                                    Text(visit.at, format: .dateTime.month().day().hour().minute())
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .contextMenu { correctionMenu(visit) }
                        }
                    }
                }
            }
        }
        .navigationTitle("地点")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func menu(for place: XiaTodayPlace) -> some View {
        Menu {
            Button("确认已到达", systemImage: "location") { visit(place, kind: .arrival) }
            Button("确认已离开", systemImage: "arrow.up.right") { visit(place, kind: .departure) }
            Divider()
            Button("在地图上选车站或机场", systemImage: "map") { mapPlace = place }
            Button("在当前位置设为到访地点", systemImage: "location.circle") { configure(place.id, mode: .visits) }
            Button("在这里开启行程到达检测", systemImage: "bell.circle") { configure(place.id, mode: .arrivals) }
            if lifecycle.mode(for: place.id) != nil {
                Button("停止自动记录", systemImage: "location.slash", role: .destructive) {
                    update { try lifecycle.stopMonitoring(place.id) }
                }
            }
        } label: {
            if configuring { ProgressView().frame(width: 44, height: 44) }
            else {
                Image(systemName: "ellipsis.circle").font(.title3).frame(width: 44, height: 44)
                    .accessibilityLabel("设置 \(place.label)")
            }
        }
        .disabled(configuring)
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

    private func configure(_ placeID: UUID, mode: XiaTodayPlaceMode, pin: XiaTodayCoordinates? = nil) {
        configuring = true
        error = nil
        Task {
            defer { configuring = false }
            do { try await lifecycle.configure(placeID, mode: mode, pin: pin) }
            catch { self.error = error.localizedDescription }
        }
    }

    private func visit(_ place: XiaTodayPlace, kind: XiaTodayVisitKind) {
        update {
            try store.recordVisit(placeID: place.id, kind: kind)
            lifecycle.refreshReminders()
        }
    }

    private func update(_ work: () throws -> Void) {
        do { try work() }
        catch { self.error = error.localizedDescription }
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
                            ? XiaHistoryPolicy.allows(.notification, app: entry.app) : capture.keeps(entry.app)
                    }
                    ForEach(allowed) { entry in
                        Button { source = entry } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(entry.title.isEmpty ? HistoryNames.app(entry.app) : entry.title)
                                Text(entry.at, format: .dateTime.hour().minute()).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    if allowed.isEmpty { Text("这段停留没有可关联的记录。").foregroundStyle(.secondary) }
                }
            }
        }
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
