import XCTest

@MainActor
final class XiaTodayDetailsUITests: XCTestCase {
    func testTonightTaskOpensAndCanMoveToTomorrow() {
        let app = XCUIApplication()
        app.launchArguments += ["-pokiScreen", "today", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()

        let add = app.buttons["today.add"]
        XCTAssertTrue(add.waitForExistence(timeout: 20))
        add.tap()

        let title = "Dinner " + String(UUID().uuidString.prefix(8))
        let input = element("today.quick-add.title", in: app)
        XCTAssertTrue(input.waitForExistence(timeout: 10))
        input.tap()
        input.typeText(title)
        choose("今晚", in: app)
        element("today.quick-add.save", in: app).tap()

        let evening = app.buttons["今晚 · " + title]
        XCTAssertTrue(evening.waitForExistence(timeout: 10))
        evening.tap()
        XCTAssertTrue(app.navigationBars["待办详情"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["today.detail.title"].label, title)
        XCTAssertEqual(app.staticTexts["today.detail.schedule"].label, "今晚")
        XCTAssertTrue(app.staticTexts["地点待确认"].exists)

        app.buttons["today.detail.edit"].tap()
        choose("明天", in: app)
        element("today.quick-add.save", in: app).tap()

        let tomorrow = app.staticTexts.matching(NSPredicate(format: "label == %@", "明天")).firstMatch
        XCTAssertTrue(tomorrow.waitForExistence(timeout: 10))
        app.navigationBars["待办详情"].buttons["完成"].tap()
        XCTAssertTrue(app.buttons["明天 · " + title].waitForExistence(timeout: 10))
    }

    private func choose(_ option: String, in app: XCUIApplication) {
        let picker = element("today.quick-add.schedule", in: app)
        XCTAssertTrue(picker.waitForExistence(timeout: 10))
        picker.tap()
        let button = app.buttons[option]
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        button.tap()
    }

    private func element(_ id: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }
}
