import SwiftUI
import UIKit

@MainActor
struct XiaTravelTicketPicker: View {
    let places: [XiaTodayPlace]
    let close: () -> Void

    @State private var tickets: [XiaTravelTicket] = []
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            List {
                if places.isEmpty {
                    Section {
                        Text("返回「地点」命名车站或机场，点地点右侧的菜单，在地图上选择位置或在现场开启到达检测。")
                            .foregroundStyle(.secondary)
                    }
                } else if !loaded {
                    ProgressView()
                } else if tickets.isEmpty {
                    Text("在获准采集的近期通知或页面中，暂未找到带明确出票信息的车次或航班。")
                        .foregroundStyle(.secondary)
                } else {
                    Section("近期已出票据") {
                        ForEach(tickets) { ticket in
                            NavigationLink {
                                XiaTravelEditor(ticket: ticket, places: places, finished: close)
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("\(ticket.kind.label) \(ticket.service)")
                                    XiaTravelSourceLabel(ticket: ticket)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("添加行程")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭", action: close) } }
        }
        .task { await load() }
    }

    private func load() async {
        guard !places.isEmpty, UIApplication.shared.isProtectedDataAvailable else { return }
        let capture = HistoryCapture.shared
        let screenApps: Set<String>
        if capture.enabled {
            let installed = await HistoryStore.shared.apps()
            screenApps = Set(installed.filter { capture.keeps($0) }.map { $0.lowercased() })
        } else {
            screenApps = []
        }
        let entries = await HistoryStore.shared.travelTicketEntries(
            since: Date().addingTimeInterval(-30 * 86_400),
            notificationApps: XiaHistoryPolicy.allowedApps(.notification), screenApps: screenApps
        )
        guard !Task.isCancelled, UIApplication.shared.isProtectedDataAvailable else { return }
        tickets = entries.compactMap(XiaTravelTicket.read).filter { $0.sourceAllowed }
        loaded = true
    }
}

@MainActor
private struct XiaTravelEditor: View {
    let ticket: XiaTravelTicket
    let places: [XiaTodayPlace]
    let finished: () -> Void

    @State private var departurePlace: UUID?
    @State private var destinationPlace: UUID?
    @State private var departureAt = Date().addingTimeInterval(3_600)
    @State private var destinationAt = Date().addingTimeInterval(4 * 3_600)
    @State private var saving = false
    @State private var errorMessage: String?

    var body: some View {
        Form {
            Section("票面信息") {
                XiaTravelTicketFields(ticket: ticket)
                XiaTravelSourceLabel(ticket: ticket)
            }
            Section {
                Picker("出发地点", selection: $departurePlace) {
                    Text("选择车站或机场").tag(nil as UUID?)
                    ForEach(places) { place in Text(place.label).tag(Optional(place.id)) }
                }
                DatePicker("出发日期和时间", selection: $departureAt, in: Date()...)
                Picker("目的地（可选）", selection: $destinationPlace) {
                    Text("无需目的地提醒").tag(nil as UUID?)
                    ForEach(places.filter { $0.id != departurePlace }) { place in
                        Text(place.label).tag(Optional(place.id))
                    }
                }
                if destinationPlace != nil {
                    DatePicker("预计抵达时间", selection: $destinationAt, in: departureAt...)
                }
            } header: {
                Text("确认行程")
            } footer: {
                Text("请按票面核对日期，并使用手机当前时区（\(TimeZone.current.identifier)）填写。到达选定地点附近才会提示。加入行程只保存这里显示的票面字段。")
            }
            Section {
                Button("保存行程并启用到达提示") { save() }
                    .disabled(departurePlace == nil || saving)
                if let errorMessage { Text(errorMessage).foregroundStyle(.secondary) }
            }
        }
        .navigationTitle("\(ticket.kind.label) \(ticket.service)")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: departurePlace) { _, current in
            if destinationPlace == current { destinationPlace = nil }
        }
        .onChange(of: departureAt) { _, current in
            if destinationAt <= current { destinationAt = current.addingTimeInterval(3_600) }
        }
    }

    private func save() {
        guard let departurePlace else { return }
        let plan = XiaTravelPlan(ticket: ticket, departurePlaceID: departurePlace, departureAt: departureAt,
                                 destinationPlaceID: destinationPlace,
                                 destinationAt: destinationPlace == nil ? nil : destinationAt)
        saving = true
        errorMessage = nil
        Task {
            defer { saving = false }
            do {
                try await XiaTravelStore.shared.add(plan)
                let lifecycle = XiaTodayLifecycle.shared
                await lifecycle.requestReminderAuthorization()
                lifecycle.checkTravelAtConfiguredPlace(plan.departurePlaceID)
                finished()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

@MainActor
struct XiaTravelPlanDetail: View {
    let id: UUID

    @State private var travel = XiaTravelStore.shared
    @State private var places = XiaTodayStore.shared

    var body: some View {
        List {
            if let plan = travel.plans.first(where: { $0.id == id }) {
                if plan.ticket.sourceAllowed {
                    Section("票面信息") {
                        XiaTravelTicketFields(ticket: plan.ticket)
                        XiaTravelSourceLabel(ticket: plan.ticket)
                    }
                } else {
                    Text("来源的采集权限已关闭，行程提示已停用。").foregroundStyle(.secondary)
                }
                Section("行程") {
                    LabeledContent("出发", value: label(for: plan.departurePlaceID))
                    LabeledContent("出发时间") { Text(plan.departureAt, format: .dateTime.month().day().hour().minute()) }
                    if let destination = plan.destinationPlaceID, let at = plan.destinationAt {
                        LabeledContent("目的地", value: label(for: destination))
                        LabeledContent("预计抵达") { Text(at, format: .dateTime.month().day().hour().minute()) }
                    }
                }
                if let arrival = plan.destinationSeenAt {
                    Section("到达目的地附近") { Text(XiaTravelPlan.Phase.destination.notificationBody(at: arrival)) }
                } else if plan.boardingSeenAt != nil {
                    Section("已到出发地点附近") { Text("门口信息可能会变动，请核对现场屏幕和承运方通知。") }
                }
            }
        }
        .navigationTitle("行程")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func label(for id: UUID) -> String {
        places.places.first(where: { $0.id == id })?.label ?? "地点不可用"
    }
}

private struct XiaTravelSourceLabel: View {
    let ticket: XiaTravelTicket

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(ticket.source == "notification" ? "来自 \(HistoryNames.app(ticket.app)) 的通知" : "来自 \(HistoryNames.app(ticket.app)) 的页面")
            Text(ticket.capturedAt, format: .dateTime.year().month().day().hour().minute())
        }
        .font(.caption)
        .foregroundStyle(.secondary)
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
