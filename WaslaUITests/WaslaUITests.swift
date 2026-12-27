import XCTest

final class WaslaUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// إقلاع التطبيق: قسم المباراة افتراضيًا، وشريط التنقل
    /// (سفلي آيفون / جانبي نحيف آيباد) بأقسامه الأربعة ظاهر.
    func testLaunchShowsSections() {
        let app = XCUIApplication()
        app.launch()
        let importButton = app.descendants(matching: .any)["match-import"].firstMatch
        XCTAssertTrue(importButton.waitForExistence(timeout: 10),
                      "شاشة المباراة يجب أن تظهر عند الإقلاع")
        for identifier in ["section-match", "section-shoot",
                           "section-photobooth", "section-camera"] {
            let item = app.buttons[identifier].firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 5),
                          "قسم \(identifier) يجب أن يظهر في شريط التنقل")
            XCTAssertTrue(item.isHittable,
                          "قسم \(identifier) يجب أن يكون قابلًا للضغط")
            XCTAssertGreaterThanOrEqual(item.frame.height, 44,
                                        "هدف لمس \(identifier) أصغر من 44")
        }
    }

    /// التنقل إلى قسم الكاميرا من شريط التنقل.
    func testNavigateToCameraSection() {
        let app = XCUIApplication()
        app.launch()
        let cameraItem = app.buttons["section-camera"].firstMatch
        XCTAssertTrue(cameraItem.waitForExistence(timeout: 5))
        XCTAssertTrue(cameraItem.isHittable)
        cameraItem.tap()
        let status = app.descendants(matching: .any)["camera-status"].firstMatch
        XCTAssertTrue(status.waitForExistence(timeout: 5),
                      "حالة ربط الكاميرا يجب أن تظهر بعد التنقل")
    }

    /// الشريط العلوي النحيف للمباراة على عرض ضيق (آيفون) وعريض (آيباد):
    /// الأيقونات الأساسية ظاهرة وقابلة للضغط، بلا انكسار أو التفاف عمودي.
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
                      "أيقونة المشاركة يجب أن تظهر في الشريط العلوي")
        // معطّلة عند غياب التحديد، لكنها ظاهرة داخل حدود الشاشة
        XCTAssertTrue(exportButton.frame.width >= 44 && exportButton.frame.height >= 44)
        XCTAssertLessThanOrEqual(exportButton.frame.maxX, screenMaxX(app) + 1,
                                 "أيقونة المشاركة خارج حدود الشاشة")

        // وضع التحديد يظهر شريط الأفعال السفلي (الكل/بريست/أوتو/مشاركة)
        // متى وُجدت صور؛ بلا صور يكون زر التحديد معطّلًا فلا شريط.
        let selectButton = app.descendants(matching: .any)["match-select"].firstMatch
        XCTAssertTrue(selectButton.waitForExistence(timeout: 5))
        if selectButton.isEnabled {
            selectButton.tap()
            let selectAll = app.descendants(matching: .any)["match-select-all"].firstMatch
            XCTAssertTrue(selectAll.waitForExistence(timeout: 5),
                          "شريط أفعال التحديد يجب أن يظهر")
            XCTAssertTrue(selectAll.isHittable)
            selectButton.tap()
        }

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
            XCTFail("زر قسم الكاميرا يجب أن يظهر قابلًا للضغط في شريط التنقل")
            return
        }
        cameraItem.tap()
        assertCameraScreen(app)
    }

    /// لقطات شاشة لكل قسم للفحص البصري (BRIEF-UI: لا اعتماد
    /// واجهة قبل فحص بصري): تُرفق اللقطات بنتيجة الاختبار
    /// وتبقى دائمًا، ونشرها خارج نتيجة الاختبار يحتاج خطوة
    /// workflow منفصلة. التنقل بأزرار section-* والانتظار
    /// لعنصر مميز من كل قسم قبل لقطته.
    func testCaptureSectionScreenshots() {
        let app = XCUIApplication()
        app.launch()

        let sections: [(button: String, marker: XCUIElement, name: String)] = [
            ("section-match",
             app.descendants(matching: .any)["match-import"].firstMatch,
             "01-match"),
            ("section-shoot",
             app.descendants(matching: .any)["shoot-shutter"].firstMatch,
             "02-shoot"),
            ("section-photobooth",
             app.staticTexts["المناسبة"].firstMatch,
             "03-photobooth"),
            ("section-camera",
             app.descendants(matching: .any)["camera-status"].firstMatch,
             "04-camera"),
        ]

        for section in sections {
            let button = app.buttons[section.button].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 10),
                          "زر قسم \(section.button) يجب أن يظهر")
            XCTAssertTrue(button.isHittable,
                          "زر قسم \(section.button) يجب أن يكون قابلًا للضغط")
            button.tap()
            XCTAssertTrue(section.marker.waitForExistence(timeout: 10),
                          "العنصر المميز لقسم \(section.name) يجب أن يظهر قبل اللقطة")
            attachScreenshot(of: app, name: section.name)
        }
    }

    private func attachScreenshot(of app: XCUIApplication, name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// حد الشاشة الفعلي من النافذة: إطار عنصر التطبيق نفسه قد
    /// يكون أضيق من النافذة في المحاكي (320 مقابل 402) فيعطي
    /// فشلًا كاذبًا لعناصر داخل الشاشة فعلًا.
    private func screenMaxX(_ app: XCUIApplication) -> CGFloat {
        let window = app.windows.firstMatch
        return window.exists ? max(window.frame.maxX, app.frame.maxX)
                             : app.frame.maxX
    }

    private func assertCameraScreen(_ app: XCUIApplication) {
        let status = app.descendants(matching: .any)["camera-status"].firstMatch
        XCTAssertTrue(status.waitForExistence(timeout: 5),
                      "حالة الربط يجب أن تظهر في شاشة الكاميرا")
        XCTAssertLessThanOrEqual(status.frame.maxX, screenMaxX(app) + 1,
                                 "حالة الربط خارج حدود الشاشة")
        let addButton = app.buttons["camera-add"].firstMatch
        // قد يحتاج تمريرًا للوصول لقسم المحفوظة
        var attempts = 0
        while !addButton.isHittable, attempts < 14 {
            // تمرير داخل منطقة القائمة لا على الشريط السفلي
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
            start.press(forDuration: 0.05, thenDragTo: end)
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
