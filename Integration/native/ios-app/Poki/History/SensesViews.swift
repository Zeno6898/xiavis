import SwiftUI
import PokiCore

/// Screen History Settings: what the collected history is used for (SensesUse).
struct SensesUseSection: View {
    @ObservedObject private var use = SensesUse.shared
    @State private var confirmForget = false

    var body: some View {
        Section {
            Toggle("学习使用习惯", isOn: Binding(get: { use.learnHabits }, set: { enabled in
                if enabled { use.learnHabits = true } else { confirmForget = true }
            }))
            .confirmationDialog("关闭学习并清除已学习的习惯和兴趣？", isPresented: $confirmForget, titleVisibility: .visible) {
                Button("关闭并清除", role: .destructive) { use.learnHabits = false }
                Button("取消", role: .cancel) {}
            } message: {
                Text("不会删除你自己保存的笔记和待办。")
            }
            Toggle("显示日常建议", isOn: $use.suggests)
            Toggle("允许聊天助手询问个人记录", isOn: $use.agentAsks)
            Picker("习惯分析模型", selection: $use.insightModel) {
                // The local model's own name, as Settings › Models names it: Apple Intelligence or the
                // downloaded model (BacktapeWriter runs on SensesLocalModel). "On This iPhone" only when
                // there is none yet.
                Text(verbatim: SensesLocalModel.current?.name ?? AppLocalization.text(LocalizedStringResource("On This iPhone")))
                    .tag(SensesInsightModel.onDevice)
                Text("Chat Model").tag(SensesInsightModel.chat)
            }
        } header: {
            Group {
                SettingsHeader("习惯与建议")
            }
            .settingsHeader()
        } footer: {
            Group {
                Text(use.insightModel == .onDevice
                    ? "在本机分析使用习惯。打开助手询问后，聊天模型可能收到经本机检查的回答。外部智能体的权限在「选择 App」里单独管理。"
                    : "聊天模型会用摘要和页面标题分析使用习惯。外部智能体的权限在「选择 App」里单独管理。")
            }
            .settingsFooter()
        }
    }
}

/// The Memory page's provisional memories from Screen History, apart from notes. Forget, or save one
/// as a note in the owner's own name.
struct SensesMemorySection: View {
    /// Told after one is saved as a note, so the page's notes list shows it.
    var saved: () -> Void = {}
    @ObservedObject private var use = SensesUse.shared
    @ObservedObject private var capture = HistoryCapture.shared
    @ObservedObject private var lock = HistoryLock.shared
    @ObservedObject private var memories = SensesMemories.shared

    var body: some View {
        if use.learning {
            Section {
                if lock.canViewOnDevice {
                    SensesMemoryRows(saved: saved)
                }
            } header: {
                Group {
                    SettingsHeader("Learned from Screen History")
                }
                .settingsHeader()
            } footer: {
                Group {
                    Text("Inferred on this iPhone from your Screen History. They are not notes. They are not exported or backed up, and agents get them only through a check on this iPhone. Swipe to forget one or save it as a note.")
                }
                .settingsFooter()
            }
            .task { await memories.refresh(force: true) }
        }
    }
}

private struct SensesMemoryRows: View {
    var saved: () -> Void
    @ObservedObject private var memories = SensesMemories.shared

    var body: some View {
        let all = memories.memories
        if all.isEmpty {
            Text("Nothing Learned Yet").foregroundStyle(.secondary)
        }
        ForEach(all) { memory in
            HStack(spacing: 12) {
                if let app = memory.app {
                    AppIconView(app: app, size: 28)
                } else {
                    Image(systemName: "sparkles").frame(width: 28, height: 28).foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: memory.text)
                    if !memory.detail.isEmpty {
                        Text(verbatim: memory.detail).font(.allo(.footnote)).foregroundStyle(.secondary)
                    }
                }
            }
            .swipeActions {
                Button("Forget", role: .destructive) { memories.forget(memory.id) }
                Button("Save as Note") { memories.saveAsNote(memory); saved() }
            }
            .accessibilityIdentifier("memory.senses.\(memory.id)")
        }
    }
}
