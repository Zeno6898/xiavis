import MapKit
import SwiftUI

enum XiaTodayPresentation {
    static func timeLabel(dueAt: Date?, day: Date?, wording: String?, calendar: Calendar = .current) -> String? {
        if let dueAt {
            let hour = calendar.component(.hour, from: dueAt)
            let minute = calendar.component(.minute, from: dueAt)
            let clock = String(format: "%02d:%02d", hour, minute)
            if calendar.isDateInToday(dueAt) { return "\(hour >= 18 ? "今晚" : "今天") \(clock)" }
            if calendar.isDateInTomorrow(dueAt) { return "明天 \(clock)" }
            return "\(dueAt.formatted(date: .abbreviated, time: .omitted)) \(clock)"
        }

        let text = wording?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard let day else { return text.isEmpty ? nil : text }
        let period = timePeriod(in: text)
        if calendar.isDateInToday(day) {
            return period == "晚上" ? "今晚" : "今天\(period)"
        }
        if calendar.isDateInTomorrow(day) {
            return period == "晚上" ? "明晚" : "明天\(period)"
        }
        return day.formatted(date: .abbreviated, time: .omitted) + (period.isEmpty ? "" : " \(period)")
    }

    static func headline(_ title: String, time: String?, unverified: Bool = false, recorded: String? = nil) -> String {
        guard let time else { return title }
        let timing = unverified ? "\(time)（待核对）" : time
        // A title such as “今晚18点和小禾吃饭” already includes the time in another format.
        if let recorded, !recorded.isEmpty {
            let prefix = recorded.filter { !$0.isWhitespace }
            var rest = title[...]
            for character in prefix {
                while rest.first?.isWhitespace == true { rest.removeFirst() }
                guard rest.first == character else { rest = title[...]; break }
                rest.removeFirst()
            }
            if rest.startIndex != title.startIndex, rest.first?.isNumber != true, rest.first != "的" {
                let action = rest.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.init(charactersIn: "·，,、：:")))
                if !action.isEmpty { return "\(timing) · \(action)" }
            }
        }
        if title.hasPrefix(time) {
            let separators = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "·，,、：:"))
            let action = String(title.dropFirst(time.count)).trimmingCharacters(in: separators)
            if action.isEmpty || action.hasPrefix("的") || action.first?.isNumber == true {
                return unverified ? "\(title)（时间待核对）" : title
            }
            return "\(timing) · \(action)"
        }
        return "\(timing) · \(title)"
    }

    static func evidenceLabel(_ evidence: XiaTodayEvidence) -> String {
        let kind: String
        let app: String
        let at: Date
        switch evidence {
        case .history(_, let bundle, let date):
            (kind, app, at) = ("读屏", bundle, date)
        case .notification(_, let bundle, let date):
            (kind, app, at) = ("通知", bundle, date)
        }
        let appName: String
        switch app.lowercased() {
        case "vn.com.vng.zingalo": appName = "Zalo"
        case "com.tencent.xin": appName = "微信"
        default: appName = "已授权的 App"
        }
        return "\(appName) · \(kind) · \(at.formatted(date: .abbreviated, time: .shortened))"
    }

    private static func timePeriod(in text: String) -> String {
        let wording = text.lowercased()
        if ["今晚", "明晚", "晚上", "晚间", "傍晚", "tối"].contains(where: wording.contains) { return "晚上" }
        if ["上午", "早上", "今早", "明早", "sáng"].contains(where: wording.contains) { return "上午" }
        if ["下午", "chiều"].contains(where: wording.contains) { return "下午" }
        if ["中午", "trưa"].contains(where: wording.contains) { return "中午" }
        return ""
    }
}

@MainActor
struct XiaTodayDetail: View {
    let itemID: UUID
    var embedded = false

    @Environment(\.dismiss) private var dismiss
    @State private var store = XiaTodayStore.shared
    @State private var editing: XiaTodayItem?
    @State private var choosingLocation = false
    @State private var error: String?

    var body: some View {
        if embedded { content }
        else { NavigationStack { content } }
    }

    private var content: some View {
        Group {
            if let item = store.items.first(where: { $0.id == itemID }) {
                Form {
                    Section {
                        Text(item.title)
                            .font(.title2.weight(.semibold))
                            .accessibilityAddTraits(.isHeader)
                            .accessibilityIdentifier("today.detail.title")
                        if item.isCompleted {
                            Label("已完成", systemImage: "checkmark.circle")
                                .foregroundStyle(.secondary)
                        }
                    }
                    schedule(item)
                    place(item)
                    if let note = item.note {
                        Section("备注") { Text(note).textSelection(.enabled) }
                    }
                    if let evidence = item.evidence {
                        Section("来源") {
                            XiaEvidenceLink(evidence: evidence)
                            if let update = item.refinementEvidence {
                                XiaEvidenceLink(evidence: update, label: "补充信息")
                            }
                        }
                    }
                }
                .scrollContentBackground(.hidden)
                .background(Tint.page)
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Button("编辑") { editing = item }
                            .accessibilityIdentifier("today.detail.edit")
                    }
                }
            } else {
                ContentUnavailableView("这件待办已找不到", systemImage: "checklist")
            }
        }
        .navigationTitle("待办详情")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !embedded {
                ToolbarItem(placement: .cancellationAction) { Button("完成") { dismiss() } }
            }
        }
        .sheet(item: $editing) { item in XiaTodayQuickAdd(editing: item) }
        .sheet(isPresented: $choosingLocation) {
            if let item = store.items.first(where: { $0.id == itemID }) {
                XiaTodayMapSearch(query: [item.invitationPlace, item.address].compactMap { $0 }.joined(separator: " ")) {
                    saveLocation($0)
                }
            }
        }
        .alert("无法更新待办", isPresented: .init(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("好", role: .cancel) {}
        } message: { Text(error ?? "") }
    }

    private func schedule(_ item: XiaTodayItem) -> some View {
        Section("时间") {
            let label = XiaTodayPresentation.timeLabel(dueAt: item.dueAt, day: item.scheduleDay, wording: item.scheduleText)
            LabeledContent("安排") {
                Text(label ?? "未安排").accessibilityIdentifier("today.detail.schedule")
            }
            if item.dueAt == nil, let recorded = item.scheduleText, recorded != label {
                LabeledContent("记录时间", value: recorded)
            }
            if item.scheduleDateUnverified {
                Label("原消息的日期待核对", systemImage: "calendar.badge.questionmark")
                    .foregroundStyle(.secondary)
                if !item.isCompleted, let day = item.suggestedDay, day >= Calendar.current.startOfDay(for: .now),
                   item.suggestedClock.map({ $0 > .now }) ?? true {
                    let clock = item.suggestedClock
                    let date = (clock ?? day).formatted(date: .abbreviated, time: clock == nil ? .omitted : .shortened)
                    Button(clock == nil || !item.reminderEnabled ? "确认是 \(date)" : "确认并在 \(date) 提醒") {
                        do {
                            try store.acceptSuggestedDay(id: item.id, expectedDay: day, expectedClock: clock)
                            if clock != nil && item.reminderEnabled {
                                Task { await XiaTodayLifecycle.shared.requestReminderAuthorization() }
                            }
                        } catch { self.error = error.localizedDescription }
                    }
                    .accessibilityIdentifier("today.detail.confirmDay")
                }
            }
            if !item.isCompleted, item.reminderStopped, (item.dueAt ?? .distantPast) > .now || item.placeID != nil {
                Button("恢复提醒", systemImage: "bell") {
                    do {
                        try store.resumeReminding(id: item.id)
                        Task { await XiaTodayLifecycle.shared.requestReminderAuthorization() }
                    } catch { self.error = error.localizedDescription }
                }
            } else if !item.isCompleted, item.reminderEnabled, (item.dueAt ?? .distantPast) > .now || item.placeID != nil {
                Button("停止提醒", systemImage: "bell.slash") {
                    do {
                        try store.stopReminding(id: item.id)
                        XiaTodayLifecycle.shared.cancelReminder(id: item.id)
                    } catch { self.error = error.localizedDescription }
                }
            }
            if item.invitationStatus == .tentative {
                Button("确认安排", systemImage: "checkmark.circle") {
                    do {
                        try store.updateItem(
                            id: item.id, title: item.title, dueAt: item.dueAt, scheduleDay: item.scheduleDay,
                            scheduleText: item.scheduleText, invitationPlace: item.invitationPlace, address: item.address,
                            coordinates: item.coordinates, note: item.note, placeID: item.placeID, confirmInvitation: true
                        )
                        if let due = item.dueAt, due > .now {
                            Task { await XiaTodayLifecycle.shared.requestReminderAuthorization() }
                        }
                    } catch { self.error = error.localizedDescription }
                }
            }
        }
    }

    private func place(_ item: XiaTodayItem) -> some View {
        Section("地点") {
            if let venue = item.invitationPlace {
                LabeledContent("地点名称", value: venue)
            }
            if let address = item.address {
                LabeledContent("地址", value: address).textSelection(.enabled)
            }
            if let point = item.coordinates {
                let coordinate = CLLocationCoordinate2D(latitude: point.latitude, longitude: point.longitude)
                let venue = item.invitationPlace ?? item.address ?? "目的地"
                XiaTodayVenueMap(coordinate: coordinate, title: venue)
                    .id("\(point.latitude),\(point.longitude)")
                Button("路线", systemImage: "arrow.triangle.turn.up.right.circle") {
                    let mapItem: MKMapItem
                    if #available(iOS 26.0, *) {
                        let location = CLLocation(latitude: point.latitude, longitude: point.longitude)
                        let address = item.address.flatMap { MKAddress(fullAddress: $0, shortAddress: nil) }
                        mapItem = MKMapItem(location: location, address: address)
                    } else {
                        mapItem = MKMapItem(placemark: MKPlacemark(coordinate: coordinate))
                    }
                    mapItem.name = venue
                    mapItem.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDriving])
                }
                Button("更换地图地点", systemImage: "mappin") { choosingLocation = true }
            } else {
                if item.invitationPlace == nil && item.address == nil {
                    Text("地点待确认").foregroundStyle(.secondary)
                }
                Button("在地图中选择", systemImage: "map") { choosingLocation = true }
            }
            if let id = item.placeID, let saved = store.places.first(where: { $0.id == id }) {
                LabeledContent("到达提醒", value: saved.label)
                if XiaTodayLifecycle.shared.mode(for: id) != .arrivals {
                    Text("这个地点需要手动确认到达。可在「地点」中开启自动到达检测。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func saveLocation(_ location: XiaTodayMapSearch.Result) {
        guard let item = store.items.first(where: { $0.id == itemID }) else { return }
        do {
            try store.updateItem(
                id: item.id, title: item.title, dueAt: item.dueAt, scheduleDay: item.scheduleDay,
                scheduleText: item.scheduleText, invitationPlace: location.name, address: location.address,
                coordinates: location.coordinates, note: item.note, placeID: item.placeID
            )
        } catch { self.error = error.localizedDescription }
    }
}

private struct XiaTodayVenueMap: View {
    let coordinate: CLLocationCoordinate2D
    let title: String

    var body: some View {
        Map(initialPosition: .region(MKCoordinateRegion(center: coordinate, latitudinalMeters: 800, longitudinalMeters: 800)),
            interactionModes: [.pan, .zoom]) {
            Marker(title, coordinate: coordinate)
        }
        .frame(height: 190)
        .clipShape(.rect(cornerRadius: 12))
        .accessibilityLabel("地点地图，\(title)")
    }
}

@MainActor
struct XiaTodayMapSearch: View {
    struct Result: Identifiable {
        let id = UUID()
        let name: String
        let address: String?
        let coordinates: XiaTodayCoordinates
    }

    @Environment(\.dismiss) private var dismiss
    @State private var query: String
    @State private var results: [Result] = []
    @State private var operation: MKLocalSearch?
    @State private var feedback: String?
    @State private var searched = false
    let choose: (Result) -> Void

    init(query: String, choose: @escaping (Result) -> Void) {
        _query = State(initialValue: query)
        self.choose = choose
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("餐馆名、地址或城市", text: $query)
                        .submitLabel(.search)
                        .onSubmit(search)
                    Button("搜索", systemImage: "magnifyingglass", action: search)
                        .disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || operation != nil)
                }
                if operation != nil { ProgressView("正在搜索") }
                if let feedback {
                    Text(feedback).foregroundStyle(.secondary)
                } else if searched && results.isEmpty {
                    Text("没有匹配的地点。可加上城市或街道再搜。").foregroundStyle(.secondary)
                }
                ForEach(results) { result in
                    Button {
                        choose(result)
                        dismiss()
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(result.name).foregroundStyle(.primary)
                            if let address = result.address {
                                Text(address).font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle("选择地图地点")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
            }
            .onChange(of: query) { _, _ in
                operation?.cancel()
                operation = nil
                results = []
                searched = false
                feedback = nil
            }
            .onDisappear {
                operation?.cancel()
                operation = nil
            }
        }
    }

    private func search() {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, operation == nil else { return }
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = text
        request.resultTypes = [.pointOfInterest, .address]
        let lookup = MKLocalSearch(request: request)
        operation = lookup
        feedback = nil
        searched = false
        Task {
            defer { if operation === lookup { operation = nil } }
            do {
                let response = try await lookup.start()
                guard operation === lookup else { return }
                results = response.mapItems.prefix(10).compactMap { item in
                    let coordinate: CLLocationCoordinate2D
                    let address: String?
                    if #available(iOS 26.0, *) {
                        coordinate = item.location.coordinate
                        address = item.address?.fullAddress
                    } else {
                        coordinate = item.placemark.coordinate
                        address = item.placemark.title
                    }
                    guard CLLocationCoordinate2DIsValid(coordinate) else { return nil }
                    return Result(name: item.name ?? text, address: address,
                                  coordinates: XiaTodayCoordinates(latitude: coordinate.latitude, longitude: coordinate.longitude))
                }
                searched = true
            } catch {
                guard operation === lookup else { return }
                feedback = "地图暂时搜不到。可稍后重试，或先保留手动填写的地点。"
            }
        }
    }
}
