import XCTest
final class RotationTests:XCTestCase {
    @MainActor func testSweep() {
        let app = XCUIApplication()
        app.launchArguments = ["--sweep-test"]
        app.launch()
        let first = app.buttons["slot-3"]
        let last = app.buttons["slot-8"]
        XCTAssertTrue(last.waitForExistence(timeout:8))
        first.press(forDuration:0.45,thenDragTo:last)
        XCTAssertTrue(app.staticTexts["picked-6"].waitForExistence(timeout:3),app.debugDescription)
        last.press(forDuration:0.45,thenDragTo:first)
        XCTAssertTrue(app.staticTexts["picked-0"].waitForExistence(timeout:3),app.debugDescription)
        app.staticTexts["line-1"].press(forDuration:0.45,thenDragTo:app.staticTexts["line-5"])
        XCTAssertTrue(app.staticTexts["picked-5"].waitForExistence(timeout:3),app.debugDescription)
    }
    @MainActor func testRotation() {
        let app = XCUIApplication()
        app.launchArguments = ["--rotation","-AppleLanguages","(zh-Hans)","-AppleLocale","zh_CN"]
        app.launch()
        let device = XCUIDevice.shared
        sleep(2)
        for index in [0,2,1,3,4] {
            let tab = app.buttons["dock-\(index)"]
            XCTAssertTrue(tab.waitForExistence(timeout:4))
            if tab.exists { tab.tap() }
            for orientation:UIDeviceOrientation in [.landscapeRight,.portrait,.landscapeLeft,.portrait] {
                device.orientation = orientation
                sleep(1)
                XCTAssertEqual(app.frame.width > app.frame.height,orientation.isLandscape)
                let visible = tab.exists && tab.isHittable
                print("ROTATE \(index) \(app.frame.size) visible \(visible)")
                XCTAssertTrue(visible, "Dock missing after rotation")
                if !visible {
                    device.press(.home)
                    sleep(1)
                    app.activate()
                    sleep(1)
                    print("RESUME \(tab.exists && tab.isHittable)")
                }
            }
        }
    }
}
