import Combine
import SwiftUI

/// A transient answer in the composer, never part of the model's conversation.
@MainActor
struct XiaChatTodayCard: View {
    let reply: XiaTodayCommand.Reply
    let correct: () -> Void
    let dismissLocal: () -> Void
    @Environment(\.openXiaToday) private var openToday
    @Environment(\.dynamicTypeSize) private var typeSize
    @ObservedObject private var history = HistoryCapture.shared
    @State private var accessRevision = HistoryCapture.accessRevision
    @State private var today = XiaTodayStore.shared
    @State private var travel = XiaTravelStore.shared
    @State private var route: Route?

    private enum Route: Identifiable {
        case detail(UUID), edit(UUID), trip(UUID), matches(UUID, XiaTodayCommand.Focus)

        var id: UUID {
            switch self {
            case .detail(let id), .edit(let id), .trip(let id), .matches(let id, _): id
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch reply.kind {
            case .today:
                let items = today.items.filter { XiaTodayCommand.visible($0) }
                let agenda = XiaTodayAgenda(items: items, now: .now, visits: today.visits)
                header(XiaTodayCommand.todaySummary(agenda), icon: "checklist")
                ForEach(agenda.priorities.prefix(2)) { item in
                    row(XiaTodayCommand.headline(item), route: .detail(item.id))
                }
            case .focus(let focus):
                let items = today.items.filter { XiaTodayCommand.visible($0) }
                let agenda = XiaTodayAgenda(items: items, now: .now, visits: today.visits)
                let matches = focus.items(agenda)
                let limit = focus == .priority ? 1 : 2
                header(focus.summary(agenda), icon: symbol(for: focus),
                       showMatches: matches.count > limit ? focus : nil)
                ForEach(matches.prefix(limit)) { item in
                    row(XiaTodayCommand.headline(item), route: .detail(item.id))
                }
            case .trips:
                let plans = XiaTodayCommand.upcoming(travel.plans, now: .now)
                header(XiaTodayCommand.tripSummary(count: plans.count), icon: "ticket")
                ForEach(plans.prefix(2)) { plan in
                    row(plan.tripSummary, route: .trip(plan.id))
                }
            case .existing, .created:
                if let item = today.items.first(where: { $0.id == reply.itemID }),
                   !item.inactive(at: .now), !item.cancelled, XiaTodayCommand.visible(item) {
                    header(item.isCompleted ? "已完成" : reply.message, icon: "checkmark.circle", edit: item.id)
                    row(XiaTodayCommand.headline(item), route: .detail(item.id))
                    if !item.isCompleted {
                        if item.dueAt == nil {
                            reminderNote("未设定时提醒")
                        } else if item.reminderStopped {
                            reminderNote("提醒已关闭")
                        } else if let error = XiaTodayLifecycle.shared.reminderError {
                            reminderNote(error, attention: true)
                        }
                    }
                } else {
                    header("这件待办暂不可用", icon: "checklist")
                }
            case .problem:
                header("未能处理", icon: "exclamationmark.circle")
                Text(reply.message).font(.subheadline).foregroundStyle(XiaStyle.secondary)
                    .padding(.horizontal, 4).padding(.vertical, 6)
                Button("修改原话", action: correct)
                    .font(.subheadline.weight(.medium))
                    .frame(minHeight: 44).padding(.horizontal, 4)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .xiaSurface(radius: 20)
        .tint(XiaStyle.accent)
        .sensoryFeedback(.selection, trigger: route?.id) { _, next in next != nil }
        .accessibilityIdentifier("chat.localToday")
        .sheet(item: $route) { route in
            switch route {
            case .detail(let id):
                XiaTodayDetail(itemID: id)
            case .edit(let id):
                if let item = today.items.first(where: { $0.id == id }),
                   !item.inactive(at: .now), !item.cancelled, XiaTodayCommand.visible(item) {
                    XiaTodayQuickAdd(editing: item)
                } else {
                    ContentUnavailableView("这件待办暂不可用", systemImage: "checklist")
                }
            case .matches(_, let focus):
                results(for: focus)
            case .trip(let id):
                NavigationStack {
                    XiaTravelPlanDetail(id: id)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("关闭") { self.route = nil }
                            }
                        }
                }
            }
        }
        .onChange(of: history.enabled) { _, _ in dismissLocal() }
        .onChange(of: history.listMode) { _, _ in dismissLocal() }
        .onChange(of: history.excluded) { _, _ in dismissLocal() }
        .onChange(of: history.included) { _, _ in dismissLocal() }
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: RunLoop.main)) { _ in
            if HistoryCapture.accessRevision != accessRevision { dismissLocal() }
        }
    }

    // The result card lives above the composer. Keep it short, then show exactly the
    // requested set rather than sending the owner to search all of Today again.
    private func results(for focus: XiaTodayCommand.Focus) -> some View {
        let visible = today.items.filter { XiaTodayCommand.visible($0) }
        let agenda = XiaTodayAgenda(items: visible, now: .now, visits: today.visits)
        let items = focus.items(agenda)
        return NavigationStack {
            List(items) { item in
                NavigationLink {
                    XiaTodayDetail(itemID: item.id, embedded: true)
                } label: {
                    Text(XiaTodayCommand.headline(item))
                        .foregroundStyle(XiaStyle.ink)
                        .frame(minHeight: 44, alignment: .leading)
                }
                .listRowBackground(XiaStyle.paper)
            }
            .scrollContentBackground(.hidden)
            .background(XiaStyle.canvas)
            .overlay {
                if items.isEmpty {
                    ContentUnavailableView { Label(focus.summary(agenda), systemImage: symbol(for: focus)) }
                }
            }
            .navigationTitle("本机查询")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { route = nil }
                }
            }
        }
    }

    private func symbol(for focus: XiaTodayCommand.Focus) -> String {
        switch focus {
        case .waiting, .checkBack: XiaStatusGlyph.Kind.waiting.symbol
        case .pickups: "shippingbox"
        case .priority: "list.number"
        case .commitments: "checklist"
        case .conflicts, .todayConflict, .tomorrowConflict: "calendar.badge.exclamationmark"
        }
    }

    private func reminderNote(_ text: String, attention: Bool = false) -> some View {
        Label(text, systemImage: attention ? "exclamationmark.circle" : "bell.slash")
            .font(.footnote)
            .foregroundStyle(attention ? XiaStyle.review : XiaStyle.secondary)
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 4).padding(.bottom, 4)
    }

    private func header(_ text: String, icon: String, edit: UUID? = nil,
                        showMatches: XiaTodayCommand.Focus? = nil) -> some View {
        let stacked = typeSize >= .xxLarge
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                             : AnyLayout(HStackLayout(spacing: 6))
        return layout {
            HStack(spacing: 10) {
                if icon == XiaStatusGlyph.Kind.waiting.symbol {
                    XiaStatusGlyph(.waiting)
                } else {
                    Image(systemName: icon)
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(XiaStyle.accent)
                        .frame(width: 36, height: 36)
                        .background(XiaStyle.mist, in: .rect(cornerRadius: 12))
                        .accessibilityHidden(true)
                }
                Text(text)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(XiaStyle.ink)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            HStack(spacing: 4) {
                if let edit {
                    Button("编辑") { route = .edit(edit) }
                        .frame(minWidth: 44, minHeight: 44)
                        .accessibilityIdentifier("chat.localToday.edit")
                } else if let showMatches {
                    Button("看全部") { route = .matches(UUID(), showMatches) }
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("chat.localToday.matches")
                } else if let openToday {
                    Button("看今天") { dismissLocal(); openToday() }
                        .frame(minHeight: 44)
                }
                if stacked { Spacer(minLength: 0) }
                Button(action: dismissLocal) {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.semibold)).foregroundStyle(XiaStyle.secondary)
                        .padding(7)
                        .background(XiaStyle.secondary.opacity(0.09), in: Circle())
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("收起本机结果")
            }
            .font(.subheadline.weight(.medium))
            .fixedSize(horizontal: !stacked, vertical: true)
        }
    }

    @ViewBuilder private func row(_ text: String, route: Route) -> some View {
        Rectangle().fill(XiaStyle.hairline).frame(height: 0.5).padding(.horizontal, 4)
        Button { self.route = route } label: {
            HStack(spacing: 8) {
                Text(text)
                    .font(.body)
                    .foregroundStyle(XiaStyle.ink)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 3)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(XiaStyle.secondary)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 9).padding(.horizontal, 4)
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("查看详情")
    }
}
