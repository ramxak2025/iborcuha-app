import XCTest

@MainActor
final class ColdSessionSmoke: XCTestCase {
    private let app = XCUIApplication()
    private let account = "Спортсмен холодный вход QA"
    private let address = "cold-athlete@example.test"

    override func setUp() {
        continueAfterFailure = false
    }

    private func visible(_ text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    private func requireHome() {
        XCTAssertTrue(app.staticTexts[account].waitForExistence(timeout: 25), app.debugDescription)
        XCTAssertTrue(app.tabBars.buttons["Главная"].exists)
    }

    private func signOut() {
        app.buttons["Профиль"].tap()
        let signOut = app.buttons["Выйти"].firstMatch
        for _ in 0..<4 {
            if signOut.exists && signOut.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(signOut.exists && signOut.isHittable, app.debugDescription)
        signOut.tap()
        let confirmation = app.sheets.buttons["Выйти"].firstMatch
        if confirmation.waitForExistence(timeout: 3) {
            confirmation.tap()
        } else {
            app.buttons.matching(identifier: "Выйти").firstMatch.tap()
        }
        XCTAssertTrue(app.textFields["Электронная почта"].waitForExistence(timeout: 12), app.debugDescription)
    }

    func testColdLoginDelayedRestoreAndTransportRetry() {
        app.launch()
        let email = app.textFields["Электронная почта"]
        let password = app.secureTextFields["Пароль"]
        XCTAssertTrue(email.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(app.staticTexts["Вход"].exists)
        XCTAssertTrue(password.exists)
        XCTAssertTrue(app.buttons["Войти"].exists)
        XCTAssertTrue([nil, "", email.placeholderValue].contains(email.value as? String))
        XCTAssertFalse(visible("Открываем профиль").exists)
        captureSmokeScreen("30-cold-login-form", on: self)

        email.tap()
        email.typeText(address)
        XCTAssertEqual(email.value as? String, address)
        password.tap()
        password.typeText("Matori6420A")
        app.buttons["Войти"].tap()
        requireHome()

        app.terminate()
        app.launch()
        XCTAssertTrue(visible("Открываем профиль").waitForExistence(timeout: 2), app.debugDescription)
        XCTAssertFalse(email.exists)
        captureSmokeScreen("31-cold-restore", on: self)
        let slowMessage = "Ждём ответа сервера. Таймер доступен на этом iPhone."
        XCTAssertTrue(visible(slowMessage).waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.buttons["Таймер без входа"].exists)
        captureSmokeScreen("32-cold-restore-slow-network", on: self)
        requireHome()
        captureSmokeScreen("33-cold-restore-home", on: self)

        app.terminate()
        app.launch()
        XCTAssertTrue(visible("Не удалось открыть профиль").waitForExistence(timeout: 25), app.debugDescription)
        let retry = app.buttons["Повторить"]
        XCTAssertTrue(retry.exists)
        XCTAssertTrue(app.buttons["Войти в другой аккаунт"].exists)
        XCTAssertFalse(email.exists)
        captureSmokeScreen("34-cold-restore-transport-failure", on: self)

        // The loopback service interrupts refresh for a fixed twelve-second
        // window and then makes the same saved profile available for retry.
        Thread.sleep(forTimeInterval: 13)
        retry.tap()
        requireHome()
        captureSmokeScreen("35-cold-restore-retry-home", on: self)
        signOut()
    }
}
