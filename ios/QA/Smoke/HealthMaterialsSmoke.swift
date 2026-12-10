import XCTest

@MainActor
final class HealthMaterialsSmoke: XCTestCase {
    private let app = XCUIApplication()
    private let writer = XCUIApplication(bundleIdentifier: "ru.iborcuha.qa.healthwriter")

    override func setUp() {
        continueAfterFailure = false
    }

    private func capture(_ name: String) {
        let screenshot = XCUIScreen.main.screenshot()
        let folder = URL.applicationSupportDirectory.appending(path: "matori-ci-captures")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try screenshot.pngRepresentation.write(to: folder.appending(path: name + ".png"), options: .atomic)
        } catch {
            print("Could not save an independent screenshot copy: \(error)")
        }
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func attachText(_ value: String, named name: String) {
        let attachment = XCTAttachment(string: value)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func labelContaining(_ value: String, in application: XCUIApplication) -> XCUIElement {
        application.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] %@", value)).firstMatch
    }

    private func tap(_ element: XCUIElement, in application: XCUIApplication? = nil, timeout: Double = 20) {
        let surface = application ?? app
        for _ in 0..<4 {
            if element.exists && element.isHittable { break }
            surface.swipeUp()
        }
        XCTAssertTrue(element.waitForExistence(timeout: timeout), "Expected \(element), hierarchy:\n\(surface.debugDescription)")
        XCTAssertTrue(element.isHittable, "Expected hittable \(element), hierarchy:\n\(surface.debugDescription)")
        element.tap()
    }

    private func tab(_ name: String) {
        tap(app.tabBars.buttons[name])
    }

    private func login(_ role: String) {
        let email = app.textFields["Электронная почта"]
        if email.waitForExistence(timeout: 7) {
            tap(email)
            let address = "\(role)@matori-smoke.example"
            email.typeText(address)
            XCTAssertEqual(email.value as? String, address, "The synthetic email was changed by keyboard input")
            let password = app.secureTextFields["Пароль"]
            tap(password)
            password.typeText("fixturepass")
            tap(app.buttons["Войти"])
        }
        let name = role == "coach" ? "Тренер QA" : "Спортсмен QA"
        XCTAssertTrue(app.staticTexts[name].waitForExistence(timeout: 25), app.debugDescription)
    }

    private func logout() {
        tab("Главная")
        tap(app.buttons["Профиль"])
        tap(app.buttons["Выйти"])
        let confirmation = app.sheets.buttons["Выйти"].firstMatch
        if confirmation.waitForExistence(timeout: 3) {
            tap(confirmation)
        } else {
            tap(app.buttons.matching(identifier: "Выйти").firstMatch)
        }
        XCTAssertTrue(app.textFields["Электронная почта"].waitForExistence(timeout: 20), app.debugDescription)
    }

    // HealthKit presents a remote service. Depending on the runtime, XCTest
    // can expose its primary elements through the requesting app instead.
    private func healthAuthorization(requester: XCUIApplication, captureName: String, requireReadOnly: Bool) {
        let candidates = [
            requester,
            XCUIApplication(bundleIdentifier: "com.apple.HealthPrivacyService"),
            XCUIApplication(bundleIdentifier: "com.apple.springboard")
        ]
        let allLabels = ["Turn On All", "Включить все", "Включить все категории"]
        let allowLabels = ["Allow", "Разрешить"]
        let allow = NSPredicate(format: "label IN %@", allowLabels)
        var prompt: XCUIApplication?
        for _ in 0..<6 {
            for surface in candidates where surface.state == .runningForeground || surface == requester {
                if surface.buttons.matching(allow).firstMatch.exists {
                    prompt = surface
                    break
                }
            }
            if prompt != nil { break }
            Thread.sleep(forTimeInterval: 0.5)
        }

        capture(captureName + "-initial")
        if let prompt {
            attachText(prompt.debugDescription, named: captureName + "-accessibility")
        } else {
            for (index, surface) in candidates.enumerated() where surface.state != .notRunning {
                attachText(surface.debugDescription, named: captureName + "-candidate-\(index)")
            }
        }
        guard let prompt else {
            XCTFail("Could not locate the native HealthKit consent sheet")
            return
        }

        let switches = prompt.switches.allElementsBoundByIndex
        if requireReadOnly {
            XCTAssertEqual(switches.count, 2, "Matori must request exactly two HealthKit permissions")
            let names = switches.map { "\($0.label) \($0.identifier)".lowercased() }
            XCTAssertTrue(names.contains { $0.contains("steps") || $0.contains("шаг") }, "Missing steps: \(names)")
            XCTAssertTrue(names.contains { ($0.contains("walking") && $0.contains("running")) ||
                ($0.contains("ходьб") && $0.contains("бег")) }, "Missing walking and running distance: \(names)")
            let hierarchy = prompt.debugDescription.lowercased()
            XCTAssertFalse(hierarchy.contains("to write") || hierarchy.contains("на запись"), hierarchy)
        }
        let all = prompt.buttons.matching(NSPredicate(format: "label IN %@", allLabels)).firstMatch
        if all.exists && all.isHittable {
            all.tap()
        } else {
            for toggle in switches where toggle.value as? String != "1" { toggle.tap() }
        }
        capture(captureName)
        tap(prompt.buttons.matching(allow).firstMatch, in: prompt)
    }

    func testAHealthKitReadOnlyAndDailyTotals() {
        writer.launch()
        tap(writer.buttons["Записать тестовые данные"], in: writer)
        healthAuthorization(requester: writer, captureName: "01-writer-authorization", requireReadOnly: false)
        XCTAssertTrue(writer.staticTexts["Тестовые данные сохранены"].waitForExistence(timeout: 30),
                      writer.debugDescription)
        capture("02-writer-seeded")
        writer.terminate()

        app.launch()
        login("athlete")
        tab("Прогресс")
        tap(labelContaining("Шаги и дистанция", in: app))
        capture("03-activity-before-opt-in")
        tap(app.buttons["Подключить «Здоровье»"])
        healthAuthorization(requester: app, captureName: "04-matori-health-read-request", requireReadOnly: true)
        let steps = labelContaining("420", in: app)
        let distance = labelContaining("4,87", in: app)
        XCTAssertTrue(steps.waitForExistence(timeout: 30), app.debugDescription)
        XCTAssertTrue(distance.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(steps.label.filter(\.isNumber), "6420")
        capture("05-activity-today-6420-4-87")
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: .now)!
        let yesterdayLabel = yesterday.formatted(.dateTime.weekday(.wide).day().month(.wide)
            .locale(Locale(identifier: "ru_RU")))
        let bar = app.buttons[yesterdayLabel]
        tap(bar)
        XCTAssertEqual((bar.value as? String)?.filter(\.isNumber), "3120")
        capture("06-activity-yesterday-3120-steps")
        tap(app.segmentedControls.buttons["Дистанция"])
        tap(bar)
        XCTAssertEqual(bar.value as? String, "Нет данных")
        XCTAssertTrue(labelContaining("Нет данных", in: app).waitForExistence(timeout: 5))
        capture("07-activity-yesterday-no-distance")
    }

    func testBAthleteCatalogSearchAndAccess() {
        app.launch()
        login("athlete")
        capture("10-athlete-signed-in")
        tab("Материалы")
        XCTAssertTrue(app.buttons["Все видео"].waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertEqual(app.buttons["Все видео"].value as? String, "2")
        capture("11-athlete-catalog")
        tap(app.buttons["Гард"])
        tap(app.buttons["Проходы гарда"])
        XCTAssertTrue(app.buttons["Смотреть видео: QA Guard 3100"].waitForExistence(timeout: 20),
                      app.debugDescription)
        XCTAssertFalse(app.buttons["Смотреть видео: QA Standing 3100"].exists)
        capture("12-athlete-category")
        let search = app.searchFields.firstMatch
        tap(search)
        search.typeText("guard")
        XCTAssertTrue(app.staticTexts["Найдено 1 видео"].waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertTrue(app.buttons["Смотреть видео: QA Guard 3100"].exists)
        capture("13-athlete-search-result")
        search.typeText(" private")
        XCTAssertTrue(app.staticTexts["Ничего не найдено"].waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertFalse(app.buttons["Смотреть видео: QA Private 3100"].exists)
        capture("14-athlete-search-no-results")

        app.terminate()
        app.launch()
        XCTAssertTrue(app.staticTexts["Спортсмен QA"].waitForExistence(timeout: 20), app.debugDescription)
        capture("15-athlete-session-restored")
    }

    func testCCoachAssignsToGroupAndAthleteSeesAssignment() {
        app.launch()
        login("athlete")
        logout()
        login("coach")
        XCTAssertFalse(app.tabBars.buttons["Прогресс"].exists)
        tab("Материалы")
        tap(app.buttons["Гард"])
        tap(app.buttons["Проходы гарда"])
        tap(app.buttons["Добавить материал"])
        let name = app.textFields["Название"]
        let url = app.textFields["HTTPS-ссылка YouTube или VK"]
        tap(name)
        name.typeText("QA Assigned 6420")
        tap(url)
        url.typeText("https://vkvideo.ru/video-100_200")
        let category = app.buttons["Категория материала"]
        XCTAssertEqual(category.value as? String, "Гард › Проходы гарда")
        tap(app.switches["Вся команда"])
        tap(app.switches["Группа QA"])
        let save = app.buttons["Сохранить материал"]
        XCTAssertTrue(save.isEnabled, app.debugDescription)
        capture("20-coach-selected-group")
        tap(save)
        XCTAssertTrue(app.buttons["Смотреть видео: QA Assigned 6420"].waitForExistence(timeout: 20),
                      app.debugDescription)
        logout()
        login("athlete")
        tab("Материалы")
        tap(app.buttons["Гард"])
        tap(app.buttons["Проходы гарда"])
        XCTAssertTrue(app.buttons["Смотреть видео: QA Assigned 6420"].waitForExistence(timeout: 20),
                      app.debugDescription)
        capture("21-athlete-group-assignment")
    }
}
