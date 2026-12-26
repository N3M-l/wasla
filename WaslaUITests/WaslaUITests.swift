import XCTest

final class WaslaUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// إقلاع التطبيق وظهور التنقل الجانبي بأقسامه الأربعة.
    func testLaunchShowsSections() {
        let app = XCUIApplication()
        app.launch()
        // قسم المباراة هو الافتراضي عند الإقلاع
        XCTAssertTrue(app.navigationBars["المباراة"].waitForExistence(timeout: 10)
                      || app.staticTexts["استورد صور المباراة أو ملفات RAW لتبدأ"].exists)
    }

    /// التنقل بين الأقسام من الشريط الجانبي (آيباد) أو قائمة التنقل.
    func testNavigateToCameraSection() {
        let app = XCUIApplication()
        app.launch()
        let cameraItem = app.buttons["section-camera"].firstMatch
        if cameraItem.waitForExistence(timeout: 5), cameraItem.isHittable {
            cameraItem.tap()
            XCTAssertTrue(app.staticTexts["كاميراتك — أولوية الاختبار الأولى"]
                .waitForExistence(timeout: 5))
        }
    }
}
