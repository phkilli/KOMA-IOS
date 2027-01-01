import XCTest

final class KomaSmokeUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testLaunchAndCaptureTabs() throws {
        let app = XCUIApplication()
        app.launch()

        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
        sleep(3)

        let launchShot = XCTAttachment(screenshot: app.screenshot())
        launchShot.name = "01-Launch"
        launchShot.lifetime = .keepAlways
        add(launchShot)

        // Try tapping Search tab if visible
        let searchTab = app.tabBars.buttons["Search"]
        if searchTab.waitForExistence(timeout: 5) {
            searchTab.tap()
            sleep(1)
            let searchShot = XCTAttachment(screenshot: app.screenshot())
            searchShot.name = "02-Search"
            searchShot.lifetime = .keepAlways
            add(searchShot)

            let directSeg = app.buttons["Direct Sources"]
            if directSeg.waitForExistence(timeout: 4) {
                directSeg.tap()
                sleep(1)
                let directShot = XCTAttachment(screenshot: app.screenshot())
                directShot.name = "03-DirectSources"
                directShot.lifetime = .keepAlways
                add(directShot)
            }
        }

        XCTAssertEqual(app.state, .runningForeground)
    }
}
