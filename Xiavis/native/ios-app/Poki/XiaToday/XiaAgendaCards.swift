import SwiftUI

/// The status sits inside the detail link, never on the completion button.
@MainActor
struct XiaPendingLine: View {
    let kind: XiaStatusGlyph.Kind
    let title: String
    let detail: String
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: 12) {
            XiaStatusGlyph(kind)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).foregroundStyle(XiaStyle.ink).font(.body.weight(.medium))
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 3)
                if !detail.isEmpty {
                    Text(detail).font(.footnote).foregroundStyle(XiaStyle.secondary)
                        .monospacedDigit()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if kind == .review {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.medium)).foregroundStyle(XiaStyle.secondary)
                    .accessibilityHidden(true)
            }
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
        .contentShape(Rectangle())
    }
}

@MainActor
struct XiaNextCard: View {
    let item: XiaTodayItem
    let reason: String?
    let open: () -> Void
    let finish: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    private var timing: String {
        if let label = XiaTodayPresentation.timeLabel(dueAt: item.dueAt, day: item.scheduleDay, wording: item.scheduleText) {
            return label + (item.scheduleDateUnverified ? "（待核对）" : "")
        }
        if let place = item.invitationPlace, item.placeID != nil, reason == nil { return "到达\(place)时" }
        return reason ?? (item.placementDate == nil ? "未定时间" : "今天")
    }

    private var displayTitle: String {
        let title = XiaTodayPresentation.actionTitle(for: item)
        return XiaTodayPresentation.actionTitle(title, removing: timing) ?? title
    }

    private var caption: String {
        var parts: [String] = []
        if let reason, reason != timing { parts.append(reason) }
        if let place = item.invitationPlace, !timing.contains(place), !item.title.contains(place) {
            parts.append(place)
        }
        if parts.isEmpty, let follow = item.follow { parts.append(follow.status) }
        if let record = item.allEvidence.last?.record {
            parts.append(HistoryNames.app(record.app))
            parts.append(record.kind == "notification" ? "通知" : "页面")
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        HStack(alignment: .center, spacing: 4) {
            Button(action: open) {
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 7) {
                        Image(systemName: "scope").accessibilityHidden(true)
                        Text("接下来 · \(timing)").monospacedDigit()
                    }
                    .font(.footnote.weight(.medium)).foregroundStyle(Color.white.opacity(0.91))
                    Text(displayTitle)
                        .font(.title3.weight(.semibold))
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 3)
                    if !caption.isEmpty {
                        Text(caption).font(.footnote).foregroundStyle(Color.white.opacity(0.87))
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 74, alignment: .leading)
                .padding(.vertical, 18).padding(.leading, 19)
                .multilineTextAlignment(.leading)
                .contentShape(Rectangle())
            }
            .accessibilityLabel(XiaTodayCommand.headline(item))
            .accessibilityHint("查看待办详情")
            Button(action: finish) {
                Image(systemName: "checkmark")
                    .font(.body.weight(.medium))
                    .frame(width: 34, height: 34)
                    .background(.white.opacity(0.1), in: Circle())
                    .overlay { Circle().strokeBorder(.white.opacity(0.54), lineWidth: 1) }
                    .frame(width: 48, height: 48).contentShape(Rectangle())
            }
            .padding(.trailing, 10)
            .accessibilityLabel("完成 \(item.title)")
        }
        .foregroundStyle(.white)
        .buttonStyle(.plain)
        .background { XiaFocusSurface() }
    }
}

/// Equal hit targets and separators keep long translations and large text readable.
struct XiaReviewActions<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        let layout = typeSize >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
            : AnyLayout(HStackLayout(spacing: 16))
        layout { content }
            .font(.subheadline.weight(.medium))
            .buttonStyle(XiaReviewButtonStyle())
            .foregroundStyle(XiaStyle.accent)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .top) {
                Rectangle().fill(XiaStyle.hairline).frame(height: 0.7).padding(.horizontal, 16)
            }
    }
}

private struct XiaReviewButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(minWidth: 44, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.58 : 1)
    }
}

/// Both the local summary and the saved source use the same related item link.
struct XiaHistoryStatusLine: View {
    let title: String
    let kind: XiaStatusGlyph.Kind

    var body: some View {
        HStack(spacing: 12) {
            XiaStatusGlyph(kind)
            Text(title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(XiaStyle.ink)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}
