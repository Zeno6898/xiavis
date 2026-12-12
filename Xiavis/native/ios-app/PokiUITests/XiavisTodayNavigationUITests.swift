import XCTest

@MainActor
final class XiavisTodayNavigationUITests: XCTestCase {
    func testTodayFeaturesAndSettingsReturnToToday() {
        let app = XCUIApplication()
        app.launchArguments += ["-pokiScreen", "today", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()

        let today = app.staticTexts["today.title"]
        XCTAssertTrue(today.waitForExistence(timeout: 20))

        let direct = app.descendants(matching: .any).matching(identifier: "today.summaries").firstMatch
        XCTAssertTrue(direct.waitForExistence(timeout: 10))
        direct.tap()
        XCTAssertTrue(app.navigationBars["本地摘要"].waitForExistence(timeout: 10))
        let chat = app.segmentedControls.buttons["Zalo"]
        XCTAssertTrue(chat.waitForExistence(timeout: 5))
        chat.tap()
        XCTAssertTrue(chat.isSelected)
        back(in: app)
        XCTAssertTrue(today.waitForExistence(timeout: 10))

        open("senses", label: "感知", in: app)
        XCTAssertTrue(app.navigationBars["感知"].waitForExistence(timeout: 10))
        let select = app.descendants(matching: .any).matching(identifier: "senses.selectApps").firstMatch
        XCTAssertTrue(select.waitForExistence(timeout: 5))
        select.tap()
        XCTAssertTrue(app.navigationBars["选择 App"].waitForExistence(timeout: 10))
        for id in ["com.tencent.xin", "vn.com.vng.zingalo"] {
            let row = app.descendants(matching: .any).matching(identifier: "capture.app." + id).firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 5))
        }
        back(in: app)
        XCTAssertTrue(app.navigationBars["感知"].waitForExistence(timeout: 10))
        let summaries = app.descendants(matching: .any).matching(identifier: "senses.summaries").firstMatch
        XCTAssertTrue(summaries.waitForExistence(timeout: 10))
        summaries.tap()
        XCTAssertTrue(app.navigationBars["本地摘要"].waitForExistence(timeout: 10))
        back(in: app)
        XCTAssertTrue(app.navigationBars["感知"].waitForExistence(timeout: 10))
        back(in: app)
        XCTAssertTrue(today.waitForExistence(timeout: 10))

        open("memory", label: "记忆", in: app)
        XCTAssertTrue(app.navigationBars["Memory"].waitForExistence(timeout: 10))
        back(in: app)
        XCTAssertTrue(today.waitForExistence(timeout: 10))

        open("places", label: "地点", in: app)
        XCTAssertTrue(app.navigationBars["地点"].waitForExistence(timeout: 10))
        back(in: app)
        XCTAssertTrue(today.waitForExistence(timeout: 10))

        open("settings", label: "设置", in: app)
        let connection = app.descendants(matching: .any)["details.connection"]
        XCTAssertTrue(connection.waitForExistence(timeout: 10))
        connection.tap()
        XCTAssertTrue(app.navigationBars["本地连接"].waitForExistence(timeout: 10))
        back(in: app)
        let close = app.buttons["details.done"]
        XCTAssertTrue(close.waitForExistence(timeout: 10))
        close.tap()
        XCTAssertTrue(today.waitForExistence(timeout: 10))
    }

    private func open(_ id: String, label: String, in app: XCUIApplication) {
        let menu = app.buttons["today.more"]
        XCTAssertTrue(menu.waitForExistence(timeout: 10))
        menu.tap()
        let identified = app.buttons["today.open." + id]
        let row = identified.exists ? identified : app.buttons[label]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
    }

    private func back(in app: XCUIApplication) {
        let back = app.buttons["BackButton"]
        if back.exists && back.isHittable {
            back.tap()
        } else {
            app.navigationBars.buttons.firstMatch.tap()
        }
    }
}
