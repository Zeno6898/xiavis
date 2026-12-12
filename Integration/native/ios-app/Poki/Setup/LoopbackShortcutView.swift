import SwiftUI

/// The Poki Loopback Shortcut where the loopback is set up in Settings and in Screen History's settings:
/// the way to the step by step page, Run, and when it last ran.
struct CellularShortcutSection: View {
    @ObservedObject private var reconnect = LoopbackShortcut.shared
    @Environment(\.openURL) private var openURL

    var body: some View {
        Section {
            NavigationLink {
                LoopbackShortcutPage().settingsPage()
            } label: {
                SettingsRow(title: "查看重连步骤", symbol: "list.number")
            }
            .accessibilityIdentifier("cellularShortcut.guide")
            if reconnect.canRun {
                // It asks Poki first and changes nothing while the connection is fine, so it can
                // be run whenever the loopback is off (the owner, 2026-11-20).
                Button {
                    openURL(LoopbackShortcut.run)
                } label: {
                    SettingsRow(title: "尝试重连", symbol: "play", accessory: .leaves)
                }
                .accessibilityIdentifier("cellularShortcut.run")
            }
            LoopbackShortcutLastRun()
        } header: {
            Group {
                SettingsHeader("断线恢复（可选）")
            }
            .settingsHeader()
        } footer: {
            Group {
                Text("读屏正常时可以跳过。若经常断线，可手动创建重连快捷指令。")
            }
            .settingsFooter()
        }
    }
}

/// When the shortcut last asked Poki, one row.
struct LoopbackShortcutLastRun: View {
    @ObservedObject private var reconnect = LoopbackShortcut.shared

    private var lastRun: String {
        guard let at = reconnect.lastAt else { return "暂无记录" }
        if !reconnect.lastWorked { return "未成功" }
        return at.formatted(.relative(presentation: .named))
    }

    var body: some View {
        SettingsRow(title: "上次重连", symbol: "clock", value: lastRun, warns: reconnect.lastAt != nil && !reconnect.lastWorked)
            .accessibilityIdentifier("cellularShortcut.lastRun")
    }
}

/// Setting up the Poki Loopback Shortcut, one small step at a time with the button for it right there
/// (the owner, Nov 21 2026: "step by step, simple and easy"). Sections of a Form: the start flow's page
/// puts its hero on top, Settings' page its title.
struct LoopbackShortcutSteps: View {
    @Environment(AppModel.self) private var model
    @ObservedObject private var reconnect = LoopbackShortcut.shared
    @Environment(\.openURL) private var openURL

    /// The proxy chosen on the loopback page, when one is needed.
    private var appName: String? { LoopbackChoice.chosen(model.setup.proxyApp)?.name }

    var body: some View {
        Section {
            GuideLine(number: 1, text: "打开快捷指令，新建「\(LoopbackShortcut.shortcutName)」。")
            if let appName {
                GuideLine(number: 2, text: "如果快捷指令需要先启动代理 VPN，选择 \(appName)。")
            }
            GuideLine(number: appName == nil ? 2 : 3, text: "添加「重新连接 xiavis」动作并保存。")
            Button("打开快捷指令", systemImage: "square.2.layers.3d") { openURL(reconnect.take()) }
                .accessibilityIdentifier("cellularShortcut.get")
        } header: {
            Group {
                Text("1. 创建重连快捷指令（可选）")
            }
            .settingsHeader()
        }

        Section {
            if reconnect.canRun {
                Button("试运行快捷指令", systemImage: "play") { openURL(LoopbackShortcut.run) }
                    .accessibilityIdentifier("cellularShortcut.runOnce")
            }
            LoopbackShortcutLastRun()
        } header: {
            Group {
                Text("2. 保存后试运行")
            }
            .settingsHeader()
        } footer: {
            Group {
                if reconnect.isSetUp {
                    Text("上次重连成功。当前读屏状态请看「本地连接」。")
                } else if reconnect.lastAt != nil {
                    Text("上次未能重连。请检查代理和回环设置后再试。")
                } else {
                    Text("打开「快捷指令」不会自动创建指令。保存后运行一次，再回来查看结果。")
                }
            }
            .settingsFooter()
        }

        Section {
            NavigationLink {
                HistoryShortcutGuide().settingsPage().outsideStartFlow().onAppear { reconnect.asked = true }
            } label: {
                Text("离开 Wi-Fi 时重连（可选）")
            }
            .accessibilityIdentifier("cellularShortcut.byHand")
        } footer: {
            Group {
                Text("仅在离开 Wi-Fi 时经常中断才需要设置。请在手机上验证蜂窝网络和锁屏后的效果。")
            }
            .settingsFooter()
        }
    }
}

/// Settings' page for the shortcut: the same steps as the start flow.
struct LoopbackShortcutPage: View {
    var body: some View {
        Form {
            Section {
                Text("回环和读屏稳定时可以跳过这一页。快捷指令只用于断线重试，不会替你安装或配置代理。")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            LoopbackShortcutSteps()
        }
        .navigationTitle("断线恢复")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// A numbered line of a walk-through: the number in a circle, then one short thing to do.
struct GuideLine: View {
    var number: Int
    var text: LocalizedStringKey
    var body: some View {
        Label { Text(text) } icon: { Image(systemName: "\(number).circle") }
            .font(.allo(.subheadline))
    }
}

/// Optional trigger for the shortcut the owner created earlier.
struct HistoryShortcutGuide: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        List {
            Section {
                GuideLine(number: 1, text: "打开「快捷指令」，点「自动化」。")
                GuideLine(number: 2, text: "点加号，选择 Wi-Fi。")
                GuideLine(number: 3, text: "选择「任何网络」，触发条件选离开 Wi-Fi。")
                GuideLine(number: 4, text: "选择「立即运行」，点「下一步」。")
                GuideLine(number: 5, text: "选择「\(LoopbackShortcut.shortcutName)」，然后点完成。")
                Button("打开快捷指令", systemImage: "arrow.up.forward.app") {
                    if let url = URL(string: "shortcuts://") { openURL(url) }
                }
                .accessibilityIdentifier("cellularShortcut.openShortcuts")
            } footer: {
                Group {
                    Text("不同系统版本的选项名称可能略有不同。")
                }
                .settingsFooter()
            }
        }
        .navigationTitle("离开 Wi-Fi 时重连")
        .navigationBarTitleDisplayMode(.inline)
    }
}
