import XCTest
import UIKit
import ImageIO
@testable import Wasla

/// اختبارات المرحلة 05: منحنى نويز ISO، اختيار مسار RAW/JPEG،
/// تحقق الأبعاد، النويز الجماعي، وتوافق وصفات ما قبل المرحلة.
/// قيم ISO الحقيقية من عيّنة المستخدم (wasla-testdata: CR2 من
/// EOS-1D X Mark II وEOS 5D Mark IV، ISO 250–6400).
final class RawNoiseTests: XCTestCase {

    // MARK: - منحنى قوة ISO

    func testNoiseCurveAnchorsAndMonotonicity() throws {
        let at100 = try XCTUnwrap(NoiseCurve.suggested(iso: 100))
        XCTAssertEqual(at100.luminance, 5, accuracy: 0.01)
        XCTAssertEqual(at100.color, 10, accuracy: 0.01)
        let at6400 = try XCTUnwrap(NoiseCurve.suggested(iso: 6400))
        XCTAssertEqual(at6400.luminance, 58, accuracy: 0.01)
        XCTAssertEqual(at6400.color, 55, accuracy: 0.01)

        // رتابة صارمة عبر مدى العيّنة الحقيقية وما فوقها
        let isos = [100, 250, 400, 800, 1600, 2000, 2500, 3200,
                    6400, 12800, 25600, 51200]
        var previous: NoiseCurve.Suggestion?
        for iso in isos {
            let current = try XCTUnwrap(NoiseCurve.suggested(iso: iso))
            if let previous {
                XCTAssertGreaterThan(current.luminance, previous.luminance,
                                     "ISO \(iso) يجب أن يقوى عن سابقه")
                XCTAssertGreaterThanOrEqual(current.color, previous.color)
                XCTAssertLessThanOrEqual(current.detail, previous.detail,
                                         "حفظ التفاصيل ينخفض مع ISO")
            }
            XCTAssertTrue((0...100).contains(current.luminance))
            XCTAssertTrue((0...100).contains(current.color))
            XCTAssertTrue((0...100).contains(current.detail))
            previous = current
        }
    }

    func testNoiseCurveRealSampleISOs() throws {
        // ISO ملفات العيّنة العشرة الحقيقية كما في EXIFها
        let sampleISOs = [250, 400, 1600, 2000, 2500, 2500, 2500,
                          3200, 3200, 6400]
        for iso in sampleISOs {
            let suggestion = try XCTUnwrap(
                NoiseCurve.suggested(iso: iso),
                "ISO \(iso) من العيّنة يجب أن له اقتراح")
            XCTAssertGreaterThan(suggestion.luminance, 0)
        }
        // أعلى العيّنة أقوى بوضوح من أدناها، دون مبالغة تمسح التفاصيل
        let low = try XCTUnwrap(NoiseCurve.suggested(iso: 250))
        let high = try XCTUnwrap(NoiseCurve.suggested(iso: 6400))
        XCTAssertGreaterThan(high.luminance, low.luminance + 40)
        XCTAssertLessThan(high.luminance, 75)
    }

    func testNoiseCurveUnknownISOIsHonestNil() {
        XCTAssertNil(NoiseCurve.suggested(iso: nil))
        XCTAssertNil(NoiseCurve.suggested(iso: 0))
        XCTAssertNil(NoiseCurve.suggested(iso: -100))
        // فوق آخر نقطة ارتكاز يُثبّت لا ينفجر
        XCTAssertEqual(NoiseCurve.suggested(iso: 409600)?.luminance,
                       NoiseCurve.suggested(iso: 51200)?.luminance)
    }

    // MARK: - اختيار مسار RAW / JPEG

    func testRawPathDecisionMatrix() {
        // RAW مدعوم مع أصل: فك الأصل كامل الدقة
        XCTAssertEqual(RawPathDecision.decide(
            format: "CR2", hasOriginal: true,
            systemSupportsRaw: true, hasPreview: true), .rawOriginal)
        // RAW غير مدعوم: معاينة مدمجة موسومة فقط
        XCTAssertEqual(RawPathDecision.decide(
            format: "CR3", hasOriginal: true,
            systemSupportsRaw: false, hasPreview: true),
            .embeddedPreviewOnly)
        // RAW غير مدعوم وبلا معاينة: غير مدعوم صراحة
        XCTAssertEqual(RawPathDecision.decide(
            format: "NEF", hasOriginal: true,
            systemSupportsRaw: false, hasPreview: false), .unsupported)
        // RAW بلا أصل لكن بمعاينة: معاينة فقط، لا ادعاء RAW
        XCTAssertEqual(RawPathDecision.decide(
            format: "ARW", hasOriginal: false,
            systemSupportsRaw: true, hasPreview: true),
            .embeddedPreviewOnly)
        // JPEG بأصل: الأصل نفسه
        XCTAssertEqual(RawPathDecision.decide(
            format: "JPG", hasOriginal: true,
            systemSupportsRaw: false, hasPreview: true),
            .standardOriginal)
        XCTAssertEqual(RawPathDecision.decide(
            format: "HEIF", hasOriginal: false,
            systemSupportsRaw: false, hasPreview: true), .previewOnly)
        // صيغة مجهولة بلا معاينة: غير مدعومة
        XCTAssertEqual(RawPathDecision.decide(
            format: "XYZ", hasOriginal: true,
            systemSupportsRaw: false, hasPreview: false), .unsupported)
        XCTAssertTrue(RawPathDecision.isKnownFormat("PEF"))
        XCTAssertFalse(RawPathDecision.isKnownFormat("XYZ"))
    }

    func testRawSupportCheckedAgainstSystemList() {
        // قائمة نظام فارغة تعني لا دعم — لا ادعاء من عندنا
        XCTAssertFalse(RawSupport.isSystemSupported(
            extension: "CR2", systemIdentifiers: []))
        XCTAssertTrue(RawSupport.isSystemSupported(
            extension: "CR2",
            systemIdentifiers: ["com.canon.cr2-raw-image"]))
        XCTAssertFalse(RawSupport.isSystemSupported(
            extension: "JPG",
            systemIdentifiers: ["com.canon.cr2-raw-image"]))
    }

    // MARK: - تحقق الأبعاد

    func testExportDimensionVerification() {
        XCTAssertTrue(ExportVerification.dimensionsMatch(
            expected: CGSize(width: 5472, height: 3648),
            actual: CGSize(width: 5472, height: 3648)))
        // اتجاه عمودي: تبديل العرض والارتفاع مقبول
        XCTAssertTrue(ExportVerification.dimensionsMatch(
            expected: CGSize(width: 3648, height: 5472),
            actual: CGSize(width: 5472, height: 3648)))
        XCTAssertFalse(ExportVerification.dimensionsMatch(
            expected: CGSize(width: 5472, height: 3648),
            actual: CGSize(width: 2736, height: 1824)),
            "نصف الدقة يجب أن يفشل التحقق")
        XCTAssertFalse(ExportVerification.dimensionsMatch(
            expected: .zero, actual: CGSize(width: 10, height: 10)))
    }

    // MARK: - نويز جماعي حسب ISO كل صورة

    func testBatchNoisePerPhotoISO() {
        var edited = EditSettings()
        edited.exposure = 0.4
        edited.noiseMode = .fast
        let items: [(iso: Int?, edit: EditSettings)] = [
            (iso: 250, edit: edited),
            (iso: 6400, edit: edited),
            (iso: nil, edit: edited),
        ]
        let result = NoiseCurve.applySuggestedBatch(items)
        XCTAssertEqual(result.applied, 2)
        XCTAssertEqual(result.skippedNoISO, 1)
        // قوة ISO 6400 أكبر من قوة ISO 250 — لا قوة واحدة للكل
        XCTAssertGreaterThan(result.edits[1].noiseReduction,
                             result.edits[0].noiseReduction)
        XCTAssertGreaterThan(result.edits[1].colorNoiseReduction, 0)
        // بقية التعديلات والوضع محفوظة، والمجهول ISO لم يُمس
        XCTAssertEqual(result.edits[0].exposure, 0.4)
        XCTAssertEqual(result.edits[0].noiseMode, .fast)
        XCTAssertEqual(result.edits[2], edited)
    }

    // MARK: - توافق الوصفات القديمة

    func testEditSettingsDecodesPrePhase05JSON() throws {
        // وصفة محفوظة قبل المرحلة 05 بلا حقول النويز الجديدة
        let legacy = """
        {"exposure":0.35,"contrast":18,"highlights":-25,"shadows":20,
         "whites":0,"blacks":0,"temperature":0,"tint":0,"vibrance":22,
         "saturation":8,"clarity":18,"dehaze":0,"sharpness":45,
         "noiseReduction":20,"straighten":0}
        """
        let decoded = try JSONDecoder().decode(
            EditSettings.self, from: Data(legacy.utf8))
        XCTAssertEqual(decoded.exposure, 0.35)
        XCTAssertEqual(decoded.noiseReduction, 20)
        XCTAssertEqual(decoded.colorNoiseReduction, 0)
        XCTAssertEqual(decoded.noiseDetail, 50)
        XCTAssertEqual(decoded.noiseMode, .quality)

        // ذهاب وعودة بالحقول الجديدة
        var edit = EditSettings()
        edit.colorNoiseReduction = 40
        edit.noiseDetail = 65
        edit.noiseMode = .fast
        let roundTrip = try JSONDecoder().decode(
            EditSettings.self,
            from: JSONEncoder().encode(edit))
        XCTAssertEqual(roundTrip, edit)
        XCTAssertTrue(EditSettings().isNeutral)
    }

    // MARK: - تصدير فعلي وتحقق ووسم مسار

    private func makeJPEGData(width: Int, height: Int) throws -> Data {
        let size = CGSize(width: width, height: height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let image = renderer.image { context in
            UIColor(red: 0.2, green: 0.5, blue: 0.3, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
        return try XCTUnwrap(image.jpegData(compressionQuality: 0.95))
    }

    func testExportEditedJPEGVerifiesDimensionsAndPath() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("wasla-raw-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let originalURL = dir.appendingPathComponent("IMG_1.JPG")
        try makeJPEGData(width: 320, height: 240).write(to: originalURL)
        var photo = PhotoItem(fileName: "IMG_1.JPG", format: "JPG",
                              fileSize: 0, originalURL: originalURL)
        photo.edit.noiseReduction = 50
        photo.edit.colorNoiseReduction = 40
        let result = try ExportService.exportEditedDetailed(
            photo, directory: dir)
        XCTAssertEqual(result.path, .standardOriginal)
        XCTAssertEqual(result.dimensions, CGSize(width: 320, height: 240))
        XCTAssertEqual(ExportVerification.dimensions(ofFileAt: result.url),
                       CGSize(width: 320, height: 240))
    }

    func testExportUnsupportedFormatThrowsArabic() {
        let photo = PhotoItem(fileName: "IMG_2.XYZ", format: "XYZ",
                              fileSize: 0)
        XCTAssertThrowsError(try ExportService.exportEdited(photo)) { error in
            XCTAssertEqual(error as? WaslaError,
                           .unsupportedFormat(extension: "XYZ"))
            XCTAssertTrue((error as? WaslaError)?.errorDescription?
                .contains("غير مدعومة") == true)
        }
    }

    func testExportRawWithoutOriginalOrPreviewIsExplicit() {
        // CR3 بلا أصل وبلا معاينة: رسالة RAW صريحة لا نجاح وهمي
        let photo = PhotoItem(fileName: "IMG_3.CR3", format: "CR3",
                              fileSize: 0)
        XCTAssertThrowsError(try ExportService.exportEdited(photo)) { error in
            XCTAssertEqual(error as? WaslaError,
                           .unsupportedRaw(name: "IMG_3.CR3", format: "CR3"))
        }
    }

    // MARK: - أثر النويز الفعلي في الرسم

    func testNoiseActuallyRendersBothModes() throws {
        let data = try makeJPEGData(width: 64, height: 64)
        for mode in NoiseMode.allCases {
            var edit = EditSettings()
            edit.noiseReduction = 80
            edit.colorNoiseReduction = 80
            edit.noiseMode = mode
            let rendered = try XCTUnwrap(
                ImageEditor.render(data: data, edit: edit))
            XCTAssertEqual(rendered.size, CGSize(width: 64, height: 64))
        }
    }

    // MARK: - EXIF موسع: كاميرا وعدسة ووقت

    func testPhotoExifMergesCameraLensAndDate() {
        var exif = PhotoExif()
        exif.merge([
            kCGImagePropertyTIFFDictionary as String: [
                kCGImagePropertyTIFFModel as String: "Canon EOS-1D X Mark II",
            ],
            kCGImagePropertyExifDictionary as String: [
                kCGImagePropertyExifLensModel as String: "EF70-200mm f/2.8L USM",
                kCGImagePropertyExifDateTimeOriginal as String: "2026:12:09 19:11:00",
                kCGImagePropertyExifISOSpeedRatings as String: [NSNumber(value: 3200)],
            ],
            kCGImagePropertyPixelWidth as String: NSNumber(value: 5472),
            kCGImagePropertyPixelHeight as String: NSNumber(value: 3648),
        ])
        XCTAssertEqual(exif.iso, 3200)
        XCTAssertEqual(exif.cameraModel, "Canon EOS-1D X Mark II")
        XCTAssertEqual(exif.lensModel, "EF70-200mm f/2.8L USM")
        XCTAssertNotNil(exif.captureDate)
        XCTAssertEqual(exif.pixelWidth, 5472)
        XCTAssertTrue(exif.detailParts.contains("EF70-200mm f/2.8L USM"))
        XCTAssertFalse(exif.isEmpty)
    }

    // MARK: - نويز تلقائي بلا ISO من تحليل الصورة

    /// RGBA اصطناعي: أساس مسطح + ضوضاء حتمية بسعة معروفة.
    private func rgbaNoise(width: Int, height: Int,
                           amplitude: Int) -> [UInt8] {
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        var state: UInt64 = 0x2545F4914F6CDD1D
        func next() -> Int {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Int((state >> 33) % UInt64(max(amplitude * 2, 1)))
                - amplitude
        }
        for i in 0..<(width * height) {
            for channel in 0..<3 {
                let value = 128 + (amplitude == 0 ? 0 : next())
                bytes[i * 4 + channel] = UInt8(min(255, max(0, value)))
            }
        }
        return bytes
    }

    func testNoiseEstimatorCleanVsNoisy() throws {
        let clean = try XCTUnwrap(NoiseEstimator.estimate(
            rgba: rgbaNoise(width: 128, height: 128, amplitude: 0),
            width: 128, height: 128))
        XCTAssertEqual(clean.source, .imageAnalysis)
        XCTAssertEqual(clean.luminance, 5, accuracy: 0.01,
                       "صورة نظيفة تأخذ الحد الأدنى الخفيف لا صفرًا معطّلًا")
        let noisy = try XCTUnwrap(NoiseEstimator.estimate(
            rgba: rgbaNoise(width: 128, height: 128, amplitude: 28),
            width: 128, height: 128))
        XCTAssertGreaterThan(noisy.luminance, clean.luminance + 15,
                             "ضوضاء أعلى = قوة إزالة أعلى")
        XCTAssertGreaterThan(noisy.color, clean.color)
        XCTAssertLessThanOrEqual(noisy.luminance, 75)
        XCTAssertLessThan(noisy.detail, clean.detail)
    }

    func testNoiseSuggestionAlwaysAvailableWithoutISO() throws {
        // PNG بلا ISO كما لقطة المستخدم: اقتراح من التحليل
        let data = try makeJPEGData(width: 128, height: 128)
        let suggestion = try XCTUnwrap(
            NoiseEstimator.suggestion(iso: nil, data: data))
        XCTAssertEqual(suggestion.source, .imageAnalysis)
        XCTAssertGreaterThan(suggestion.luminance, 0)
        // ISO معروف يبقى مصدره ISO لا التحليل
        let byISO = try XCTUnwrap(
            NoiseEstimator.suggestion(iso: 3200, data: data))
        XCTAssertEqual(byISO.source, .iso(3200))
    }

    func testAutoDecisionAppliesNoiseWithoutISO() {
        var stats = SmartImageStats()
        stats.medianLuminance = 0.4
        stats.meanRed = 0.4; stats.meanGreen = 0.4; stats.meanBlue = 0.4
        stats.percentile5 = 0.05; stats.percentile95 = 0.9
        let estimate = NoiseEstimator.suggestion(
            luminanceSigma: 0.05, colorSigma: 0.04)
        let decision = SmartSortLogic.autoDecision(
            stats: stats, iso: nil, horizonDegrees: 0,
            noiseEstimate: estimate)
        XCTAssertEqual(decision.edit.noiseReduction,
                       estimate.luminance, accuracy: 0.01,
                       "الأوتو يطبق نويز التحليل عند غياب ISO")
        XCTAssertGreaterThan(decision.edit.colorNoiseReduction, 0)
    }

    // MARK: - سلاسة: كاش مصغرات ومعاينة سحب مخفضة

    func testThumbnailCacheDecodesDownsampledOnce() throws {
        let data = try makeJPEGData(width: 1200, height: 900)
        let id = UUID()
        defer { ThumbnailImageCache.remove(id: id) }
        let first = try XCTUnwrap(
            ThumbnailImageCache.image(id: id, data: data))
        XCTAssertLessThanOrEqual(
            max(first.size.width, first.size.height),
            CGFloat(ThumbnailImageCache.maxPixel),
            "مصغرة الخلية بمقاس الخلية لا كاملة الدقة")
        let second = try XCTUnwrap(
            ThumbnailImageCache.image(id: id, data: data))
        XCTAssertTrue(first === second,
                      "الطلب الثاني من الكاش بلا فك ترميز جديد")
    }

    func testDragPreviewIsReducedAndFullPreviewUnchanged() throws {
        let data = try makeJPEGData(width: 2000, height: 1500)
        var edit = EditSettings()
        edit.exposure = 0.3
        edit.noiseReduction = 60
        edit.colorNoiseReduction = 50
        let drag = try XCTUnwrap(ImageEditor.renderPreview(
            data: data, edit: edit, maxDimension: 900,
            forceFastNoise: true))
        XCTAssertLessThanOrEqual(max(drag.size.width, drag.size.height),
                                 900)
        let full = try XCTUnwrap(ImageEditor.renderPreview(
            data: data, edit: edit))
        XCTAssertEqual(max(full.size.width, full.size.height), 1600,
                       accuracy: 1,
                       "معاينة ما بعد الإفلات تبقى 1600px")
    }
}
