import SwiftUI

/// Only model selection is available here. The independent phone-control app
/// manages its own approvals. Keep the existing initializer for upstream callers.
struct ComposerTaskSettings: View {
    enum Kind: String, Identifiable {
        case model

        var id: Self { self }

        var title: LocalizedStringResource { "Model" }
    }

    struct ModelSelection: Equatable {
        let provider: ModelProvider
        let id: String

        static var simulatorPreview: Self? {
            #if DEBUG && targetEnvironment(simulator)
            if ProcessInfo.processInfo.arguments.contains("-pokiComposerModelPreview"),
               let first = ModelProvider.chatgpt.models.first {
                return Self(provider: .chatgpt, id: first.id)
            }
            #endif
            return nil
        }
    }

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var contentHeight: CGFloat?
    @State private var modelVersion = ModelKeys.saved
    let kind: Kind
    let approvalIconSize: CGFloat
    @Binding var previewSelection: ModelSelection?
    let openModelSetup: () -> Void

    var body: some View {
        NavigationStack {
            List {
                modelOptions
            }
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                ceil(geometry.contentSize.height + geometry.contentInsets.top)
            } action: { _, height in
                if height > 0 { contentHeight = height }
            }
            .environment(\.defaultMinListRowHeight, 44)
            .settingsPage()
            .navigationTitle(AppLocalization.text(kind.title))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                        .accessibilityIdentifier("composer.settings.close")
                }
            }
        }
        .presentationDetents([contentHeight.map { .height($0) } ?? .medium])
        .presentationDragIndicator(.visible)
        .onReceive(NotificationCenter.default.publisher(for: ModelKeys.changed)) { _ in
            modelVersion = ModelKeys.saved
        }
    }

    @ViewBuilder private var modelOptions: some View {
        let _ = modelVersion
        let storage = model.storage
        let providers = ModelProvider.allCases.filter {
            ModelAccounts.isSetUp($0, storage: storage) && ModelAccounts.canChat($0)
        }
        #if DEBUG && targetEnvironment(simulator)
        if previewSelection != nil {
            modelGroup(AppLocalization.text(LocalizedStringResource("ChatGPT Subscription")),
                       provider: .chatgpt, choices: ModelProvider.chatgpt.models)
            modelGroup("DeepSeek API", provider: .deepseek, choices: ModelProvider.deepseek.models)
        } else {
            configuredModels(providers, storage: storage)
        }
        #else
        configuredModels(providers, storage: storage)
        #endif
        Section {
            Button(action: openModelSetup) {
                Label("Add Model", systemImage: "plus")
                    .labelStyle(.titleAndIcon)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("composer.model.setup")
        } footer: {
            if providers.isEmpty, previewSelection == nil {
                Text("配置模型后可在线对话。本机查询和记待办无需账号。")
            }
        }
    }

    private func configuredModels(_ providers: [ModelProvider], storage: PokiStorage) -> some View {
        ForEach(providers) { provider in
            let choices = ModelCatalog.available(provider, storage: storage)
            if provider == .custom {
                ForEach(CustomProviders.all(in: storage)) { custom in
                    let entries = choices.compactMap { choice -> ChatModelChoice? in
                        guard let selection = CustomProviders.parse(choice.id), selection.provider == custom.id else { return nil }
                        return ChatModelChoice(id: choice.id, name: selection.model)
                    }
                    modelGroup(custom.displayName, provider: provider, choices: entries)
                }
            } else {
                modelGroup(provider.name, provider: provider, choices: choices)
            }
        }
    }

    @ViewBuilder private func modelGroup(_ title: String, provider: ModelProvider, choices: [ChatModelChoice]) -> some View {
        if !choices.isEmpty {
            let storage = model.storage
            let current = previewSelection ?? ModelSelection(
                provider: ModelKeys.selectedProvider(in: storage), id: ModelKeys.selectedModel(in: storage)
            )
            Section {
                ForEach(choices) { choice in
                    let selection = ModelSelection(provider: provider, id: choice.id)
                    let selected = selection == current
                    Button {
                        guard !selected else { return }
                        if previewSelection != nil {
                            previewSelection = selection
                        } else {
                            ModelKeys.choose(provider, model: choice.id, in: storage)
                        }
                        dismiss()
                    } label: {
                        HStack {
                            Text(verbatim: choice.name)
                            Spacer(minLength: 8)
                            selectionMark(selected)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityIdentifier("composer.model.\(provider.rawValue).\(choice.id)")
                }
            } header: {
                Text(verbatim: title)
            }
        }
    }

    private func selectionMark(_ selected: Bool) -> some View {
        Image(systemName: "checkmark")
            .font(.body.weight(.semibold))
            .foregroundStyle(Tint.blueText)
            .opacity(selected ? 1 : 0)
            .accessibilityHidden(true)
    }
}

extension ApprovalClassifier.Mode {
    @ViewBuilder func composerIcon(size: CGFloat) -> some View {
        switch self {
        case .reply:
            Image(systemName: "hand.raised")
                .font(.system(size: size, weight: .medium))
                .foregroundStyle(.secondary)
        case .confirm:
            Image(systemName: "checkmark.circle")
                .font(.system(size: size, weight: .medium))
                .foregroundStyle(.secondary)
        case .off:
            Image(systemName: "exclamationmark.shield")
                .font(.system(size: size, weight: .medium))
                .foregroundStyle(Tint.red)
        }
    }
}
