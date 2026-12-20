import XCTest
final class RotationTests:XCTestCase {
    @MainActor func testShelfSearchAndDelete() {
        let app=XCUIApplication()
        app.launchArguments=["--sweep-test"]
        app.launch()
        app.buttons["history-test"].firstMatch.tap()
        let field=app.textFields["shelf-search"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout:5))
        field.tap()
        field.typeText("JM90011")
        let row=app.cells.firstMatch
        XCTAssertTrue(row.waitForExistence(timeout:5))
        XCTAssertEqual(app.cells.count,1)
        row.swipeLeft()
        let remove=app.buttons["删除"].firstMatch
        if remove.waitForExistence(timeout:2) { remove.tap() }
        XCTAssertTrue(app.staticTexts["未找到作品"].firstMatch.waitForExistence(timeout:5))
        app.buttons["清空搜索"].firstMatch.tap()
        XCTAssertTrue(app.cells.firstMatch.waitForExistence(timeout:4))
        print("123 JM identifier, swipe delete and clear passed")
    }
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
        XCTAssertTrue(node("detail-download").waitForExistence(timeout:6))
        node("detail-download").tap()
        drag(node("chapter-0"),node("chapter-2"))
        XCTAssertTrue(node("download-3").waitForExistence(timeout:3),app.debugDescription)
        drag(node("chapter-2"),node("chapter-0"))
        XCTAssertTrue(node("download-0").waitForExistence(timeout:3),app.debugDescription)
        let y=node("chapter-0").frame.minY
        drag(node("chapter-0"),node("chapter-6"),0.10)
        XCTAssertTrue(node("download-7").waitForExistence(timeout:3),app.debugDescription)
        XCTAssertEqual(node("chapter-0").frame.minY,y,accuracy:1)
        app.terminate(); app.launch()
        app.buttons["history-test"].firstMatch.tap()
        XCTAssertTrue(app.textFields["shelf-search"].firstMatch.waitForExistence(timeout:5))
        node("pick-mode").tap()
        sleep(1)
        let rows = app.cells
        drag(rows.element(boundBy:0),rows.element(boundBy:4),0.035)
        XCTAssertTrue(node("picked-5").waitForExistence(timeout:3),app.debugDescription)
        app.swipeUp()
        node("pick-mode").tap()
        app.swipeDown()
        XCTAssertTrue(app.buttons["作品详情"].firstMatch.waitForExistence(timeout:4),app.debugDescription)
        print("123 chapter drag 3, reverse 0, vertical 7, history 5 and scroll back OK")
        app.terminate(); app.launch()
        app.buttons["tasks-test"].firstMatch.tap()
        node("pick-mode").tap()
        sleep(1)
        drag(node("job-90001"),node("job-90003"),0.035)
        XCTAssertTrue(node("picked-3").waitForExistence(timeout:3),app.debugDescription)
        app.terminate(); app.launch()
        app.buttons["favorites-test"].firstMatch.tap()
        node("pick-mode").tap()
        sleep(1)
        let covers = app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH 'fav-'"))
        drag(covers.element(boundBy:0),covers.element(boundBy:2))
        XCTAssertTrue(node("picked-3").waitForExistence(timeout:3),app.debugDescription)
        covers.element(boundBy:0).coordinate(withNormalizedOffset:CGVector(dx:0.15,dy:0.1)).tap()
        XCTAssertTrue(node("picked-2").waitForExistence(timeout:3),app.debugDescription)
        app.swipeUp()
        node("pick-mode").tap()
        app.swipeDown()
        let cover=covers.element(boundBy:0)
        XCTAssertTrue(cover.waitForExistence(timeout:6))
        cover.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.3)).tap()
        XCTAssertTrue(node("detail-download").waitForExistence(timeout:6),app.debugDescription)
        print("123 normal cover opens detail")
        app.terminate(); app.launch()
        app.buttons["marks-test"].firstMatch.tap()
        node("pick-mode").tap()
        sleep(1)
        drag(app.cells.element(boundBy:0),app.cells.element(boundBy:3),0.035)
        XCTAssertTrue(node("picked-4").waitForExistence(timeout:3),app.debugDescription)
        print("123 tasks, favorites cover tap and 500 bookmark fixture checked")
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
