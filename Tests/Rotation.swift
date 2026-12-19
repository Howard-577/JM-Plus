import XCTest
final class RotationTests:XCTestCase {
    @MainActor func testRotation() {
        let app = XCUIApplication()
        app.launchArguments = ["--rotation"]
        app.launch()
        let device = XCUIDevice.shared
        sleep(2)
        for index in [0,2,1,3,4] {
            let tab = app.buttons["dock-\(index)"]
            if tab.exists { tab.tap() }
            for orientation:UIDeviceOrientation in [.landscapeLeft,.portrait] {
                device.orientation = orientation
                sleep(1)
                let visible = tab.exists && tab.isHittable
                print("ROTATE \(index) \(app.frame.size) visible \(visible)")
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
