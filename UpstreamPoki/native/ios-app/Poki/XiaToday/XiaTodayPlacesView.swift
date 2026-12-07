import SwiftUI
import UIKit

@MainActor
struct XiaTodayPlacesView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var store = XiaTodayStore.shared
    @State private var lifecycle = XiaTodayLifecycle.shared
    @State private var addingPlace = false
    @State private var configuring = false
    @State private var name = ""
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                Section("已确认地点") {
                    ForEach(store.places) { place in
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(place.label)
                                if let mode = lifecycle.mode(for: place.id) {
                                    Text(mode.label).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            menu(for: place)
                        }
                    }
                    Button("命名地点", systemImage: "plus") { addingPlace = true }
                    if let problem = lifecycle.locationError {
                        Text(problem).foregroundStyle(.secondary)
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
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
        .alert("命名地点", isPresented: $addingPlace) {
            TextField("例如办公室", text: $name)
            Button("取消", role: .cancel) { name = "" }
            Button("保存") {
                update { try store.addPlace(label: name) }
                name = ""
            }
        }
        .alert("地点", isPresented: .init(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("打开系统设置") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
            Button("好", role: .cancel) {}
        } message: { Text(error ?? "") }
    }

    private func menu(for place: XiaTodayPlace) -> some View {
        Menu {
            Button("确认已到达", systemImage: "location") { visit(place, kind: .arrival) }
            Button("确认已离开", systemImage: "arrow.up.right") { visit(place, kind: .departure) }
            Divider()
            Button("在当前位置设为到访地点", systemImage: "location.circle") { configure(place.id, mode: .visits) }
            Button("在当前位置启用到达提醒", systemImage: "bell.circle") { configure(place.id, mode: .arrivals) }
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

    private func configure(_ placeID: UUID, mode: XiaTodayPlaceMode) {
        configuring = true
        Task {
            defer { configuring = false }
            do { try await lifecycle.configureHere(placeID, mode: mode) }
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

    @ObservedObject private var lock = HistoryLock.shared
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
                    if !lock.unlocked {
                        Label("请先在感知中解锁屏幕历史。", systemImage: "lock").foregroundStyle(.secondary)
                    } else {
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
        }
        .navigationTitle(place.label)
        .task(id: lock.unlocked) {
            entries = []
            guard lock.unlocked, let departure else { return }
            let captured = await HistoryStore.shared.entries(from: visit.at, to: departure)
            guard !Task.isCancelled, lock.unlocked else { return }
            entries = Array(captured.suffix(40).reversed())
        }
        .onChange(of: lock.unlocked) { _, unlocked in if !unlocked { source = nil } }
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
