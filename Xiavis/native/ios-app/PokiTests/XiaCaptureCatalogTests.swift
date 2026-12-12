import XCTest
@testable import Poki

@MainActor
final class XiaCaptureCatalogTests: XCTestCase {
    private func app(_ id: String, _ name: String?, type: String? = "User") -> InstalledApps.App {
        InstalledApps.App(id: id, name: name, bundleName: nil, type: type)
    }

    func testChatsRemainVisibleAndUniqueEvenWithoutInventory() {
        let empty = XiaCaptureCatalog(apps: [], saved: [])
        XCTAssertEqual(Set(empty.rows.map(\.id)), XiaInvitation.chatApps)
        let mixed = XiaCaptureCatalog(apps: [app("COM.TENCENT.XIN", "WeChat"), app("VN.COM.VNG.ZINGALO", nil)],
                                      saved: ["com.tencent.xin"])
        XCTAssertEqual(mixed.rows.map(\.title), ["微信", "Zalo"])
        XCTAssertEqual(mixed.rows.filter { $0.matches("  Weixin ") }.map(\.title), ["微信"])
        XCTAssertEqual(mixed.rows.filter { $0.matches("zaLo") }.map(\.title), ["Zalo"])
    }

    func testDefaultOnlyShowsNamedUserAppsAndNeverListsProcesses() {
        let apps = [
            app("com.apple.springboard", "Home"), app("com.apple.CoreAuthUI", "Auth", type: "System"),
            app("com.apple.UnknownTool", "Helper"), app("com.apple.WebKit.Test", "Web"),
            app("com.apple.mobilenotes", "Notes", type: "System"),
            app("org.vendor.hidden", "SystemTool", type: "System"), app("org.vendor.old", "旧缓存", type: nil),
            app("org.vendor.tool", "Tool"), app("ORG.VENDOR.TOOL", "Tool"),
            app("org.vendor.tool.widget", "Widget"), app("org.vendor.blank", "  "),
            app("org.vendor.id", "org.vendor.id"), app("not an id", "Bad")
        ]
        let catalog = XiaCaptureCatalog(apps: apps, saved: [])
        XCTAssertEqual(catalog.rows.filter { $0.group == .downloaded }.map(\.title), ["Tool"])
        XCTAssertEqual(catalog.rows.filter { $0.group == .system }.map(\.title), ["备忘录"])
        XCTAssertEqual(Set(catalog.rows.filter { $0.group == .other }.map(\.id)),
                       ["org.vendor.old", "org.vendor.tool.widget", "org.vendor.blank", "org.vendor.id"])
        XCTAssertEqual(catalog.rows.count, 8)
    }

    func testMissingSavedPermissionsSurviveFailedRefreshAndCanBeRevoked() {
        let ids = ["com.apple.CoreAuthUI", "org.example.notincache"]
        let catalog = XiaCaptureCatalog(apps: [], saved: Set(ids))
        XCTAssertEqual(Set(catalog.rows.filter { $0.group == .other }.map(\.id)), Set(ids.map { $0.lowercased() }))
        XCTAssertEqual(XiaCaptureCatalog.updated([], mode: .include, ids: ids, allow: true), [ids[1]])
        XCTAssertTrue(XiaCaptureCatalog.updated(ids, mode: .include, ids: ids, allow: false).isEmpty)
    }

    func testBatchNeverAltersUnrelatedPicksOrDuplicatesDifferentCasing() {
        let prior = ["com.tencent.Xin", "org.test.retained"]
        let ids = ["COM.TENCENT.XIN", "vn.com.vng.zingalo", "vn.com.vng.Zingalo", "com.apple.springboard"]
        let joined = XiaCaptureCatalog.updated(prior, mode: .include, ids: ids, allow: true)
        XCTAssertEqual(joined, prior + ["vn.com.vng.zingalo"])
        XCTAssertEqual(XiaCaptureCatalog.updated(joined, mode: .include, ids: ids, allow: false), ["org.test.retained"])
        XCTAssertEqual(XiaCaptureCatalog.updated(prior, mode: .exclude, ids: ids, allow: true), ["org.test.retained"])
        XCTAssertEqual(XiaCaptureCatalog.updated(prior, mode: .exclude, ids: ids, allow: false), joined)
    }

    func testBatchExcludesRecognizedSensitiveAppsAndUnidentifiedSources() {
        let apps = [app("org.demo.bank", "MyBank"), app("org.demo.a", "密码管家"),
                    app("org.demo.b", "银行卡"), app("org.demo.c", "地图"), app("org.demo.d", nil)]
        let catalog = XiaCaptureCatalog(apps: apps, saved: [])
        XCTAssertEqual(catalog.rows.filter { $0.canSelectTogether }.map(\.title), ["地图"])
    }
}
