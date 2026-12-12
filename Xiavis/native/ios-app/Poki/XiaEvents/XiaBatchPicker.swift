import SwiftUI

/// Only named, unselected user apps are passed in. Changes remain local until Add.
struct XiaBatchPicker: View {
    let rows: [XiaCaptureCatalog.Row]
    let add: ([String]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var picked: Set<String> = []
    @State private var query = ""
    @State private var review = false

    var body: some View {
        let chosen = rows.filter { picked.contains($0.id) }
        let visible = rows.filter { $0.matches(query) }
        let group = Set(visible.filter { $0.canSelectTogether }.map(\.id))
        NavigationStack {
            List {
                if !group.isEmpty {
                    Section {
                        Button(group.isSubset(of: picked) ? "取消本页批选" : "选中本页可批选的 \(group.count) 个") {
                            if group.isSubset(of: picked) { picked.subtract(group) } else { picked.formUnion(group) }
                        }
                    } footer: {
                        Text("已识别的支付、银行和密码类 App 需单选。添加前可以再次核对名单。")
                    }
                }
                ForEach(visible) { row in
                    Button {
                        if !picked.insert(row.id).inserted { picked.remove(row.id) }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: picked.contains(row.id) ? "checkmark.circle.fill" : "circle")
                                .font(.title3)
                                .foregroundStyle(picked.contains(row.id) ? XiaStyle.accent : XiaStyle.secondary)
                                .accessibilityHidden(true)
                            XiaSourceArtwork(row: row)
                            Text(verbatim: row.title).foregroundStyle(XiaStyle.ink)
                                .fixedSize(horizontal: false, vertical: true)
                            if !row.canSelectTogether {
                                Spacer()
                                Text("单选").font(.caption.weight(.medium)).foregroundStyle(XiaStyle.secondary)
                                    .fixedSize(horizontal: true, vertical: false)
                            }
                        }
                        .frame(minHeight: 44)
                    }
                    .listRowBackground(XiaStyle.paper)
                    .listRowSeparatorTint(XiaStyle.hairline)
                    .accessibilityValue(picked.contains(row.id) ? "已选" : "未选")
                }
                if visible.isEmpty { Text("没有匹配的 App").foregroundStyle(.secondary) }
            }
            .xiaInsetSettingsList()
            .navigationTitle("批量添加")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: "搜索 App 名称")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("核对 \(chosen.count) 项") { review = true }.disabled(chosen.isEmpty)
                }
            }
            .navigationDestination(isPresented: $review) {
                List {
                    Section {
                        ForEach(chosen) { row in
                            HStack(spacing: 12) {
                                XiaSourceArtwork(row: row, loadIfMissing: false)
                                Text(verbatim: row.title)
                                    .foregroundStyle(XiaStyle.ink)
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer()
                                Button("移除") { picked.remove(row.id) }
                                    .buttonStyle(.borderless)
                                    .font(.subheadline)
                                    .frame(minHeight: 44)
                            }
                            .listRowBackground(XiaStyle.paper)
                            .listRowSeparatorTint(XiaStyle.hairline)
                        }
                    } footer: { Text("仅加入读屏名单。总开关和分享权限保持原样。") }
                }
                .xiaInsetSettingsList()
                .navigationTitle("核对名单")
                .navigationBarTitleDisplayMode(.inline)
                .safeAreaInset(edge: .bottom) {
                    Button("添加 \(chosen.count) 个 App") {
                        add(chosen.map(\.app.id))
                        dismiss()
                    }
                    .disabled(chosen.isEmpty)
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .tint(XiaStyle.navy)
                    .foregroundStyle(.white)
                    .font(.body.weight(.semibold)).monospacedDigit()
                    .controlSize(.large).padding()
                }
            }
        }
    }
}

extension XiaCaptureCatalog.Row {
    @MainActor var canSelectTogether: Bool {
        guard group == .downloaded, !HistoryCapture.suggested.contains(where: { $0.lowercased() == id }) else { return false }
        let text = (title + " " + id).lowercased()
        return !["bank", "wallet", "pay", "passw", "keychain", "authenticator", "bitwarden", "银行", "支付",
                 "钱包", "密码", "金融", "证券", "信用卡", "验证器", "ngân hàng", "ví điện tử"].contains { text.contains($0) }
    }
}
