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
        if let action = actionTitle(title, removing: recorded) {
            return "\(timing) · \(action)"
        }
        if title.hasPrefix(time) {
            guard let action = actionTitle(title, removing: time) else {
                return unverified ? "\(title)（时间待核对）" : title
            }
            return "\(timing) · \(action)"
        }
        return "\(timing) · \(title)"
    }

    /// Only separate a known leading time. Never rewrite a phrase in the middle of the title.
    static func actionTitle(_ title: String, removing recorded: String?) -> String? {
        guard let recorded, !recorded.isEmpty else { return nil }
        var rest = title[...]
        for character in recorded where !character.isWhitespace {
            while rest.first?.isWhitespace == true { rest.removeFirst() }
            guard rest.first == character else { return nil }
            rest.removeFirst()
        }
        guard rest.startIndex != title.startIndex else { return nil }
        let action = rest.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.init(charactersIn: "·，,、：:")))
        guard !action.isEmpty, action.first?.isNumber != true, !action.hasPrefix("的"),
              !action.hasPrefix("左右"), !action.hasPrefix("前后") else { return nil }
        return action
    }

    /// Keep a relative prefix in the schedule so "明天吃饭" does not read
    /// "今天 · 明天吃饭" after midnight, or retain yesterday's time after an edit.
    static func actionTitle(for item: XiaTodayItem) -> String {
        guard let wording = item.scheduleText,
              item.dueAt != nil || isRelativePeriod(wording) else { return item.title }
        return actionTitle(item.title, removing: wording) ?? item.title
    }

    // The parser can separate a day and its period with a space. Only remove
    // these complete expressions. A clock with no due date still belongs in the title.
    private static func isRelativePeriod(_ wording: String) -> Bool {
        let phrase = wording.lowercased().filter { !$0.isWhitespace }
        let days = ["今天", "今晚", "今早", "明天", "明晚", "明早", "后天", "後天", "大后天", "大後天",
                    "hômnay", "ngàymai", "ngàykia", "ngàymốt", "sángnay", "trưanay", "chiềunay", "tốinay",
                    "sángmai", "trưamai", "chiềumai", "tốimai"]
        guard let day = days.first(where: { phrase.hasPrefix($0) }) else { return false }
        let rest = String(phrase.dropFirst(day.count))
        return rest.isEmpty || ["早上", "上午", "中午", "下午", "傍晚", "晚上", "晚间",
                                "sáng", "trưa", "chiều", "tối", "buổisáng", "buổitrưa", "buổichiều", "buổitối"].contains(rest)
    }

    static func rescheduledTitle(_ title: String) -> String {
        guard let wording = XiaInvitation.manualSchedule(in: title).text,
              isRelativePeriod(wording) || XiaInvitation.manualDueDate(in: title) != nil else { return title }
        return actionTitle(title, removing: wording) ?? title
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

    static func timePeriod(in text: String) -> String {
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
    @Environment(\.dynamicTypeSize) private var typeSize
    @ObservedObject private var capture = HistoryCapture.shared
    @State private var store = XiaTodayStore.shared
    @State private var editing: XiaTodayItem?
    @State private var choosingLocation = false
    @State private var error: String?

    var body: some View {
        if embedded { content }
        else { NavigationStack { content } }
    }

    private var currentItem: XiaTodayItem? {
        store.items.first {
            $0.id == itemID && !$0.inactive(at: .now) && XiaTodayCommand.visible($0)
        }
    }

    private var content: some View {
        Group {
            if let item = currentItem {
                Form {
                    Section {
                        overview(item)
                            .listRowInsets(EdgeInsets())
                            .listRowSeparator(.hidden)
                            .listRowBackground(Color.clear)
                    }
                    if item.follow != nil { sources(item) }
                    if item.follow == nil || item.dueAt != nil || item.scheduleDay != nil ||
                        item.scheduleText != nil || item.placeID != nil {
                        schedule(item)
                            .listRowBackground(XiaStyle.paper)
                    }
                    if !item.needsReview || item.invitationPlace != nil || item.address != nil ||
                        item.coordinates != nil || item.placeID != nil {
                        place(item)
                            .listRowBackground(XiaStyle.paper)
                    }
                    if let note = item.note {
                        Section("备注") {
                            Text(note).lineSpacing(4).foregroundStyle(XiaStyle.ink).textSelection(.enabled)
                        }
                        .listRowBackground(XiaStyle.paper)
                    }
                    if item.follow == nil { sources(item) }
                    if item.follow != nil {
                        Section {
                            Button(item.needsReview ? "忽略" : "与我无关", systemImage: "eye.slash") {
                                do {
                                    try XiaTodayAction.ignore(item.id)
                                    dismiss()
                                } catch { self.error = error.localizedDescription }
                            }
                        } footer: {
                            Text("收起这件事，至少 14 天内不再从同一线索生成。原记录保留。")
                        }
                        .tint(XiaStyle.secondary)
                        .listRowBackground(XiaStyle.paper)
                    }
                }
                .scrollContentBackground(.hidden)
                .background(XiaStyle.canvas)
                .tint(XiaStyle.accent)
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Button(item.needsReview ? "编辑并加入" : "编辑") { editing = item }
                            .accessibilityIdentifier("today.detail.edit")
                    }
                }
            } else {
                ContentUnavailableView("这件待办暂不可用", systemImage: "checklist",
                                       description: Text("事项可能已收起、已删除，或来源权限已关闭。"))
            }
        }
        .navigationTitle(currentItem?.follow == nil ? "待办详情" : "事项详情")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !embedded {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }.accessibilityIdentifier("today.detail.close")
                }
            }
        }
        .onChange(of: currentItem?.id) { _, current in
            guard current == nil else { return }
            editing = nil
            choosingLocation = false
        }
        .sheet(item: $editing) { item in
            if currentItem != nil { XiaTodayQuickAdd(editing: item) }
        }
        .sheet(isPresented: $choosingLocation) {
            if let item = currentItem, !item.needsReview {
                XiaTodayMapSearch(query: [item.invitationPlace, item.address].compactMap { $0 }.joined(separator: " ")) {
                    saveLocation($0)
                }
            }
        }
        .alert("无法更新待办", isPresented: .init(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("好", role: .cancel) {}
        } message: { Text(error ?? "") }
    }

    @ViewBuilder private func sources(_ item: XiaTodayItem) -> some View {
        let records = item.allEvidence
        if !records.isEmpty {
            Section(records.count > 1 ? "来源 · \(records.count) 条，最近的在前" : "来源") {
                ForEach(records.indices.reversed(), id: \.self) { index in
                    XiaEvidenceLink(evidence: records[index],
                                    label: index == 0 ? "核对原文" : index == records.count - 1 ? "查看最新记录" : "后续记录 \(index)")
                        .lineLimit(nil)
                }
            }
            .listRowBackground(XiaStyle.paper)
        }
    }

    private func overview(_ item: XiaTodayItem) -> some View {
        let heading = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 12))
        return VStack(alignment: .leading, spacing: 12) {
            heading {
                if item.needsReview {
                    XiaStatusGlyph(.review).accessibilityHidden(true)
                } else if item.awaitingProgress {
                    XiaStatusGlyph(.waiting).accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 5) {
                    if let caption = item.followCaption {
                        Text(caption)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(item.needsReview ? XiaStyle.review : item.awaitingProgress ? XiaStyle.waiting : XiaStyle.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Text(XiaTodayPresentation.actionTitle(for: item))
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(XiaStyle.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("today.detail.title")
                }
            }
            if item.follow != nil,
               let time = XiaTodayPresentation.timeLabel(dueAt: item.dueAt, day: item.scheduleDay, wording: item.scheduleText) {
                Text(item.scheduleDateUnverified ? "\(time) · 日期待核对" : time)
                    .font(.subheadline.weight(.medium).monospacedDigit())
                    .foregroundStyle(item.scheduleDateUnverified ? XiaStyle.review : XiaStyle.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if item.needsReview || item.awaitingProgress {
                Text(followExplanation(item))
                    .font(.footnote)
                    .foregroundStyle(XiaStyle.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Rectangle().fill(XiaStyle.hairline).frame(height: 0.5).accessibilityHidden(true)
            if item.needsReview {
                reviewActions(item)
            } else {
                completion(item)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 18).padding(.top, 18).padding(.bottom, 12)
        .xiaSurface()
    }

    private func followExplanation(_ item: XiaTodayItem) -> String {
        if item.needsReview {
            return item.follow?.direction == nil ? "确认前不会提醒你。" : "还不能确定由谁处理。确认前不会提醒你。"
        }
        if let due = item.expectedProgress(), due <= .now {
            return "已过约定时间，已保存的记录里还没看到结果。"
        }
        return "等对方处理，暂不计入今天的待办，也不设提醒。"
    }

    private func reviewActions(_ item: XiaTodayItem) -> some View {
        let accept = Button {
            do { try XiaTodayAction.accept(item.id); dismiss() }
            catch { self.error = error.localizedDescription }
        } label: {
            Text("加入待办")
                .foregroundStyle(XiaStyle.accent)
                .padding(.horizontal, 16).frame(minHeight: 44)
                .background(XiaStyle.accent.opacity(0.09), in: Capsule())
        }
        let wait = Button {
            do { try store.acceptFollowUp(item.id, waiting: true); dismiss() }
            catch { self.error = error.localizedDescription }
        } label: {
            Text("等对方")
                .foregroundStyle(XiaStyle.waiting)
                .padding(.horizontal, 8).frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        return Group {
            if item.follow?.direction != nil {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { accept.fixedSize(); wait.fixedSize() }
                    VStack(alignment: .leading, spacing: 4) { accept; wait }
                }
            } else {
                accept
            }
        }
        .font(.subheadline.weight(.semibold))
        .buttonStyle(.plain)
    }

    private func completion(_ item: XiaTodayItem) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5))
            : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            if item.isCompleted {
                Label(item.cancelled ? "已取消" : "已完成", systemImage: item.cancelled ? "xmark.circle" : "checkmark.circle.fill")
                    .foregroundStyle(item.cancelled ? XiaStyle.secondary : Tint.greenInk)
                    .accessibilityIdentifier("today.detail.completed")
                if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
            }
            Button(item.isCompleted ? "重新打开" : "标记完成", systemImage: item.isCompleted ? "arrow.uturn.backward" : "checkmark.circle") {
                do { try XiaTodayAction.setCompleted(!item.isCompleted, id: item.id) }
                catch { self.error = error.localizedDescription }
            }
            .buttonStyle(.borderless)
            .frame(minHeight: 44)
            .accessibilityLabel(item.isCompleted ? "重新打开" : "标记完成")
            .accessibilityIdentifier("today.detail.toggle-completion")
        }
        .font(.subheadline.weight(.medium))
    }

    private func schedule(_ item: XiaTodayItem) -> some View {
        Section("时间") {
            let label = XiaTodayPresentation.timeLabel(dueAt: item.dueAt, day: item.scheduleDay, wording: item.scheduleText)
            LabeledContent("安排") {
                Text(label ?? "未安排")
                    .monospacedDigit()
                    .foregroundStyle(label == nil ? XiaStyle.secondary : XiaStyle.ink)
                    .accessibilityIdentifier("today.detail.schedule")
            }
            if item.dueAt == nil, let recorded = item.scheduleText, recorded != label {
                LabeledContent("原时间表述", value: recorded)
            }
            if item.scheduleDateUnverified {
                Label("日期待核对，暂不发送定时通知", systemImage: "calendar")
                    .font(.subheadline).foregroundStyle(XiaStyle.review)
                if !item.isCompleted, !item.needsReview, !item.awaitingProgress, let day = item.suggestedDay, day >= Calendar.current.startOfDay(for: .now),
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
            if !item.isCompleted, !item.needsReview, !item.awaitingProgress, item.reminderStopped, (item.dueAt ?? .distantPast) > .now || item.placeID != nil {
                Button("恢复提醒", systemImage: "bell") {
                    do {
                        try store.resumeReminding(id: item.id)
                        Task { await XiaTodayLifecycle.shared.requestReminderAuthorization() }
                    } catch { self.error = error.localizedDescription }
                }
            } else if !item.isCompleted, !item.needsReview, !item.awaitingProgress, item.reminderEnabled, (item.dueAt ?? .distantPast) > .now || item.placeID != nil {
                Button("停止提醒", systemImage: "bell.slash") {
                    do {
                        try store.stopReminding(id: item.id)
                        XiaTodayLifecycle.shared.cancelReminder(id: item.id)
                    } catch { self.error = error.localizedDescription }
                }
            }
            if !item.isCompleted, !item.needsReview, item.invitationStatus == .tentative {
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
                LabeledContent("地点名称") {
                    Text(venue).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
            }
            if let address = item.address {
                LabeledContent("地址") {
                    Text(address).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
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
                if !item.needsReview {
                    Button("更换地图地点", systemImage: "mappin") { choosingLocation = true }
                }
            } else if !item.needsReview {
                if item.follow == nil && item.invitationPlace == nil && item.address == nil {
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
        guard let item = currentItem, !item.needsReview else { return }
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
        .clipShape(.rect(cornerRadius: 15, style: .continuous))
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
                    TextField("地点名称、地址或城市", text: $query)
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
                            Text(result.name).font(.body.weight(.medium)).foregroundStyle(XiaStyle.ink)
                            if let address = result.address {
                                Text(address).font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(XiaStyle.canvas)
            .tint(XiaStyle.accent)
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
