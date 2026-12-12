import Foundation

/// Only the picker is filtered. The installed-app inventory is also used for opening apps.
@MainActor
struct XiaCaptureCatalog {
    struct Row: Identifiable, Equatable {
        let app: InstalledApps.App
        let title: String
        let group: Group
        var id: String { app.id.lowercased() }
        enum Group { case chat, downloaded, system, other }

        func matches(_ input: String) -> Bool {
            let query = input.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !query.isEmpty else { return true }
            var terms = [title, id, app.name ?? "", app.bundleName ?? ""]
            terms += KnownApps.byID[id]?.names ?? []
            if id == "com.tencent.xin" { terms += ["WeChat", "微信", "weixin"] }
            return terms.contains { $0.localizedCaseInsensitiveContains(query) }
        }
    }

    static let chats = [
        InstalledApps.App(id: "com.tencent.xin", name: "微信", bundleName: "WeChat"),
        InstalledApps.App(id: "vn.com.vng.zingalo", name: "Zalo", bundleName: "Zalo")
    ]

    // A named opt-in shortcut, not an assertion that either app is installed.
    static let travelApps = ["cn.12306.rails12306", "ctrip.com"]

    let rows: [Row]

    init(apps: [InstalledApps.App], saved: Set<String>) {
        var known = Set<String>()
        var results: [Row] = []
        for app in Self.chats {
            known.insert(app.id)
            results.append(Row(app: app, title: app.name ?? app.id, group: .chat))
        }
        var downloaded: [Row] = []
        var system: [Row] = []
        var other: [Row] = []
        var deferred: [String: InstalledApps.App] = [:]
        for app in apps {
            let id = app.id.lowercased()
            guard !known.contains(id), Self.selectable(id) else { continue }
            let type = app.type?.lowercased()
            let name = Self.name(for: app)
            if id.hasPrefix("com.apple.") {
                // Only recognizable Apple apps belong in the optional system section.
                guard let display = KnownApps.byID[id]?.simplified else { continue }
                system.append(Row(app: app, title: display, group: .system))
            } else if type == "user", let name, !Self.isComponent(id) {
                downloaded.append(Row(app: app, title: name, group: .downloaded))
            } else {
                if type == nil || type == "user" { deferred[id] = app }
                continue
            }
            known.insert(id)
        }
        // An old cache or missing app must never make an existing permission impossible to revoke.
        for key in saved.union(deferred.keys).sorted() {
            let id = key.lowercased()
            guard XiaHistoryPolicy.valid(id), known.insert(id).inserted else { continue }
            let app = deferred[id] ?? InstalledApps.App(id: key, name: nil, bundleName: nil)
            other.append(Row(app: app, title: Self.name(for: app) ?? id, group: .other))
        }
        func byName(_ a: Row, _ b: Row) -> Bool {
            let order = a.title.localizedStandardCompare(b.title)
            return order == .orderedSame ? a.id < b.id : order == .orderedAscending
        }
        rows = results + downloaded.sorted(by: byName) + system.sorted(by: byName) + other.sorted(by: byName)
    }

    private static func name(for app: InstalledApps.App) -> String? {
        for raw in [app.name, app.bundleName, KnownApps.byID[app.id.lowercased()]?.simplified] {
            guard let title = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !title.isEmpty, !XiaHistoryPolicy.valid(title), !title.hasPrefix("$(") else { continue }
            return title
        }
        return nil
    }

    private static func isComponent(_ id: String) -> Bool {
        ["widget", "extension", ".appex", ".service", ".helper", ".daemon", ".intent", ".intents", ".watchkitapp"]
            .contains { id.hasSuffix($0) }
    }

    static func selectable(_ id: String) -> Bool {
        XiaHistoryPolicy.valid(id) && !HistoryCapture.isPoki(id) &&
            !HistoryCapture.isNoise(id) && !HistoryCapture.isWeb(id)
    }

    /// Preserve original case and unrelated selections, even if this inventory is incomplete.
    static func updated(_ current: [String], mode: HistoryCapture.ListMode, ids: [String], allow: Bool) -> [String] {
        let candidates = ids.filter { allow ? selectable($0) : XiaHistoryPolicy.valid($0) }
        var set = Set(current.map { $0.lowercased() })
        if (mode == .include) == allow {
            return current + candidates.filter { set.insert($0.lowercased()).inserted }
        }
        let removed = Set(candidates.map { $0.lowercased() })
        return current.filter { !removed.contains($0.lowercased()) }
    }
}

extension HistoryCapture {
    var savedScreenIDs: Set<String> {
        guard listMode == .include else { return [] }
        return Set(included.map { $0.lowercased() })
    }

    var selectedScreenIDs: Set<String> {
        savedScreenIDs.filter { XiaCaptureCatalog.selectable($0) }
    }

    var hasScreenSelection: Bool { listMode == .exclude || !selectedScreenIDs.isEmpty }

    func selectScreens(_ ids: [String], allow: Bool, start: Bool = false) {
        switch listMode {
        case .include:
            let next = XiaCaptureCatalog.updated(included, mode: .include, ids: ids, allow: allow)
            if next != included { included = next }
        case .exclude:
            let next = XiaCaptureCatalog.updated(excluded, mode: .exclude, ids: ids, allow: allow)
            if next != excluded { excluded = next }
        }
        if !hasScreenSelection { enabled = false }
        else if start { enabled = true }
        XiaInvitationRefresh.shared.schedule()
        XiaTripRefresh.shared.schedule()
        XiaFollowRefresh.shared.schedule()
    }

    func setScreenReading(_ value: Bool) {
        enabled = value && hasScreenSelection
        XiaInvitationRefresh.shared.schedule()
        XiaTripRefresh.shared.schedule()
        XiaFollowRefresh.shared.schedule()
    }
}
