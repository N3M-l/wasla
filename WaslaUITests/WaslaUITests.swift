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

    /// شريط أدوات المباراة على عرض ضيق (آيفون) وعريض (آيباد):
    /// العناصر الأساسية ظاهرة وقابلة للضغط، بلا انكسار أو التفاف عمودي.
    /// يُشغَّل على محاكي آيفون أيضًا متى شملته خطوة الاختبار في CI.
    func testMatchToolbarElementsAreVisibleAndHittable() {
        let app = XCUIApplication()
        app.launch()
        let importButton = app.descendants(matching: .any)["match-import"].firstMatch
        XCTAssertTrue(importButton.waitForExistence(timeout: 10),
                      "زر الاستيراد يجب أن يظهر في شريط المباراة")
        XCTAssertTrue(importButton.isHittable, "زر الاستيراد يجب أن يكون قابلًا للضغط")
        importButton.tap()
        XCTAssertTrue(app.buttons["ملفات صور وRAW"].waitForExistence(timeout: 5),
                      "ضغط الاستيراد يجب أن يفتح خيارات المصدر")
        // على الآيباد تظهر الخيارات كفقاعة بلا زر إلغاء: نغلقها بلمس خارجها
        let cancel = app.buttons["إلغاء"].firstMatch
        if cancel.waitForExistence(timeout: 2) {
            cancel.tap()
        } else {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)).tap()
        }
        XCTAssertGreaterThanOrEqual(importButton.frame.height, 40,
                                    "هدف لمس الاستيراد أصغر من الحد المريح")

        let exportButton = app.descendants(matching: .any)["match-export"].firstMatch
        XCTAssertTrue(exportButton.waitForExistence(timeout: 5),
                      "زر المشاركة الأساسي يجب أن يظهر")
        // معطّل عند غياب التحديد، لكنه ظاهر داخل حدود الشاشة لا كتلة منكسرة
        XCTAssertTrue(exportButton.frame.width > 44 && exportButton.frame.height >= 40)
        XCTAssertLessThanOrEqual(exportButton.frame.maxX, app.frame.maxX + 1,
                                 "زر المشاركة خارج حدود الشاشة")

        let sessionMenu = app.descendants(matching: .any)["match-session-menu"].firstMatch
        XCTAssertTrue(sessionMenu.waitForExistence(timeout: 5))
        XCTAssertTrue(sessionMenu.frame.width > 44 && sessionMenu.frame.height >= 40,
                      "قائمة الجلسة ظاهرة بهدف لمس مريح")
    }

    /// شاشة الكاميرا (المرحلة 03): حالة الربط والاكتشاف وإضافة
    /// كاميرا محفوظة ظاهرة وقابلة للضغط على عرض آيفون وآيباد،
    /// ونموذج الإضافة يفتح ويُغلق دون كسر.
    func testCameraScreenElements() {
        let app = XCUIApplication()
        app.launch()
        let cameraItem = app.buttons["section-camera"].firstMatch
        guard cameraItem.waitForExistence(timeout: 5), cameraItem.isHittable else {
            // على الآيفون قد يكون التنقل مطويًا؛ نبحث عن زر القسم بأي شكل
            let anyCamera = app.descendants(matching: .any)["section-camera"].firstMatch
            XCTAssertTrue(anyCamera.waitForExistence(timeout: 5))
            anyCamera.tap()
            assertCameraScreen(app)
            return
        }
        cameraItem.tap()
        assertCameraScreen(app)
    }

    private func assertCameraScreen(_ app: XCUIApplication) {
        let status = app.descendants(matching: .any)["camera-status"].firstMatch
        XCTAssertTrue(status.waitForExistence(timeout: 5),
                      "حالة الربط يجب أن تظهر في شاشة الكاميرا")
        XCTAssertLessThanOrEqual(status.frame.maxX, app.frame.maxX + 1,
                                 "حالة الربط خارج حدود الشاشة")
        let addButton = app.buttons["camera-add"].firstMatch
        // قد يحتاج تمريرًا للوصول لقسم المحفوظة
        var attempts = 0
        while !addButton.isHittable, attempts < 6 {
            app.swipeUp()
            attempts += 1
        }
        XCTAssertTrue(addButton.exists, "زر إضافة كاميرا يجب أن يوجد")
        XCTAssertGreaterThanOrEqual(addButton.frame.height, 40,
                                    "هدف لمس الإضافة أصغر من الحد المريح")
        if addButton.isHittable {
            addButton.tap()
            let hostField = app.textFields["camera-form-host"].firstMatch
            XCTAssertTrue(hostField.waitForExistence(timeout: 5),
                          "نموذج إضافة كاميرا يجب أن يفتح بحقل عنوان")
            let cancel = app.buttons["إلغاء"].firstMatch
            if cancel.waitForExistence(timeout: 2) { cancel.tap() }
        }
    }
}
