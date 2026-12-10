import XCTest

@MainActor
func captureSmokeScreen(_ name: String, on testCase: XCTestCase) {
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
    testCase.add(attachment)
}
