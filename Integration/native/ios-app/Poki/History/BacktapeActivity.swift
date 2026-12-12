import SwiftUI

@MainActor
enum BacktapeActivity {
    /// Kept evidence of one span, oldest first.
    static func whole(from start: Date, to end: Date) async -> [HistoryEntry] {
        guard HistoryLock.shared.unlocked else { return [] }
        return await HistoryStore.shared.entries(from: start, to: end)
    }

    /// Who worked: Poki for its own chat, or the outside agent by its name.
    static func name(_ by: String) -> String { by.isEmpty ? "Poki" : by }
}

extension HistorySpan {
    /// Who worked on the iPhone in it besides the owner: "" for Poki, or an agent's name.
    var workers: [String] {
        var seen: [String] = []
        for entry in entries { if let by = entry.by, !seen.contains(by) { seen.append(by) } }
        return seen
    }

    /// Whether any of it is the owner's own use, read off the screen.
    var owned: Bool { entries.contains { $0.by == nil } }
}

/// A span in plain words, for where no model wrote a note: who worked in which apps.
@MainActor
enum BacktapeWords {
    static func list(_ items: [String]) -> String {
        let formatter = ListFormatter()
        formatter.locale = AppLocalization.locale
        return formatter.string(from: items) ?? items.joined(separator: " ")
    }

    private static func apps(_ entries: [HistoryEntry]) -> [String] {
        var counts: [String: Int] = [:]
        for entry in entries where !entry.app.isEmpty { counts[entry.app, default: 0] += 1 }
        var names: [String] = []
        for app in counts.sorted(by: { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }).map(\.key) {
            let name = BacktapeApps.name(app)
            if !names.contains(name) { names.append(name) }
            if names.count == 3 { break }
        }
        return names
    }

    static func plain(_ span: HistorySpan) -> String {
        let pages = apps(span.entries.filter { $0.source == "screen" })
        let notifications = apps(span.entries.filter { $0.source == "notification" })
        var parts = pages.isEmpty ? [] : ["页面 · \(list(pages))"]
        if !notifications.isEmpty { parts.append("通知 · \(list(notifications))") }
        return parts.joined(separator: "\n")
    }
}

/// The mark of a time Poki or an agent worked: its face, round where the apps' icons are square.
struct BacktapeWorkerBadge: View {
    var by: String
    var size: CGFloat

    var body: some View {
        Group {
            if by.isEmpty {
                PokiAvatar(size: size)
            } else {
                CallerBadge(name: by, size: size)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityLabel(Text(verbatim: BacktapeActivity.name(by)))
    }
}

/// A summary that may still change: grey, breathing slowly.
struct BacktapePending: ViewModifier {
    var on: Bool
    @State private var low = false
    @Environment(\.accessibilityReduceMotion) private var still

    func body(content: Content) -> some View {
        content
            .opacity(on && low ? 0.5 : 1)
            .onAppear { start() }
            .onChange(of: on) { _, _ in start() }
    }

    private func start() {
        guard on, !still, !low else { return }
        withAnimation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true)) { low = true }
    }
}

// MARK: An opened block of 10 minutes

/// What an opened row shows under its line: the whole summary, the 10 minutes as one strip, and the
/// stretches in order, each with its app, what was on screen and how long it lasted. Times are said
/// once, at the ends of the strip (the owner, 2026-11-16: not a list of times).
struct BacktapeDetail: View {
    var tile: BacktapeTile
    var note: BacktapeNote?
    var pending: Bool

    struct Part: Identifiable {
        let id: Int
        let app: String
        let by: String?
        let source: String
        let start: Date
        var end: Date
        var titles: [String]
        var more = 0
    }

    /// Reads that follow one another in the same app, by the same hand, as one stretch.
    static func parts(_ tile: BacktapeTile) -> [Part] {
        var parts: [Part] = []
        for entry in tile.span.entries.reversed() {
            let title = XiaHistoryFacts.extract([entry.title, entry.text]).topics.joined(separator: "、")
            if let last = parts.last, entry.source == "screen", last.source == entry.source,
               last.by == entry.by, last.app.caseInsensitiveCompare(entry.app) == .orderedSame {
                let index = parts.count - 1
                parts[index].end = entry.at
                if !title.isEmpty, !parts[index].titles.contains(title) {
                    if parts[index].titles.count < 3 { parts[index].titles.append(title) } else { parts[index].more += 1 }
                }
            } else {
                if let last = parts.last, last.source == "screen" { parts[parts.count - 1].end = entry.at }
                parts.append(Part(id: parts.count, app: entry.app, by: entry.by, source: entry.source,
                                  start: entry.at, end: entry.at, titles: title.isEmpty ? [] : [title]))
            }
        }
        // The last stretch runs a few seconds past its last read, never past the block or now.
        if parts.last?.source == "screen" {
            let index = parts.count - 1
            parts[index].end = min(tile.end, Date(), parts[index].end.addingTimeInterval(8))
        }
        return parts
    }

    private func length(_ part: Part) -> String {
        if part.source == "notification" { return part.start.formatted(date: .omitted, time: .shortened) }
        let seconds = max(1, Int(part.end.timeIntervalSince(part.start).rounded()))
        return Duration.seconds(seconds).formatted(.units(allowed: [.minutes, .seconds], width: .narrow))
    }

    private func name(_ part: Part) -> String {
        if part.source == "notification" { return "\(BacktapeApps.name(part.app)) · 通知" }
        guard let by = part.by else { return BacktapeApps.name(part.app) }
        let who = BacktapeActivity.name(by)
        return part.app.isEmpty ? who : String(format: AppLocalization.text("%1$@ in %2$@"), who, BacktapeApps.name(part.app))
    }

    var body: some View {
        let parts = Self.parts(tile)
        let style = Date.FormatStyle().hour().minute().locale(AppLocalization.locale)
        VStack(alignment: .leading, spacing: 12) {
            if let note, !note.body.isEmpty {
                Text(verbatim: note.body.prefix(1).uppercased() + note.body.dropFirst())
                    .font(.allo(.footnote))
                    .foregroundStyle(pending ? Color.secondary : Color.primary)
                    .modifier(BacktapePending(on: pending))
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(spacing: 4) {
                GeometryReader { geometry in
                    let total = max(1, tile.end.timeIntervalSince(tile.start))
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.primary.opacity(0.07))
                        ForEach(parts) { part in
                            let x = part.start.timeIntervalSince(tile.start) / total * geometry.size.width
                            let width = max(3, part.end.timeIntervalSince(part.start) / total * geometry.size.width)
                            // Poki's time is the one colour on the strip.
                            Capsule()
                                .fill(part.by == nil ? Color.primary.opacity(0.34) : Color.accentColor)
                                .frame(width: min(width, max(3, geometry.size.width - x)))
                                .offset(x: x)
                        }
                    }
                }
                .frame(height: 6)
                HStack {
                    Text(verbatim: tile.start.formatted(style))
                    Spacer()
                    Text(verbatim: tile.end.formatted(style))
                }
                .font(.allo(.caption2))
                .monospacedDigit()
                .foregroundStyle(.secondary)
            }
            .accessibilityHidden(true)
            ForEach(parts) { part in
                HStack(alignment: .top, spacing: 10) {
                    Group {
                        if part.app.isEmpty, let by = part.by {
                            BacktapeWorkerBadge(by: by, size: 28)
                        } else {
                            BacktapeAppIcon(app: part.app, size: 28, order: part.id)
                                .overlay(alignment: .bottomTrailing) {
                                    if let by = part.by { BacktapeWorkerBadge(by: by, size: 15).offset(x: 4, y: 4) }
                                }
                        }
                    }
                    .frame(width: 30)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: name(part)).font(.allo(.subheadline, .semibold)).lineLimit(1)
                        ForEach(part.titles, id: \.self) { title in
                            Text(verbatim: title).font(.allo(.footnote)).foregroundStyle(.secondary).lineLimit(1)
                        }
                        if part.more > 0 {
                            Text("\(part.more) more").font(.allo(.footnote)).foregroundStyle(.tertiary)
                        }
                    }
                    Spacer(minLength: 6)
                    Text(verbatim: length(part)).font(.allo(.caption)).monospacedDigit().foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 2)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
