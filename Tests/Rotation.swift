// JM+ portions only, where authorized: AGPL-3.0-only with the UnRAR
// exception in LICENSE-EXCEPTION.md. See COPYRIGHT.md for scope.
import XCTest
final class RotationTests:XCTestCase {
    @MainActor func testBookmarkKeyboard() {
        let app = XCUIApplication()
        app.launchArguments = ["--sweep-test","--editor-test"]
        app.launch()
        defer { app.terminate() }
        app.buttons["reader-test"].firstMatch.tap()
        let field = app.textFields["bookmark-note"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout:6))
        let line = app.descendants(matching:.any).matching(identifier:"bookmark-line").firstMatch
        XCTAssertTrue(line.waitForExistence(timeout:4))
        Thread.sleep(forTimeInterval:0.6)
        let before = line.frame.midY
        field.tap()
        field.typeText("s")
        let probe = line.value as? String
        XCTAssertTrue(probe?.contains("a.png/") == true)
        field.typeText("ample")
        XCTAssertEqual(line.value as? String,probe)
        print("Keyboard visible",app.keyboards.firstMatch.exists,probe ?? "")
        XCTAssertEqual(line.frame.midY, before, accuracy:1)
        field.typeText("\n")
        Thread.sleep(forTimeInterval:0.6)
        XCTAssertEqual(line.frame.midY,before,accuracy:1)
        app.buttons["保存"].firstMatch.tap()
        Thread.sleep(forTimeInterval:0.7)
        XCTAssertFalse(field.exists)
    }

    @MainActor func testReaderGestures() {
        let app = XCUIApplication()
        app.launchArguments = ["--sweep-test","--editor-test","--gesture-test"]
        app.launch()
        defer { app.terminate() }
        let reader = app.buttons["reader-test"].firstMatch
        XCTAssertTrue(reader.waitForExistence(timeout:8))
        reader.tap()
        let line = app.descendants(matching:.any).matching(identifier:"gesture-region").firstMatch
        XCTAssertTrue(line.waitForExistence(timeout:8))
        Thread.sleep(forTimeInterval:1)
        let point = app.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.6))
        point.doubleTap()
        Thread.sleep(forTimeInterval:0.6)
        let enlarged = line.value as? String
        print("128 enlarged",enlarged ?? "")
        XCTAssertTrue(enlarged?.contains("/2.0/") == true)
        line.pinch(withScale:0.36,velocity:-2)
        Thread.sleep(forTimeInterval:0.45)
        let after = line.value as? String
        Thread.sleep(forTimeInterval:0.7)
        print("128 pinch settled",after ?? "")
        XCTAssertTrue(after?.contains("/1.0/") == true)
        XCTAssertEqual(line.value as? String,after)
        let device = XCUIDevice.shared
        device.orientation = .landscapeRight
        defer { device.orientation = .portrait }
        sleep(2)
        let center = app.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5))
        center.tap()
        let marks = app.buttons["书签"].firstMatch
        XCTAssertTrue(marks.waitForExistence(timeout:4))
        marks.tap()
        let close = app.buttons["关闭"].firstMatch
        XCTAssertTrue(app.buttons["新建书签"].firstMatch.waitForExistence(timeout:4))
        device.orientation = .portrait
        sleep(2)
        XCTAssertTrue(close.waitForExistence(timeout:4))
        let rotated = close.frame
        close.tap()
        sleep(1)
        marks.tap()
        sleep(1)
        let direct = close.frame
        print("128 panel",rotated,direct)
        XCTAssertEqual(rotated.midX,direct.midX,accuracy:1)
        XCTAssertEqual(rotated.midY,direct.midY,accuracy:1)
    }

    @MainActor func testDetailCoverPreview() {
        let app = XCUIApplication()
        app.launchArguments = ["--sweep-test"]
        app.launch()
        defer { app.terminate() }
        app.buttons["chapter-test"].firstMatch.tap()
        let cover = app.buttons["放大查看封面"].firstMatch
        XCTAssertTrue(cover.waitForExistence(timeout:6))
        cover.tap()
        let close = app.buttons["关闭封面"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout:4))
        let center = app.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5))
        center.doubleTap()
        Thread.sleep(forTimeInterval:0.7)
        center.tap()
        Thread.sleep(forTimeInterval:0.7)
        XCTAssertTrue(close.exists)
        close.tap()
        XCTAssertTrue(cover.waitForExistence(timeout:4))
        cover.tap()
        XCTAssertTrue(close.waitForExistence(timeout:4))
        center.tap()
        XCTAssertTrue(cover.waitForExistence(timeout:4))
    }

    @MainActor func testEmptySearchPlacement() {
        var baseline:CGFloat?
        for name in ["history","favorites","bookmark","offline","local"] {
            let app=XCUIApplication()
            app.launchArguments=["--sweep-test"]
            app.launch()
            app.buttons[name+"-test"].firstMatch.tap()
            let field=app.textFields["shelf-search"].firstMatch
            XCTAssertTrue(field.waitForExistence(timeout:6))
            field.tap()
            field.typeText("999999999")
            let empty=app.staticTexts.matching(NSPredicate(format:"label == %@", "未找到作品"))
            XCTAssertTrue(empty.firstMatch.waitForExistence(timeout:5),name)
            XCTAssertEqual(empty.count,1)
            let box=empty.firstMatch.frame
            XCTAssertEqual(box.midX,app.frame.midX,accuracy:2)
            if let baseline { XCTAssertEqual(box.midY,baseline,accuracy:3,name) }
            else { baseline=box.midY }
            print("124 empty \(name) \(box.midX) \(box.midY)")
            XCTAssertFalse(app.staticTexts["没有匹配的收藏"].exists)
            XCTAssertFalse(app.buttons["查看下载任务"].exists)
            app.buttons["清空搜索"].firstMatch.tap()
            XCTAssertFalse(empty.firstMatch.exists)
            app.terminate()
        }
    }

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
        XCTAssertTrue(row.label.contains("第 1 话") || app.descendants(matching:.any).matching(NSPredicate(format:"label CONTAINS %@", "第 1 话")).firstMatch.waitForExistence(timeout:4))
        print("125 same-title first episode rendered")
        row.swipeLeft()
        let remove=app.buttons["删除"].firstMatch
        if remove.waitForExistence(timeout:2) { remove.tap() }
        XCTAssertTrue(app.staticTexts["未找到作品"].firstMatch.waitForExistence(timeout:5))
        app.buttons["清空搜索"].firstMatch.tap()
        XCTAssertTrue(app.cells.firstMatch.waitForExistence(timeout:4))
        print("124 JM identifier, swipe delete and clear passed")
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
        print("124 chapter drag 3, reverse 0, vertical 7, history 5 and scroll back OK")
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
        print("124 normal cover opens detail")
        app.terminate(); app.launch()
        app.buttons["marks-test"].firstMatch.tap()
        node("pick-mode").tap()
        sleep(1)
        drag(app.cells.element(boundBy:0),app.cells.element(boundBy:3),0.035)
        XCTAssertTrue(node("picked-4").waitForExistence(timeout:3),app.debugDescription)
        print("124 tasks, favorites cover tap and 500 bookmark fixture checked")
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
