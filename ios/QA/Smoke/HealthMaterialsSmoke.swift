import XCTest

@MainActor
final class HealthMaterialsSmoke: XCTestCase {
    func testCleanLaunch() {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.textFields["Электронная почта"].waitForExistence(timeout: 30))
        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = "00-clean-launch"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }
}
