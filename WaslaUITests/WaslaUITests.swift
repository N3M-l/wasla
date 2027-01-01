import XCTest
import UIKit

final class WaslaUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// إقلاع التطبيق: قسم المباراة افتراضيًا، وشريط التنقل
    /// (سفلي آيفون / جانبي نحيف آيباد) بأقسامه الأربعة ظاهر.
    func testLaunchShowsSections() {
        let app = XCUIApplication()
        app.launchArguments = ["-wasla.resetUI"]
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
        app.launchArguments = ["-wasla.resetUI"]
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
        app.launchArguments = ["-wasla.resetUI"]
        app.launch()
        let importButton = app.descendants(matching: .any)["match-import"].firstMatch
        XCTAssertTrue(importButton.waitForExistence(timeout: 10),
                      "زر الاستيراد يجب أن يظهر في شريط المباراة")
        XCTAssertTrue(importButton.isHittable, "زر الاستيراد يجب أن يكون قابلًا للضغط")
        importButton.tap()
        XCTAssertTrue(app.buttons["المعرض"].waitForExistence(timeout: 5),
                      "ضغط الاستيراد يجب أن يفتح خيار المعرض")
        XCTAssertTrue(app.buttons["الملفات (صور وRAW)"].waitForExistence(timeout: 5),
                      "ضغط الاستيراد يجب أن يفتح خيار الملفات")
        XCTAssertTrue(app.buttons["المعرض"].firstMatch.isHittable,
                      "خيار المعرض يجب أن يكون قابلًا للضغط")
        XCTAssertTrue(app.buttons["الملفات (صور وRAW)"].firstMatch.isHittable,
                      "خيار الملفات يجب أن يكون قابلًا للضغط")
        // الحوار يظهر فقاعة بلا زر إلغاء (آيفون وآيباد في
        // iOS 26): نغلقها بلمس خارجها أعلى الشاشة، لأن لمس
        // أسفلها يقع داخل ورقة الحوار نفسها فلا تُغلق وتبقى
        // منطقة الإغلاق حاجبة لأزرار الشريط (isHittable=false).
        let cancel = app.buttons["إلغاء"].firstMatch
        if cancel.waitForExistence(timeout: 2) {
            cancel.tap()
        } else {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25)).tap()
        }
        let importChoice = app.buttons["المعرض"].firstMatch
        let dialogGone = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"),
            object: importChoice)
        XCTAssertEqual(XCTWaiter().wait(for: [dialogGone], timeout: 5),
                       .completed,
                       "حوار الاستيراد يجب أن يُغلق قبل فحص الشريط")
        XCTAssertGreaterThanOrEqual(importButton.frame.height, 40,
                                    "هدف لمس الاستيراد أصغر من الحد المريح")

        // المشاركة أيقونة ظاهرة على الآيباد، وداخل قائمة الفيض
        // على الآيفون (مكررة في شريط التحديد) حتى يبقى الفرز
        // الذكي ظاهرًا دون فيض الشريط.
        let exportButton = app.descendants(matching: .any)["match-export"].firstMatch
        if exportButton.waitForExistence(timeout: 2) {
            // معطّلة عند غياب التحديد، لكنها ظاهرة داخل حدود الشاشة
            XCTAssertTrue(exportButton.frame.width >= 44 && exportButton.frame.height >= 44)
            XCTAssertLessThanOrEqual(exportButton.frame.maxX, screenMaxX(app) + 1,
                                     "أيقونة المشاركة خارج حدود الشاشة")
        } else {
            let overflow = app.descendants(matching: .any)["match-overflow"].firstMatch
            XCTAssertTrue(overflow.waitForExistence(timeout: 5),
                          "قائمة الفيض يجب أن تظهر على الآيفون")
            // على iOS 18 يبقى isHittable لقائمة الفيض false
            // حتى بعد إغلاق حوار الاستيراد وانتظار 5 ثوانٍ
            // (سجل GitHub: الزر موجود بإطار سليم داخل الشاشة
            // والفحص يفشل باستمرار)، بينما نجح على iOS 26.
            // الإثبات الأقوى من وكيل isHittable: لمس مركز
            // الزر فعليًا كما يفعل المصور وفتح القائمة؛ إن
            // حجبه شيء فعلًا لن تفتح ويفشل الاختبار بحق.
            XCTAssertTrue(overflow.frame.width >= 44
                          && overflow.frame.height >= 44,
                          "هدف لمس قائمة الفيض أصغر من 44")
            XCTAssertTrue(app.frame.contains(
                CGPoint(x: overflow.frame.midX,
                        y: overflow.frame.midY)),
                          "قائمة الفيض داخل حدود الشاشة")
            overflow.coordinate(
                withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            XCTAssertTrue(app.buttons["مشاركة المحدد"].firstMatch
                .waitForExistence(timeout: 5),
                          "مشاركة المحدد يجب أن توجد في قائمة الفيض")
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)).tap()
        }

        // وضع التحديد يظهر شريط الأفعال السفلي (الكل/بريست/أوتو/مشاركة)
        // متى وُجدت صور؛ بلا صور يكون زر التحديد معطّلًا فلا شريط.
        let selectButton = app.descendants(matching: .any)["match-select"].firstMatch
        XCTAssertTrue(selectButton.waitForExistence(timeout: 5))
        XCTAssertTrue(selectButton.isHittable,
                      "زر التحديد يجب أن يكون داخل الشاشة قابلًا للضغط")
        if selectButton.isEnabled {
            selectButton.tap()
            let selectAll = app.descendants(matching: .any)["match-select-all"].firstMatch
            XCTAssertTrue(selectAll.waitForExistence(timeout: 5),
                          "شريط أفعال التحديد يجب أن يظهر")
            // الشريط ينزلق من الأسفل عند تفعيل التحديد،
            // ففحص isHittable اللحظي قد يقع أثناء الحركة.
            // ننتظر قابليته فعلًا بمهلة (نفس التأكيد).
            let selectAllHittable = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "isHittable == true"),
                object: selectAll)
            XCTAssertEqual(XCTWaiter().wait(for: [selectAllHittable],
                                            timeout: 5),
                           .completed,
                           "زر الكل يجب أن يصير قابلًا للضغط")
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
        app.launchArguments = ["-wasla.resetUI"]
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
        app.launchArguments = ["-wasla.resetUI"]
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


    /// شاشة الاستقبال الفوري (المرحلة 04): تفتح من شريط المباراة،
    /// حالة التشغيل وزر البدء ظاهران، ولقطة للفحص البصري.
    func testReceiveScreen() {
        let app = XCUIApplication()
        app.launchArguments = ["-wasla.resetUI"]
        app.launch()
        let receive = app.descendants(matching: .any)["match-receive"].firstMatch
        XCTAssertTrue(receive.waitForExistence(timeout: 10),
                      "زر الاستقبال الفوري يجب أن يظهر في شريط المباراة")
        XCTAssertTrue(receive.isHittable)
        XCTAssertGreaterThanOrEqual(receive.frame.height, 44)
        receive.tap()
        let status = app.descendants(matching: .any)["receive-status"].firstMatch
        XCTAssertTrue(status.waitForExistence(timeout: 5),
                      "حالة الاستقبال يجب أن تظهر")
        let start = app.descendants(matching: .any)["receive-start"].firstMatch
        XCTAssertTrue(start.waitForExistence(timeout: 5),
                      "زر تشغيل الاستقبال يجب أن يظهر")
        attachScreenshot(of: app, name: "05-receive")
    }

    private func attachScreenshot(of app: XCUIApplication, name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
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

extension WaslaUITests {
    /// زر الفرز الذكي (المرحلة 07) في شريط المباراة العلوي:
    /// ظاهر بهدف لمس كافٍ على الآيفون والآيباد، معطّل بصدق
    /// عند خلو الجلسة من الصور.
    func testSmartSortButtonExistsInMatchToolbar() {
        let app = XCUIApplication()
        app.launchArguments = ["-wasla.resetUI"]
        app.launch()
        let button = app.descendants(matching: .any)["match-smart-sort"]
            .firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 10),
                      "زر الفرز الذكي يجب أن يظهر في شريط المباراة")
        XCTAssertTrue(button.isHittable,
                      "زر الفرز الذكي يجب أن يكون داخل الشاشة قابلًا للضغط")
        XCTAssertGreaterThanOrEqual(button.frame.height, 44,
                                    "هدف لمس الفرز الذكي أصغر من 44")
        XCTAssertGreaterThanOrEqual(button.frame.width, 44,
                                    "هدف لمس الفرز الذكي أضيق من 44")
    }
}

extension WaslaUITests {
    /// المرحلة 10: لقطات كل الأقسام ليلي/نهاري × عربي/إنجليزي
    /// عبر وسائط إقلاع، للفحص البصري قبل التسليم.
    func testAppearanceLanguageScreenshots() {
        let combos: [(appearance: String, language: String)] = [
            ("dark", "ar"), ("light", "ar"), ("dark", "en"), ("light", "en"),
        ]
        let sections = ["section-match", "section-shoot", "section-photobooth",
                        "section-camera", "section-settings"]
        for combo in combos {
            let app = XCUIApplication()
            app.launchArguments = ["-wasla.resetUI",
                                   "-wasla.appearance", combo.appearance,
                                   "-wasla.language", combo.language]
            app.launch()
            for section in sections {
                let button = app.buttons[section].firstMatch
                XCTAssertTrue(button.waitForExistence(timeout: 10),
                              "\(section) يجب أن يظهر (\(combo.appearance)/\(combo.language))")
                XCTAssertTrue(button.isHittable, "\(section) قابل للضغط")
                XCTAssertGreaterThanOrEqual(button.frame.height, 44)
                button.tap()
                let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
                attachment.name = "phase10-\(combo.appearance)-\(combo.language)-\(section)"
                attachment.lifetime = .keepAlways
                add(attachment)
            }
            app.terminate()
        }
    }

    /// الإعدادات: مبدّلا المظهر واللغة والإصدار ظاهرون.
    func testSettingsScreen() {
        let app = XCUIApplication()
        app.launchArguments = ["-wasla.resetUI"]
        app.launch()
        let settings = app.buttons["section-settings"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
        XCTAssertTrue(settings.isHittable)
        settings.tap()
        XCTAssertTrue(app.descendants(matching: .any)["settings-appearance"]
            .firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["settings-language"]
            .firstMatch.exists)
        // سطر الإصدار آخر قسم في النموذج: على الآيفون أسفل
        // الشاشة ولا يوجد في الشجرة قبل التمرير إليه.
        let version = app.descendants(matching: .any)["settings-version"]
            .firstMatch
        var attempts = 0
        while !version.isHittable, attempts < 8 {
            app.swipeUp()
            attempts += 1
        }
        XCTAssertTrue(version.exists, "سطر الإصدار يجب أن يوجد")
        XCTAssertTrue(version.isHittable,
                      "سطر الإصدار يجب أن يظهر بعد التمرير")
    }
}

extension WaslaUITests {
    /// شاشة التشخيص من الإعدادات: تصدير ونسخ ومسح وتصفية
    /// ظاهرة بأهداف لمس كافية، ولقطة للفحص البصري.
    func testDiagnosticsScreen() {
        let app = XCUIApplication()
        app.launchArguments = ["-wasla.resetUI"]
        app.launch()
        let settings = app.buttons["section-settings"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
        settings.tap()
        let entry = app.buttons["settings-diagnostics"].firstMatch
        var attempts = 0
        while !entry.isHittable, attempts < 8 {
            app.swipeUp()
            attempts += 1
        }
        XCTAssertTrue(entry.exists, "مدخل التشخيص يجب أن يوجد في الإعدادات")
        XCTAssertGreaterThanOrEqual(entry.frame.height, 44)
        entry.tap()
        for identifier in ["diagnostics-export", "diagnostics-copy",
                           "diagnostics-clear", "diagnostics-close"] {
            let element = app.descendants(matching: .any)[identifier]
                .firstMatch
            XCTAssertTrue(element.waitForExistence(timeout: 5),
                          "\(identifier) يجب أن يظهر في شاشة التشخيص")
            XCTAssertGreaterThanOrEqual(element.frame.height, 44,
                                        "\(identifier) هدف لمسه أصغر من 44")
        }
        attachScreenshot(of: app, name: "06-diagnostics")
        app.buttons["diagnostics-close"].firstMatch.tap()
    }

    /// مكتبة مزروعة بصور فعلية عبر مسار الاستيراد الحقيقي:
    /// شبكة، فتح محرر، رجوع، تحديد الكل، وورقة تعديل وتصدير.
    /// تمرير حتى يصير العنصر قابلًا للضغط: تبويبات آيفون
    /// أفقية أسفل الصورة، وأقسام آيباد عمودية في لوحتها —
    /// دون سحب الصورة نفسها فيتبدل موضعها.
    /// قابل للضغط دون أن يسجّل XCTest فشلًا: فحص isHittable
    /// على عنصر إطاره خارج الشاشة (تبويب لم يُمرَّر إليه بعد
    /// في شريط أفقي) يفشل بذاته «Activation point invalid»
    /// حتى لو كان الزر سليمًا ويُكشف بالتمرير كما يفعل
    /// المصور. نفحص تقاطع الإطار مع الشاشة أولًا.
    private func safelyHittable(_ app: XCUIApplication,
                                _ element: XCUIElement) -> Bool {
        guard element.exists else { return false }
        let frame = element.frame
        guard frame.width > 0, frame.height > 0,
              app.frame.intersects(frame),
              app.frame.contains(CGPoint(x: frame.midX,
                                         y: frame.midY))
        else { return false }
        return element.isHittable
    }

    private func scrollUntilHittable(_ app: XCUIApplication,
                                     _ element: XCUIElement,
                                     attempts: Int = 8) -> Bool {
        for attempt in 0..<attempts {
            if safelyHittable(app, element) { return true }
            // الأشرطة أفقية على الجهازين (آيفون أسفل الصورة،
            // وآيباد داخل اللوحة الجانبية اليمنى). اسحب أفقيًا
            // على ارتفاع الشريط الفعلي من إطار العنصر، وداخل
            // حدود الشريط نفسه لا عبر الشاشة كلها، وباتجاه
            // يكشف العنصر: في RTL اللاحق يسارًا فيُسحب يمينًا.
            let screen = app.frame
            let wide = screen.width > 700
            let stripLeft: CGFloat = wide ? 0.70 : 0.25
            let stripRight: CGFloat = wide ? 0.95 : 0.75
            let stripCenterX = screen.width
                * (stripLeft + stripRight) / 2
            let midY = element.exists
                ? min(max(element.frame.midY / screen.height,
                          0.1), 0.9)
                : 0.62
            let revealLeft = !element.exists
                || element.frame.midX < stripCenterX
            let from = CGVector(dx: revealLeft ? stripLeft
                                               : stripRight,
                                dy: midY)
            let to = CGVector(dx: revealLeft ? stripRight
                                             : stripLeft,
                              dy: midY)
            app.coordinate(withNormalizedOffset: from)
                .press(forDuration: 0.05,
                       thenDragTo: app.coordinate(
                           withNormalizedOffset: to))
            Thread.sleep(forTimeInterval: 0.4)
        }
        return safelyHittable(app, element)
    }

    func testSeededLibraryEditorAndExportSheet() {
        let app = XCUIApplication()
        app.launchArguments = ["-wasla.resetUI", "-wasla.seedDemo"]
        app.launch()
        let photo = app.buttons["match-photo-SEED0001.jpg"].firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 15),
                      "صور البذرة يجب أن تظهر في شبكة المباراة")
        attachScreenshot(of: app, name: "07-library-seeded")
        photo.tap()
        Thread.sleep(forTimeInterval: 2)
        attachScreenshot(of: app, name: "08-editor-opening")
        let back = app.buttons["editor-back"].firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 15),
                      "المحرر يجب أن يفتح بضغطة على الصورة")
        attachScreenshot(of: app, name: "08-editor-seeded")

        // مقارنة قبل/بعد مقسومة: عنوانا الجهتين والمقبض
        // يظهرون، وإغلاقها يزيلهم فلا يبقى «قبل» على المعدلة.
        let compare = app.buttons["editor-before-after"].firstMatch
        XCTAssertTrue(compare.waitForExistence(timeout: 5),
                      "زر قبل/بعد يجب أن يظهر في المحرر")
        compare.tap()
        for identifier in ["editor-compare-before-label",
                           "editor-compare-after-label",
                           "editor-compare-divider"] {
            XCTAssertTrue(
                app.descendants(matching: .any)[identifier]
                    .firstMatch.waitForExistence(timeout: 10),
                "\(identifier) يجب أن يظهر في المقارنة المقسومة")
        }
        attachScreenshot(of: app, name: "08b-editor-compare")
        compare.tap()
        XCTAssertFalse(
            app.descendants(matching: .any)[
                "editor-compare-before-label"].firstMatch.exists,
            "عنوان قبل يجب أن يختفي بعد إغلاق المقارنة")

        // المنزلق يتحرك بسحب فعلي وتتغير قيمته: عيب v7 على
        // الجهاز (المنزلقات لا تتحرك) لم يكشفه ضغط الأقسام.
        let lightTab = app.buttons["editor-section-light"].firstMatch
        XCTAssertTrue(scrollUntilHittable(app, lightTab),
                      "قسم الإضاءة يجب أن يُفتح")
        // آيباد: القسم أكورديون مفتوح ابتداءً، وضغطه يطويه
        // فيختفي المنزلق. يُضغط فقط إن كان مطويًا فعلًا
        // (قيمته «مطوي»)؛ آيفون تبويب بلا قيمة فيُضغط دائمًا.
        if (lightTab.value as? String) != "مفتوح" {
            lightTab.tap()
        }
        let slider = app.descendants(matching: .any)["editor-slider"]
            .firstMatch
        XCTAssertTrue(slider.waitForExistence(timeout: 5),
                      "منزلق التعريض يجب أن يظهر")
        // عنصر المنزلق هو المسار نفسه بارتفاع 44: كان
        // إطاره يتمدد إلى 89 فمنتصفه فوق المسار والسحب
        // يمر بلا أثر.
        XCTAssertEqual((slider.frame.height * 1000).rounded() / 1000, 44, accuracy: 1,
                       "إطار المنزلق يجب أن يكون ارتفاع المسار "
                       + "44 (الفعلي: \(slider.frame))")
        let valueBefore = slider.value as? String ?? ""
        let canvasBefore = try? canvasPixels(app)
        // سحب بإصبع من نقطة بعيدة عن المقبض (المقبض عند
        // المنتصف لقيمة صفر) على المسار نفسه إلى قرب
        // الطرف: لمس أي نقطة بصف السلايدر يحرّكه، لا
        // المقبض وحده. بسرعة بطيئة كما إصبع المصور.
        let dragStart = slider.coordinate(
            withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5))
        let dragEnd = slider.coordinate(
            withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5))
        dragStart.press(forDuration: 0.1, thenDragTo: dragEnd,
                        withVelocity: XCUIGestureVelocity(rawValue: 70),
                        thenHoldForDuration: 0.6)
        // قيمة إمكانية الوصول تتحدث بعد إعادة الرسم: انتظار
        // تغيّرها فعليًا بدل قراءة لحظية قد تسبق التحديث.
        let changed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value != %@", valueBefore),
            object: slider)
        _ = XCTWaiter.wait(for: [changed], timeout: 5)
        let valueAfter = slider.value as? String ?? ""
        // تشخيص عند الفشل: إطار المنزلق فعليًا ونص القيمة
        // الظاهر فوقه، لتمييز لمس لا يصل من قيمة لا تُكتب.
        let valueLabel = app.descendants(matching: .any)[
            "editor-slider-value"].firstMatch
        XCTAssertNotEqual(valueBefore, valueAfter,
                          "سحب المنزلق يجب أن يغيّر قيمته "
                          + "(قبل: \(valueBefore)، بعد: \(valueAfter)، "
                          + "إطار المنزلق: \(slider.frame)، "
                          + "نص القيمة: \(valueLabel.label))")
        XCTAssertNotEqual(valueLabel.label, valueBefore,
                          "نص قيمة المنزلق الظاهر يجب أن يتغير "
                          + "مع السحب (النص: \(valueLabel.label))")
        // Only frames committed by the live renderer before touch-up count.
        let live = app.descendants(matching: .any)["editor-live-frames-ready"].firstMatch
        XCTAssertTrue(live.waitForExistence(timeout: 3), "يجب رسم أكثر من معاينة أثناء السحب قبل رفع الإصبع")
        let canvasAfter = try? canvasPixels(app)
        XCTAssertTrue(canvasBefore != nil && canvasAfter != nil && canvasBefore != canvasAfter)
        attachScreenshot(of: app, name: "08b2-editor-slider-dragged")
        if app.frame.width >= 700 {
            XCUIDevice.shared.orientation = .landscapeLeft
            defer { XCUIDevice.shared.orientation = .portrait }
            XCTAssertTrue(slider.waitForExistence(timeout: 5))
            let landscape = XCUIScreen.main.screenshot()
            let attachment = XCTAttachment(screenshot: landscape)
            attachment.name = "08b2-studio-landscape"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        // قسم آخر يُضغط ويغيّر المنزلق المعروض (الحرارة)
        let colorTab = app.buttons["editor-section-color"].firstMatch
        XCTAssertTrue(scrollUntilHittable(app, colorTab),
                      "قسم اللون يجب أن يُفتح")
        colorTab.tap()
        XCTAssertTrue(
            app.buttons["editor-subtab-temperature"].firstMatch
                .waitForExistence(timeout: 5),
            "ضغط قسم اللون يجب أن يعرض تبويب الحرارة")

        let mixer = app.buttons["editor-subtab-hsl"].firstMatch
        XCTAssertTrue(mixer.waitForExistence(timeout: 5))
        mixer.tap()
        XCTAssertTrue(app.buttons["editor-hsl-channel-red"].firstMatch.waitForExistence(timeout: 5))
        attachScreenshot(of: app, name: "08b3-studio-mixer")
        // كل قسم يُفتح ويُلتقط: أقسام بأيقونات وتبويبات فرعية
        // بمنزلق واحد كما لايت روم، بلا زر ميت.
        for key in ["light", "color", "effects", "detail",
                    "optics", "curve"] {
            let tab = app.buttons["editor-section-\(key)"].firstMatch
            _ = tab.waitForExistence(timeout: 5)
            let ready = scrollUntilHittable(app, tab)
            XCTAssertTrue(ready, "قسم \(key) يجب أن يُفتح")
            if ready {
                tab.tap()
                Thread.sleep(forTimeInterval: 0.5)
                attachScreenshot(of: app, name: "08c-editor-\(key)")
            }
        }
        // البصريات بمفتاحين مفعّلين يعملان
        let opticsTab = app.buttons["editor-section-optics"].firstMatch
        if scrollUntilHittable(app, opticsTab) {
            opticsTab.tap()
            for identifier in ["editor-remove-chromatic",
                               "editor-lens-correction"] {
                let toggle = app.switches[identifier].firstMatch
                XCTAssertTrue(toggle.waitForExistence(timeout: 5),
                              "\(identifier) يجب أن يظهر")
                XCTAssertTrue(toggle.isEnabled)
                toggle.tap()
            }
            attachScreenshot(of: app, name: "08d-editor-optics-on")
        }
        // القص: تدوير وقلب أفقي وعمودي قابلة للضغط فعليًا
        let cropTool = app.buttons["قص"].firstMatch
        XCTAssertTrue(cropTool.waitForExistence(timeout: 5)
                      && cropTool.isHittable,
                      "أداة القص يجب أن تُفتح")
        cropTool.tap()
        for identifier in ["editor-crop-rotate",
                           "editor-crop-flip-horizontal",
                           "editor-crop-flip-vertical"] {
            let button = app.buttons[identifier].firstMatch
            var ready = button.waitForExistence(timeout: 5)
                && button.isHittable
            for _ in 0..<3 where !ready {
                app.swipeUp()
                ready = button.exists && button.isHittable
            }
            XCTAssertTrue(ready, "\(identifier) يجب أن يكون قابلًا للضغط")
            if ready { button.tap() }
        }
        attachScreenshot(of: app, name: "08e-editor-crop-geometry")
        // تكبير بنقر مزدوج وعودة واضحة للملاءمة
        app.coordinate(withNormalizedOffset:
            CGVector(dx: 0.5, dy: 0.3)).doubleTap()
        let fit = app.buttons["editor-zoom-fit"].firstMatch
        XCTAssertTrue(fit.waitForExistence(timeout: 5),
                      "زر الملاءمة يجب أن يظهر بعد التكبير")
        attachScreenshot(of: app, name: "08f-editor-zoomed")
        if fit.exists && fit.isHittable { fit.tap() }
        let editTool = app.buttons["تعديل"].firstMatch
        if editTool.exists && editTool.isHittable { editTool.tap() }

        // النويز التلقائي يعمل دائمًا: قسم إزالة النويز وزر
        // تطبيقه مفعّل (ISO أو تحليل صورة) لا معطّل.
        let noiseTab = app.buttons["editor-section-noise"].firstMatch
        _ = noiseTab.waitForExistence(timeout: 5)
        let noiseTabReady = scrollUntilHittable(app, noiseTab)
        XCTAssertTrue(noiseTabReady, "قسم إزالة النويز يجب أن يُفتح")
        if noiseTabReady {
            noiseTab.tap()
            let applyNoise = app.descendants(matching: .any)[
                "editor-noise-suggested"].firstMatch
            XCTAssertTrue(applyNoise.waitForExistence(timeout: 10),
                          "زر تطبيق النويز التلقائي يجب أن يظهر")
            XCTAssertTrue(applyNoise.isEnabled,
                          "زر النويز التلقائي مفعّل دائمًا")
            // نويز AI المحلي خيار واضح جنب التقليدي ومفعّل
            // (النموذج مدمج في التطبيق، بلا شبكة)
            let aiNoise = app.descendants(matching: .any)[
                "editor-noise-ai"].firstMatch
            XCTAssertTrue(aiNoise.waitForExistence(timeout: 5),
                          "مفتاح نويز AI يجب أن يظهر في قسم النويز")
            XCTAssertTrue(aiNoise.isEnabled,
                          "نويز AI مفعّل لأن النموذج مدمج")
            attachScreenshot(of: app, name: "08g-editor-ai-noise")
        }
        back.tap()
        XCTAssertTrue(photo.waitForExistence(timeout: 10),
                      "الرجوع من المحرر يعيد الشبكة")

        // تمرير الشبكة: سحب لأعلى ولأسفل يبقي الشبكة حية
        // والصور قابلة للوصول (لا تعليق ولا اختفاء).
        app.swipeUp()
        app.swipeDown()
        XCTAssertTrue(photo.waitForExistence(timeout: 10),
                      "الشبكة تبقى عاملة بعد التمرير")

        let select = app.descendants(matching: .any)["match-select"]
            .firstMatch
        XCTAssertTrue(select.waitForExistence(timeout: 5))
        XCTAssertTrue(select.isEnabled, "التحديد مفعّل مع وجود صور")
        select.tap()
        let selectAll = app.descendants(matching: .any)["match-select-all"]
            .firstMatch
        XCTAssertTrue(selectAll.waitForExistence(timeout: 5))
        selectAll.tap()
        // تعديل تلقائي للكل واضح في شريط التحديد ومفعّل
        let autoAll = app.descendants(matching: .any)["match-auto-all"]
            .firstMatch
        XCTAssertTrue(autoAll.waitForExistence(timeout: 5),
                      "زر تعديل تلقائي للكل يجب أن يظهر في شريط التحديد")
        XCTAssertTrue(autoAll.isHittable)
        XCTAssertTrue(autoAll.isEnabled)
        let editExport = app.descendants(matching: .any)["match-edit-export"]
            .firstMatch
        XCTAssertTrue(editExport.waitForExistence(timeout: 5),
                      "زر تعديل وتصدير الجماعي يجب أن يظهر بعد التحديد")
        XCTAssertTrue(editExport.isHittable)
        editExport.tap()
        // ورقة التصدير: قالب وتنفيذ ظاهر أو زر إغلاق/إلغاء
        let deadline = Date().addingTimeInterval(8)
        var sheetVisible = false
        while Date() < deadline, !sheetVisible {
            sheetVisible = app.staticTexts["قالب التصدير"].firstMatch.exists
                || app.buttons["إلغاء"].firstMatch.exists
            if !sheetVisible {
                Thread.sleep(forTimeInterval: 0.3)
            }
        }
        XCTAssertTrue(sheetVisible, "ورقة تعديل وتصدير يجب أن تفتح")
        attachScreenshot(of: app, name: "09-export-sheet")
    }

    /// أفقي: كل الأقسام تُفتح وتلتقط بلا انكسار تنقل.
    func testLandscapeSectionScreenshots() {
        let app = XCUIApplication()
        app.launchArguments = ["-wasla.resetUI", "-wasla.seedDemo"]
        app.launch()
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        for section in ["section-match", "section-shoot",
                        "section-photobooth", "section-camera",
                        "section-settings"] {
            let button = app.buttons[section].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 10),
                          "\(section) أفقيًا يجب أن يظهر")
            XCTAssertTrue(button.isHittable, "\(section) أفقيًا قابل للضغط")
            button.tap()
            Thread.sleep(forTimeInterval: 0.6)
            attachScreenshot(of: app, name: "landscape-\(section)")
        }
    }

    /// استعادة حالة الواجهة والجلسة بعد إنهاء التطبيق وإعادة فتحه.
    func testRelaunchRestoresSectionAndSeededSession() {
        let app = XCUIApplication()
        app.launchArguments = ["-wasla.resetUI", "-wasla.seedDemo"]
        app.launch()
        let photo = app.buttons["match-photo-SEED0001.jpg"].firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 15))
        app.buttons["section-camera"].firstMatch.tap()
        XCTAssertTrue(app.descendants(matching: .any)["camera-status"]
            .firstMatch.waitForExistence(timeout: 5))
        app.terminate()
        // بلا resetUI: آخر قسم والجلسة المزروعة يجب أن يبقيا
        app.launchArguments = ["-wasla.seedDemo"]
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["camera-status"]
            .firstMatch.waitForExistence(timeout: 10),
                      "آخر قسم يجب أن يُستعاد بعد إعادة الإطلاق")
        app.buttons["section-match"].firstMatch.tap()
        XCTAssertTrue(photo.waitForExistence(timeout: 10),
                      "جلسة الصور يجب أن تبقى بعد إعادة الإطلاق")
    }
}

extension WaslaUITests {
    // Compare actual canvas pixels, excluding the badges and the histogram.
    private func canvasPixels(_ app: XCUIApplication) throws -> Data {
        let area = app.descendants(matching: .any)["editor-image-area"].firstMatch
        let image = try XCTUnwrap(area.screenshot().image.cgImage)
        let rect = CGRect(x: CGFloat(image.width) * 0.12, y: CGFloat(image.height) * 0.19,
                          width: CGFloat(image.width) * 0.76, height: CGFloat(image.height) * 0.62)
        let core = try XCTUnwrap(image.cropping(to: rect.integral))
        return try XCTUnwrap(UIImage(cgImage: core).pngData())
    }

    func testOneTapAutoAndLighting() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-wasla.resetUI", "-wasla.seedDemo", "-wasla.resetChart", "-wasla.language", "ar"]
        app.launch()
        let cell = app.buttons["match-photo-SEED0002.jpg"].firstMatch
        XCTAssertTrue(cell.waitForExistence(timeout: 15))
        cell.tap()
        let auto = app.buttons["editor-auto"].firstMatch
        XCTAssertTrue(auto.waitForExistence(timeout: 12))
        XCTAssertTrue(auto.isHittable)
        XCTAssertGreaterThanOrEqual(auto.frame.height, 44)
        let before = try canvasPixels(app)
        let exposure = app.sliders["editor-slider"].firstMatch
        let initial = exposure.value as? String
        auto.tap()
        func waitFor(_ element: XCUIElement, _ condition: String) {
            let predicate = NSPredicate(format: condition)
            let expectation = XCTNSPredicateExpectation(predicate: predicate, object: element)
            XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 20), .completed)
        }
        waitFor(auto, "value == 'applied'")
        XCTAssertNotEqual(initial, exposure.value as? String)
        func changedCanvas(from previous: Data) throws -> Data {
            let limit = Date().addingTimeInterval(4)
            var pixels = try canvasPixels(app)
            while pixels == previous && Date() < limit {
                Thread.sleep(forTimeInterval: 0.12)
                pixels = try canvasPixels(app)
            }
            return pixels
        }
        let adjusted = try changedCanvas(from: before)
        XCTAssertTrue(before != adjusted)
        attachScreenshot(of: app, name: "auto-applied")
        app.buttons["editor-undo"].firstMatch.tap()
        XCTAssertEqual(initial, exposure.value as? String)
        app.buttons["أنماط"].firstMatch.tap()
        var last = try canvasPixels(app)
        for name in ["night","morning","afternoon","sunset","cool","warm"] {
            let button = app.buttons["lighting-" + name].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 5))
            XCTAssertTrue(button.isHittable, name)
            button.tap()
            waitFor(button, "selected == true")
            let pixels = try changedCanvas(from: last)
            XCTAssertTrue(pixels != last, name)
            last = pixels
            attachScreenshot(of: app, name: "lighting-" + name)
        }
    }

    func testAutoSelectionUndo() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-wasla.resetUI", "-wasla.seedDemo", "-wasla.language", "ar"]
        app.launch()
        let select = app.buttons["match-select"].firstMatch
        XCTAssertTrue(select.waitForExistence(timeout: 15))
        select.tap()
        app.buttons["match-select-all"].firstMatch.tap()
        let action = app.buttons["match-auto-all"].firstMatch
        XCTAssertTrue(action.waitForExistence(timeout: 6))
        action.tap()
        let undo = app.buttons["match-undo-auto"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: 120))
        XCTAssertTrue(undo.label.contains("18"), undo.label)
        attachScreenshot(of: app, name: "auto-selection")
        undo.tap()
        let done = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: action)
        XCTAssertEqual(XCTWaiter.wait(for: [done], timeout: 120), .completed)
        XCTAssertFalse(undo.exists)
    }

    func testExposureAndMixerMatrix() throws {
        defer { XCUIDevice.shared.orientation = .portrait }
        for lang in ["ar", "en"] {
            for mode in ["dark", "light"] {
                let app = XCUIApplication()
                app.launchArguments = ["-wasla.resetUI", "-wasla.seedDemo", "-wasla.resetChart", "-wasla.language", lang,
                                       "-wasla.appearance", mode]
                app.launch()
                let cell = app.buttons["match-photo-SEED0002.jpg"].firstMatch
                XCTAssertTrue(cell.waitForExistence(timeout: 15))
                cell.tap()
                XCTAssertTrue(app.buttons["editor-back"].firstMatch.waitForExistence(timeout: 12))
                for orientation in [UIDeviceOrientation.portrait, .landscapeLeft] {
                    XCUIDevice.shared.orientation = orientation
                    let tag = "gate-\(lang)-\(mode)-\(orientation.rawValue)"
                    let area = app.descendants(matching: .any)["editor-image-area"].firstMatch
                    let rotated = NSPredicate { _, _ in
                        (app.frame.width > app.frame.height) == (orientation == .landscapeLeft)
                    }
                    let settled = XCTNSPredicateExpectation(predicate: rotated, object: app)
                    XCTAssertEqual(XCTWaiter.wait(for: [settled], timeout: 6), .completed, tag)
                    XCTAssertTrue(area.exists)
                    let light = app.buttons["editor-section-light"].firstMatch
                    XCTAssertTrue(light.waitForExistence(timeout: 4))
                    light.tap()
                    let slider = app.sliders["editor-slider"].firstMatch
                    XCTAssertTrue(slider.waitForExistence(timeout: 5))
                    XCTAssertTrue(slider.isHittable)
                    XCTAssertGreaterThanOrEqual((slider.frame.height * 1000).rounded() / 1000, 44)
                    XCTAssertGreaterThanOrEqual((slider.frame.width * 1000).rounded() / 1000, 44)
                    XCTAssertEqual(slider.label, lang == "ar" ? "التعريض" : "Exposure", tag)
                    let before = try canvasPixels(app)
                    let value = slider.value as? String
                    let end: CGFloat = orientation == .portrait ? 0.77 : 0.18
                    slider.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.5))
                        .press(forDuration: 0.15, thenDragTo: slider.coordinate(
                            withNormalizedOffset: CGVector(dx: end, dy: 0.5)),
                            withVelocity: XCUIGestureVelocity(rawValue: 55), thenHoldForDuration: 0.6)
                    XCTAssertNotEqual(slider.value as? String, value)
                    attachScreenshot(of: app, name: tag + "-after-drag")
                    XCTAssertTrue(app.descendants(matching: .any)["editor-live-frames-ready"].firstMatch.waitForExistence(timeout: 4), tag)
                    let after = try canvasPixels(app)
                    XCTAssertTrue(before != after, "No change to center pixels \(tag)")

                    app.buttons["editor-section-color"].firstMatch.tap()
                    app.buttons["editor-subtab-hsl"].firstMatch.tap()
                    let orange = app.buttons["editor-hsl-channel-orange"].firstMatch
                    XCTAssertTrue(orange.waitForExistence(timeout: 5))
                    orange.tap()
                    XCTAssertTrue(orange.isSelected)
                    attachScreenshot(of: app, name: tag + "-mixer")
                }
                app.buttons["editor-back"].firstMatch.tap()
                app.terminate()
                XCUIDevice.shared.orientation = .portrait
            }
        }
    }

    /// بناء تشخيصي 17 (توسيع 16 بقرار الفريق بعد #113):
    /// التسلسل الأول Exposure ثم Contrast ثم Highlights عشر
    /// مرات، ثم Color Grading ثم Shadows ثم Strength عشر
    /// مرات، على كل محاكي وبنفس شروط السحب الأصلية. يرفق
    /// سجل الإيماءة المترابط لكل سحبة حتى عند غياب مؤشر
    /// الجاهزية؛ لا يفرض نجاح المؤشر، بل وجود السجل
    /// وسلامته وتغيّر القيمة، ويطبع النتيجة للتصنيف.
    func testDiagSequences10() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-wasla.resetUI", "-wasla.seedDemo", "-wasla.resetChart", "-wasla.language", "en", "-wasla.appearance", "dark"]
        app.launch()
        defer { app.terminate() }
        let cell = app.buttons["match-photo-SEED0002.jpg"].firstMatch
        XCTAssertTrue(cell.waitForExistence(timeout: 15))
        cell.tap()
        XCTAssertTrue(app.buttons["editor-back"].firstMatch.waitForExistence(timeout: 12))
        let light = app.buttons["editor-section-light"].firstMatch
        XCTAssertTrue(light.waitForExistence(timeout: 5))
        light.tap()

        func dragAndCollect(_ label: String, iteration: Int, toHigh: Bool) throws {
            let slider = app.sliders.matching(NSPredicate(format: "label == %@", label)).firstMatch
            XCTAssertTrue(slider.waitForExistence(timeout: 5), label)
            let panel = app.scrollViews.containing(.slider, identifier: "editor-slider").firstMatch
            for _ in 0..<6 {
                if safelyHittable(app, slider) && (!panel.exists || panel.frame.insetBy(dx: -1, dy: -1).contains(slider.frame)) { break }
                guard panel.exists else { break }
                let up = slider.frame.midY > panel.frame.midY
                panel.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: up ? 0.80 : 0.20))
                    .press(forDuration: 0.05, thenDragTo: panel.coordinate(withNormalizedOffset:
                        CGVector(dx: 0.08, dy: up ? 0.31 : 0.69)), withVelocity: .slow, thenHoldForDuration: 0.15)
            }
            XCTAssertTrue(safelyHittable(app, slider), label)
            let old = try XCTUnwrap(slider.value as? String)
            let diag = app.descendants(matching: .any)["editor-diag-log"].firstMatch
            let oldLog = diag.value as? String ?? ""
            let target: CGFloat = toHigh ? 0.78 : 0.22
            slider.coordinate(withNormalizedOffset: CGVector(dx: toHigh ? 0.19 : 0.81, dy: 0.50))
                .press(forDuration: 0.12, thenDragTo: slider.coordinate(withNormalizedOffset: CGVector(dx: target, dy: 0.50)),
                       withVelocity: XCUIGestureVelocity(rawValue: 70), thenHoldForDuration: 0.55)
            XCTAssertNotEqual(old, slider.value as? String, label)
            let ready = app.descendants(matching: .any)["editor-live-frames-ready"].firstMatch
                .waitForExistence(timeout: 3)
            // السجل يُختم عند انتهاء السحب؛ انتظر تغيّره عن السابق.
            var log = diag.value as? String ?? ""
            let deadline = Date().addingTimeInterval(5)
            while (log == oldLog || !log.contains("DIAG16")) && Date() < deadline {
                Thread.sleep(forTimeInterval: 0.2)
                log = diag.value as? String ?? ""
            }
            let tag = "diag17-\(iteration)-\(label == "Strength" ? "ShadowsStrength" : label)"
            let attachment = XCTAttachment(string: log)
            attachment.name = tag
            attachment.lifetime = .keepAlways
            add(attachment)
            print("DIAG16_RESULT iter=\(iteration) label=\(label == "Strength" ? "ShadowsStrength" : label) readiness=\(ready)")
            for line in log.split(separator: "\n") {
                print("DIAG16_LOG \(tag) \(line)")
            }
            XCTAssertTrue(log.contains("DIAG16 gesture="), tag)
            XCTAssertTrue(log.contains(" end counter="), tag)
        }

        for iteration in 1...10 {
            try dragAndCollect("Exposure", iteration: iteration, toHigh: iteration % 2 == 1)
            try dragAndCollect("Contrast", iteration: iteration, toHigh: iteration % 2 == 1)
            try dragAndCollect("Highlights", iteration: iteration, toHigh: iteration % 2 == 1)
        }
        func choose(_ id: String) {
            let button = app.buttons[id].firstMatch
            XCTAssertTrue(scrollUntilHittable(app, button), id)
            button.tap()
        }
        choose("editor-section-color")
        choose("editor-subtab-grading")
        for iteration in 1...10 {
            choose("editor-zone-shadows")
            try dragAndCollect("Strength", iteration: iteration, toHigh: iteration % 2 == 1)
        }
    }

    func testStudioSliderDrags() throws { try checkSliders("studio") }
    func testMixerDrags() throws { try checkSliders("mixer") }
    func testGradingDrags() throws { try checkSliders("grading") }
    func testLinearMaskDrags() throws { try checkSliders("linear") }
    func testRadialMaskDrags() throws { try checkSliders("radial") }
    func testAIAndGeometryDrags() throws { try checkSliders("geometry") }

    private func checkSliders(_ group: String) throws {
        let app = XCUIApplication()
        app.launchArguments = ["-wasla.resetUI", "-wasla.seedDemo", "-wasla.resetChart", "-wasla.language", "en", "-wasla.appearance", "dark"]
        app.launch()
        defer { app.terminate() }
        let cell = app.buttons["match-photo-SEED0002.jpg"].firstMatch
        XCTAssertTrue(cell.waitForExistence(timeout: 15))
        cell.tap()
        XCTAssertTrue(app.buttons["editor-back"].firstMatch.waitForExistence(timeout: 12))
        func choose(_ id: String) {
            let button = app.buttons[id].firstMatch
            XCTAssertTrue(scrollUntilHittable(app, button), id)
            XCTAssertGreaterThanOrEqual(button.frame.height + 0.000000001, 44, id)
            XCTAssertGreaterThanOrEqual(button.frame.width + 0.000000001, 44, id)
            button.tap()
        }
        func drag(_ label: String, _ tag: String) throws {
            let slider = app.sliders.matching(NSPredicate(format: "label == %@", label)).firstMatch
            XCTAssertTrue(slider.waitForExistence(timeout: 4), tag)
            let panel = app.scrollViews.containing(.slider, identifier: "editor-slider").firstMatch
            for _ in 0..<6 {
                if safelyHittable(app, slider) && (!panel.exists || panel.frame.insetBy(dx: -1, dy: -1).contains(slider.frame)) { break }
                guard panel.exists else { break }
                let up = slider.frame.midY > panel.frame.midY
                panel.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: up ? 0.80 : 0.20))
                    .press(forDuration: 0.05, thenDragTo: panel.coordinate(withNormalizedOffset:
                        CGVector(dx: 0.08, dy: up ? 0.31 : 0.69)), withVelocity: .slow, thenHoldForDuration: 0.15)
            }
            XCTAssertTrue(safelyHittable(app, slider), tag)
            XCTAssertGreaterThanOrEqual((slider.frame.height * 1000).rounded() / 1000, 44, tag)
            XCTAssertGreaterThanOrEqual((slider.frame.width * 1000).rounded() / 1000, 44, tag)
            let old = try XCTUnwrap(slider.value as? String)
            let pixels = try canvasPixels(app)
            let target: CGFloat = (label.hasPrefix("Start") || label == "AI strength") ? 0.23 : 0.78
            slider.coordinate(withNormalizedOffset: CGVector(dx: target < 0.5 ? 0.79 : 0.19, dy: 0.50))
                .press(forDuration: 0.12, thenDragTo: slider.coordinate(withNormalizedOffset: CGVector(dx: target, dy: 0.50)),
                       withVelocity: XCUIGestureVelocity(rawValue: 70), thenHoldForDuration: 0.55)
            attachScreenshot(of: app, name: "studio-" + tag)
            XCTAssertNotEqual(old, slider.value as? String, tag)
            // بناء تشخيصي 18 (قرار الفريق بعد #114): العطل لم
            // يتكرر في التسلسل المعزول، فنلتقطه داخل الاختبارين
            // الأصليين studio/grading دون تغيير تسلسلهما أو
            // إيماءاتهما أو مهلة الجاهزية أو تأكيداتهما. نقيس
            // الانتظار الأصلي أولًا، ثم نستخرج سجل الإيماءة
            // المحفوظ ونطبعه قبل التأكيد الذي يوقف الاختبار،
            // حتى تصل الأدلة حتى عند فشل الجاهزية.
            let ready = app.descendants(matching: .any)["editor-live-frames-ready"].firstMatch.waitForExistence(timeout: 3)
            if group == "studio" || group == "grading" {
                let diag = app.descendants(matching: .any)["editor-diag-log"].firstMatch
                var log = diag.value as? String ?? ""
                let deadline = Date().addingTimeInterval(5)
                while !(log.contains("DIAG16 gesture=") && log.contains(" end counter=")) && Date() < deadline {
                    Thread.sleep(forTimeInterval: 0.2)
                    log = diag.value as? String ?? ""
                }
                let diagTag = "diag18-\(group)-\(tag)"
                let attachment = XCTAttachment(string: log)
                attachment.name = diagTag
                attachment.lifetime = .keepAlways
                add(attachment)
                print("DIAG18_RESULT group=\(group) tag=\(tag) label=\(label) device=\(UIDevice.current.model) os=\(UIDevice.current.systemVersion) readiness=\(ready)")
                for line in log.split(separator: "\n") {
                    print("DIAG16_LOG \(diagTag) \(line)")
                }
            }
            XCTAssertTrue(ready, tag)
            let after = try canvasPixels(app)
            XCTAssertTrue(pixels != after, tag)
        }
        if group == "mixer" {
            choose("editor-section-color")
            choose("editor-subtab-hsl")
            for channel in ["red", "orange", "yellow", "green", "aqua", "blue", "purple", "magenta"] {
                let id = "editor-hsl-channel-" + channel
                choose(id)
                XCTAssertTrue(app.buttons[id].firstMatch.isSelected)
                for label in ["Hue", "Saturation", "Luminance"] { try drag(label, channel + "-" + label) }
            }
            return
        }
        if group == "grading" {
            choose("editor-section-color")
            choose("editor-subtab-grading")
            for zone in ["shadows", "midtones", "highlights"] {
                choose("editor-zone-" + zone)
                for label in ["Strength", "Hue"] { try drag(label, zone + "-" + label) }
                if zone == "shadows" { try drag("Balance", "balance") }
            }
            return
        }
        if group == "geometry" {
            choose("Crop")
            try drag("Straighten", "straighten")
            choose("Edit")
            choose("editor-section-noise")
            let toggle = app.switches["editor-noise-ai"].firstMatch
            XCTAssertTrue(toggle.waitForExistence(timeout: 5))
            toggle.tap()
            let strength = app.sliders.matching(NSPredicate(format: "label == %@", "AI strength")).firstMatch
            XCTAssertTrue(strength.waitForExistence(timeout: 120))
            try drag("AI strength", "AI-strength")
            toggle.tap()
            return
        }
        if group == "linear" || group == "radial" {
            choose("Masks")
            choose("editor-mask-add-" + group)
            for label in ["Exposure","Shadows","Clarity","Saturation","Denoise"] {
                try drag(label, group + "-" + label)
            }
            let shape = app.buttons["editor-page-0-2"].firstMatch
            if !shape.isHittable {
                app.scrollViews.containing(.slider, identifier: "editor-slider").firstMatch.swipeDown()
            }
            shape.tap()
            let geometry = group == "linear" ? ["Softness","Start X","Start Y","End X","End Y"]
                                             : ["Feather","Radius X","Radius Y","Center X","Center Y"]
            for label in geometry { try drag(label, group + "-" + label) }
            return
        }
        for (key, labels) in [("light", ["Exposure","Contrast","Highlights","Shadows","Whites","Blacks"]),
                              ("color", ["Temp","Tint","Vibrance","Saturation"]),
                              ("effects", ["Texture","Clarity","Dehaze","Vignette"])] {
            choose("editor-section-" + key)
            for label in labels { try drag(label, key + "-" + label) }
        }
        choose("editor-section-detail")
        try drag("Sharpen", "sharpness")
        choose("editor-section-noise")
        try drag("Luminance", "noise-luminance")
        choose("editor-subtab-noise-color")
        try drag("Color", "noise-color")
        choose("editor-subtab-noise-detail")
        try drag("Detail", "noise-detail")
    }
}
