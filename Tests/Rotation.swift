import XCTest
final class RotationTests:XCTestCase {
    @MainActor func testSweep() {
        let app = XCUIApplication()
        app.launchArguments = ["--sweep-test"]
        app.launch()
        let elements = app.descendants(matching:.any)
        func node(_ id:String)->XCUIElement { elements.matching(identifier:id).firstMatch }
        func drag(_ a:XCUIElement,_ b:XCUIElement,_ x:CGFloat = 0.5) {
            XCTAssertTrue(a.waitForExistence(timeout:6),app.debugDescription)
            XCTAssertTrue(b.waitForExistence(timeout:6),app.debugDescription)
            let offset = CGVector(dx:x,dy:0.5)
            a.coordinate(withNormalizedOffset:offset).press(forDuration:0,thenDragTo:b.coordinate(withNormalizedOffset:offset))
        }
        app.buttons["chapter-test"].firstMatch.tap()
        drag(node("chapter-0"),node("chapter-2"))
        XCTAssertTrue(node("download-3").waitForExistence(timeout:3),app.debugDescription)
        drag(node("chapter-2"),node("chapter-0"))
        XCTAssertTrue(node("download-0").waitForExistence(timeout:3),app.debugDescription)
        app.terminate(); app.launch()
        app.buttons["history-test"].firstMatch.tap()
        node("pick-mode").tap()
        sleep(1)
        let rows = app.cells
        drag(rows.element(boundBy:0),rows.element(boundBy:4),0.035)
        XCTAssertTrue(node("picked-5").waitForExistence(timeout:3),app.debugDescription)
        print("119 chapter drag 3, reverse 0, history 5 OK")
        app.terminate(); app.launch()
        app.buttons["tasks-test"].firstMatch.tap()
        node("pick-mode").tap()
        sleep(1)
        let r1 = app.staticTexts["Task 90001"]
        let r3 = app.staticTexts["Task 90003"]
        XCTAssertTrue(r3.waitForExistence(timeout:4),app.debugDescription)
        let base = app.coordinate(withNormalizedOffset:.zero)
        let x = app.cells.element(boundBy:0).frame.minX+26
        base.withOffset(CGVector(dx:x,dy:r1.frame.midY)).press(forDuration:0,thenDragTo:base.withOffset(CGVector(dx:x,dy:r3.frame.midY)))
        XCTAssertTrue(node("picked-3").waitForExistence(timeout:3),app.debugDescription)
        app.terminate(); app.launch()
        app.buttons["favorites-test"].firstMatch.tap()
        node("pick-mode").tap()
        sleep(1)
        let covers = app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH 'fav-'"))
        drag(covers.element(boundBy:0),covers.element(boundBy:2))
        XCTAssertTrue(node("picked-3").waitForExistence(timeout:3),app.debugDescription)
        print("119 task list and favorites grid drag assertions finished")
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
