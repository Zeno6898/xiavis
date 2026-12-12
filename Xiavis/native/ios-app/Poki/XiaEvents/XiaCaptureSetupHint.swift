import SwiftUI

@MainActor
enum XiaCaptureStatus {
    static func connectionProblem(_ capture: HistoryCapture, availability: InstalledApps.Availability) -> String? {
        guard capture.enabled, capture.hasScreenSelection else { return nil }
        if capture.held == .locked || capture.held == .task { return nil }
        if capture.held == .notPaired { return "等待设备配对" }
        if capture.held == .noConnection { return "等待本地连接" }
        guard capture.nativeReadState == .waiting else { return nil }
        switch availability {
        case .notPaired: return "等待设备配对"
        case .pairingFailed: return "需要重新配对"
        case .offline: return "等待本地连接"
        case .ready, .checking: return nil
        }
    }

    static func text(_ capture: HistoryCapture) -> String {
        guard capture.hasScreenSelection else { return "还没选择读屏 App" }
        guard capture.enabled else { return "读屏已暂停" }
        if let held = capture.held {
            switch held {
            case .locked: return "解锁后继续读屏"
            case .task: return "智能体任务结束后继续读屏"
            case .noConnection: return "等待本地连接"
            case .notPaired: return "等待设备配对"
            default: return "读屏暂时中断，等待恢复"
            }
        }
        switch capture.nativeReadState {
        case .connected: return "读屏已连接"
        case .findingForeground: return "正在识别前台 App"
        case .waiting: return "正在等待读屏连接"
        }
    }
}

/// Onboarding lives beside Today's content and can be skipped permanently.
struct XiaCaptureSetupHint: View {
    @ObservedObject private var capture = HistoryCapture.shared
    @AppStorage("xiavis.capture.hint.dismissed") private var dismissed = false
    @State private var inventory = InstalledApps.shared
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var choosing = false
    @State private var showingConnection = false
    @State private var showingActivity = false
    @State private var showingSummary = false

    var body: some View {
        VStack(spacing: 0) {
            if !capture.hasScreenSelection {
                if !dismissed { introduction }
            } else if !capture.enabled {
                statusRow("读屏已暂停", action: "查看设置", symbol: "pause.circle") { choosing = true }
                    .accessibilityIdentifier("today.capturePaused")
            } else if let problem = XiaCaptureStatus.connectionProblem(capture, availability: inventory.availability) {
                statusRow(problem, action: "查看本地连接", symbol: "link") { showingConnection = true }
                    .accessibilityIdentifier("today.captureConnection")
            } else if !dismissed && capture.lastKept == nil {
                let chats = XiaInvitation.chatApps.contains { capture.keeps($0) }
                statusRow(XiaCaptureStatus.text(capture),
                          action: chats ? "查看聊天保存情况" : "查看本地摘要", symbol: "viewfinder") {
                    if chats { showingActivity = true } else { showingSummary = true }
                }
                if capture.nativeReadState == .connected && capture.held == nil {
                    Text("切到已选 App，打开要记录的具体页面。")
                        .font(.footnote).foregroundStyle(XiaStyle.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8)
                }
            }
        }
        .sheet(isPresented: $showingConnection) { XiaConnectionSheet() }
        .navigationDestination(isPresented: $showingActivity) { XiaSourceActivity() }
        .navigationDestination(isPresented: $showingSummary) { XiaLocalSummaryPage() }
        .navigationDestination(isPresented: $choosing) { XiaHistoryPermissionsPage().settingsPage() }
        .onChange(of: capture.lastKept, initial: true) { _, saved in
            if saved != nil && capture.hasScreenSelection { dismissed = true }
        }
    }

    private var introduction: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("自动整理待办和行程").font(.headline).foregroundStyle(XiaStyle.ink)
                Spacer(minLength: 4)
                Button { dismissed = true } label: {
                    Image(systemName: "xmark").font(.footnote.bold())
                        .foregroundStyle(XiaStyle.secondary).frame(width: 44, height: 44)
                }
                .accessibilityLabel("不再提示，可从感知选择 App")
            }
            Text("从已保存的页面中，在本机整理约定、待办和行程。")
                .font(.subheadline).foregroundStyle(XiaStyle.secondary)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6),
                                     count: typeSize.isAccessibilitySize ? 2 : 4), spacing: 12) {
                ForEach(XiaCaptureCatalog.starterRows) { row in
                    VStack(spacing: 6) {
                        XiaSourceArtwork(row: row, loadIfMissing: false)
                        Text(verbatim: row.title).font(.caption).multilineTextAlignment(.center)
                            .foregroundStyle(XiaStyle.ink).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(.vertical, 8)
            Button {
                guard !capture.hasScreenSelection else { return }
                capture.selectScreens(XiaCaptureCatalog.chats.map(\.id) + XiaCaptureCatalog.travelApps,
                                      allow: true, start: true)
            } label: {
                Text("开启这 4 个 App 的读屏").font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 32)
            }
            .buttonStyle(.borderedProminent).tint(XiaStyle.navy).foregroundStyle(.white)
            .accessibilityIdentifier("today.enableChatsAndTravel")
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) { setupActions }
                VStack(alignment: .leading, spacing: 4) { setupActions }
            }
            .frame(maxWidth: .infinity)
            Text("通知和外部智能体权限另行设置。")
                .font(.footnote).foregroundStyle(XiaStyle.secondary)
        }
        .tint(XiaStyle.accent)
        .padding(.horizontal, 17).padding(.top, 7).padding(.bottom, 16)
        .xiaSurface().padding(.top, 18)
    }

    private func statusRow(_ title: String, action: String, symbol: String, onTap: @escaping () -> Void) -> some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5))
                                                 : AnyLayout(HStackLayout(spacing: 10))
        return Button(action: onTap) {
            layout {
                Label(title, systemImage: symbol)
                    .font(.subheadline.weight(.medium)).foregroundStyle(XiaStyle.ink)
                if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                Text(action).font(.subheadline.weight(.medium)).foregroundStyle(XiaStyle.accent)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .padding(.horizontal, 15).padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).xiaSurface(radius: 16).padding(.top, 14)
    }

    @ViewBuilder private var setupActions: some View {
        Button("只开微信和 Zalo") {
            guard !capture.hasScreenSelection else { return }
            capture.selectScreens(XiaCaptureCatalog.chats.map(\.id), allow: true, start: true)
        }
        .frame(minHeight: 44)
        .accessibilityIdentifier("today.enableChats")
        Button("选择 App") { choosing = true }
            .frame(minHeight: 44)
            .accessibilityIdentifier("today.selectApps")
    }
}

// Use a local stack even when the picker is already inside a ticket sheet.
// Closing setup then returns to the exact picker and its search/selection.
struct XiaConnectionSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var path = NavigationPath()

    var body: some View {
        NavigationStack(path: $path) {
            SetupSettingsPage(path: $path)
                .settingsPage()
                .navigationDestination(for: SetupStep.self) { step in
                    SetupStepPage(step: step).settingsPage()
                }
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
                }
        }
    }
}
