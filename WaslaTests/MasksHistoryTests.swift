import XCTest
import CoreImage
import ImageIO
@testable import Wasla

/// أقنعة متعددة + تاريخ دائم + RAW/‏16-bit: ترميز وتوافق
/// رجعي، أثر فعلي على بكسلات، حفظ/استعادة/حد/مسح تاريخ،
/// وعمق TIFF موثّق من الملف نفسه. لا تخفيف: كل قناع يجب أن
/// يغيّر منطقته ويترك خارجها، والمعطّل لا يغيّر شيئًا.
final class MasksHistoryTests: XCTestCase {

    // MARK: - أدوات بكسلات

    /// صورة لون ثابتة 64×64 كـ CIImage.
    private func solidImage(red: CGFloat, green: CGFloat,
                            blue: CGFloat) -> CIImage {
        CIImage(color: CIColor(red: red, green: green, blue: blue))
            .cropped(to: CGRect(x: 0, y: 0, width: 64, height: 64))
    }

    /// قراءة بكسل RGBA8 عند (x من اليسار، y من الأعلى).
    private func pixel(_ image: CIImage, x: Int, yFromTop: Int)
        -> (r: Int, g: Int, b: Int) {
        var bytes = [UInt8](repeating: 0, count: 64 * 64 * 4)
        ImageEditor.previewContext.render(
            image, toBitmap: &bytes, rowBytes: 64 * 4,
            bounds: CGRect(x: 0, y: 0, width: 64, height: 64),
            format: .RGBA8,
            colorSpace: CGColorSpace(name: CGColorSpace.sRGB)
                ?? CGColorSpaceCreateDeviceRGB())
        // أول صف في المخزن هو الأعلى
        let offset = (yFromTop * 64 + x) * 4
        return (Int(bytes[offset]), Int(bytes[offset + 1]),
                Int(bytes[offset + 2]))
    }

    private func mask(_ kind: AdjustmentMaskKind,
                      exposure: Double = 1) -> AdjustmentMask {
        var mask = AdjustmentMask(name: "اختبار", kind: kind)
        mask.adjustments.exposure = exposure
        return mask
    }

    // MARK: - ترميز وتوافق رجعي

    func testMasksCodableRoundTripAllKinds() throws {
        var edit = EditSettings()
        var brush = mask(.brush)
        brush.brushStrokes = [[MaskPoint(x: 0.1, y: 0.2),
                               MaskPoint(x: 0.3, y: 0.4)],
                              [MaskPoint(x: 0.8, y: 0.8)]]
        brush.brushSize = 0.2
        brush.brushFeather = 0.7
        brush.adjustments.saturation = -40
        var linear = mask(.linear, exposure: -0.5)
        linear.isInverted = true
        var radial = mask(.radial)
        radial.radialCenter = MaskPoint(x: 0.3, y: 0.6)
        radial.adjustments.shadows = 35
        radial.adjustments.clarity = 20
        radial.adjustments.noiseReduction = 50
        let person = mask(.person)
        var background = mask(.background)
        background.isEnabled = false
        edit.masks = [brush, linear, radial, person, background]

        let decoded = try JSONDecoder().decode(
            EditSettings.self, from: JSONEncoder().encode(edit))
        XCTAssertEqual(decoded, edit)
        XCTAssertEqual(decoded.masks.count, 5)
        XCTAssertFalse(edit.isNeutral)
    }

    func testLegacyRecipeWithoutMasksDecodesAndKeepsPersonMask()
        throws {
        // وصفة قبل الأقنعة المتعددة: قناع لاعب قديم فقط
        let legacy = """
        {"exposure":0.2,"maskEnabled":true,"maskInverted":true,
         "maskExposure":0.45,"maskShadows":22,"maskClarity":12,
         "maskBackgroundNoise":40}
        """
        let decoded = try JSONDecoder().decode(
            EditSettings.self, from: Data(legacy.utf8))
        XCTAssertEqual(decoded.masks, [])
        XCTAssertTrue(decoded.maskEnabled)
        XCTAssertTrue(decoded.maskInverted)
        XCTAssertEqual(decoded.maskExposure, 0.45)
        XCTAssertEqual(decoded.maskBackgroundNoise, 40)
    }

    func testMaskSanitizationClampsImportedValues() throws {
        var wild = mask(.brush, exposure: 99)
        wild.name = "   "
        wild.brushSize = 5
        wild.brushFeather = -3
        wild.brushStrokes = [[MaskPoint(x: -2, y: 7)]]
        wild.adjustments.saturation = -500
        let clean = wild.sanitized
        XCTAssertEqual(clean.adjustments.exposure, 2)
        XCTAssertEqual(clean.adjustments.saturation, -100)
        XCTAssertEqual(clean.brushSize, 0.6)
        XCTAssertEqual(clean.brushFeather, 0)
        XCTAssertEqual(clean.brushStrokes.first?.first,
                       MaskPoint(x: 0, y: 1))
        XCTAssertFalse(clean.name.isEmpty)

        // سقف عدد الأقنعة عند الفك نفسه
        var edit = EditSettings()
        edit.masks = (0..<40).map { _ in mask(.radial) }
        let decoded = try JSONDecoder().decode(
            EditSettings.self, from: JSONEncoder().encode(edit))
        XCTAssertEqual(decoded.masks.count,
                       AdjustmentMask.maxMasksPerPhoto)
    }

    func testMaskGeometryRoundTripWithCropFlipAndTurns() {
        var crop = CropSettings()
        crop.x = 0.1
        crop.y = 0.2
        crop.width = 0.6
        crop.height = 0.5
        crop.flipHorizontal = true
        crop.quarterTurns = 1
        let displayed = MaskPoint(x: 0.3, y: 0.7)
        let maskPoint = MaskGeometry.maskPoint(fromDisplayed: displayed,
                                               crop: crop)
        let back = MaskGeometry.displayedPoint(fromMask: maskPoint,
                                               crop: crop)
        XCTAssertEqual(back.x, displayed.x, accuracy: 0.0001)
        XCTAssertEqual(back.y, displayed.y, accuracy: 0.0001)

        crop.quarterTurns = 3
        crop.flipVertical = true
        let again = MaskGeometry.displayedPoint(
            fromMask: MaskGeometry.maskPoint(fromDisplayed: displayed,
                                             crop: crop),
            crop: crop)
        XCTAssertEqual(again.x, displayed.x, accuracy: 0.0001)
        XCTAssertEqual(again.y, displayed.y, accuracy: 0.0001)
    }

    // MARK: - أثر فعلي على البكسلات

    func testLinearMaskBrightensStartSideOnly() {
        var linear = mask(.linear)
        linear.linearStart = MaskPoint(x: 0, y: 0.5)
        linear.linearEnd = MaskPoint(x: 1, y: 0.5)
        linear.linearFeather = 0.5
        let source = solidImage(red: 0.4, green: 0.4, blue: 0.4)
        let result = MaskEngine.apply(masks: [linear], to: source)
        let left = pixel(result, x: 2, yFromTop: 32)
        let right = pixel(result, x: 61, yFromTop: 32)
        let original = pixel(source, x: 61, yFromTop: 32)
        XCTAssertGreaterThan(left.r, right.r + 30,
                             "جهة بداية التدرج أفتح فعليًا")
        XCTAssertEqual(right.r, original.r, accuracy: 3,
                       "نهاية التدرج تبقى كما الأصل")
    }

    func testRadialMaskBrightensCenterOnlyAndInverts() {
        var radial = mask(.radial)
        radial.radialCenter = .center
        radial.radialRadiusX = 0.3
        radial.radialRadiusY = 0.3
        radial.radialFeather = 0.4
        let source = solidImage(red: 0.4, green: 0.4, blue: 0.4)
        let result = MaskEngine.apply(masks: [radial], to: source)
        XCTAssertGreaterThan(pixel(result, x: 32, yFromTop: 32).r,
                             pixel(result, x: 2, yFromTop: 2).r + 30)

        radial.isInverted = true
        let inverted = MaskEngine.apply(masks: [radial], to: source)
        XCTAssertGreaterThan(pixel(inverted, x: 2, yFromTop: 2).r,
                             pixel(inverted, x: 32, yFromTop: 32).r + 30,
                             "العكس ينقل الأثر لخارج الدائرة")
    }

    func testBrushMaskAffectsStrokedAreaOnly() {
        var brush = mask(.brush)
        brush.brushStrokes = [[MaskPoint(x: 0.15, y: 0.5),
                               MaskPoint(x: 0.3, y: 0.5)]]
        brush.brushSize = 0.25
        brush.brushFeather = 0.3
        let source = solidImage(red: 0.4, green: 0.4, blue: 0.4)
        let result = MaskEngine.apply(masks: [brush], to: source)
        let stroked = pixel(result, x: 14, yFromTop: 32)
        let untouched = pixel(result, x: 58, yFromTop: 32)
        let original = pixel(source, x: 58, yFromTop: 32)
        XCTAssertGreaterThan(stroked.r, untouched.r + 30)
        XCTAssertEqual(untouched.r, original.r, accuracy: 3)
    }

    func testSaturationMaskDesaturatesInsideOnly() {
        var radial = mask(.radial, exposure: 0)
        radial.adjustments.saturation = -100
        radial.radialRadiusX = 0.35
        radial.radialRadiusY = 0.35
        let source = solidImage(red: 0.8, green: 0.2, blue: 0.2)
        let result = MaskEngine.apply(masks: [radial], to: source)
        let center = pixel(result, x: 32, yFromTop: 32)
        let corner = pixel(result, x: 2, yFromTop: 2)
        XCTAssertLessThan(abs(center.r - center.g), 25,
                          "المركز صار قريبًا للرمادي")
        XCTAssertGreaterThan(corner.r - corner.g, 80,
                             "الخارج يحتفظ بتشبعه")
    }

    func testDisabledNeutralAndEmptyBrushMasksChangeNothing() {
        let source = solidImage(red: 0.4, green: 0.5, blue: 0.6)
        var disabled = mask(.radial)
        disabled.isEnabled = false
        let neutral = mask(.linear, exposure: 0)
        let emptyBrush = mask(.brush)
        let result = MaskEngine.apply(
            masks: [disabled, neutral, emptyBrush], to: source)
        XCTAssertEqual(pixel(result, x: 32, yFromTop: 32).r,
                       pixel(source, x: 32, yFromTop: 32).r,
                       accuracy: 2)
    }

    func testPersonMaskWithoutPersonChangesNothing() {
        // لون ثابت بلا شخص: لا قناع وهمي ولا أثر مدّعى
        let source = solidImage(red: 0.4, green: 0.4, blue: 0.4)
        let result = MaskEngine.apply(masks: [mask(.person)],
                                      to: source)
        XCTAssertEqual(pixel(result, x: 32, yFromTop: 32).r,
                       pixel(source, x: 32, yFromTop: 32).r,
                       accuracy: 2)
    }

    func testMultipleMasksStackInOrder() {
        var left = mask(.linear)
        left.linearStart = MaskPoint(x: 0, y: 0.5)
        left.linearEnd = MaskPoint(x: 0.5, y: 0.5)
        var right = mask(.linear, exposure: -1)
        right.linearStart = MaskPoint(x: 1, y: 0.5)
        right.linearEnd = MaskPoint(x: 0.5, y: 0.5)
        let source = solidImage(red: 0.45, green: 0.45, blue: 0.45)
        let result = MaskEngine.apply(masks: [left, right], to: source)
        XCTAssertGreaterThan(pixel(result, x: 2, yFromTop: 32).r,
                             pixel(result, x: 61, yFromTop: 32).r + 40,
                             "قناعان متعاكسان يعملان معًا")
    }

    func testPreviewAndExportShareRecipeWithMask() throws {
        // نفس الوصفة بقناع: معاينة بنفس الدقة تطابق التصدير
        let size = CGSize(width: 128, height: 128)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let gray = renderer.image { context in
            UIColor(white: 0.45, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
        let data = try XCTUnwrap(gray.jpegData(compressionQuality: 1))
        var edit = EditSettings()
        var radial = mask(.radial)
        radial.radialRadiusX = 0.4
        radial.radialRadiusY = 0.4
        edit.masks = [radial]
        let preview = try XCTUnwrap(ImageEditor.renderPreview(
            data: data, edit: edit, maxDimension: 128))
        let exported = try XCTUnwrap(ImageEditor.render(
            data: data, edit: edit))
        XCTAssertEqual(preview.size, exported.size)
        // مركز القناع أفتح من الزاوية في المسارين وبمقدار
        // متقارب: وصفة واحدة، والفرق المعلن دقة/مسودة فقط
        func centerMinusCorner(_ image: UIImage) -> Int {
            guard let cg = image.cgImage else { return 0 }
            let ci = CIImage(cgImage: cg)
            var bytes = [UInt8](repeating: 0, count: 128 * 128 * 4)
            ImageEditor.previewContext.render(
                ci, toBitmap: &bytes, rowBytes: 128 * 4,
                bounds: CGRect(x: 0, y: 0, width: 128, height: 128),
                format: .RGBA8,
                colorSpace: CGColorSpace(name: CGColorSpace.sRGB)
                    ?? CGColorSpaceCreateDeviceRGB())
            let center = Int(bytes[(64 * 128 + 64) * 4])
            let corner = Int(bytes[(2 * 128 + 2) * 4])
            return center - corner
        }
        let previewDelta = centerMinusCorner(preview)
        let exportedDelta = centerMinusCorner(exported)
        XCTAssertGreaterThan(previewDelta, 20)
        XCTAssertGreaterThan(exportedDelta, 20)
        XCTAssertEqual(previewDelta, exportedDelta, accuracy: 6)
    }

    // MARK: - تاريخ دائم

    private func temporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: directory)
        }
        return directory
    }

    private func snapshot(exposure: Double) -> EditSnapshot {
        var edit = EditSettings()
        edit.exposure = exposure
        return EditSnapshot(edit: edit, presetName: nil)
    }

    func testHistorySaveLoadRestoreAndClear() throws {
        let directory = try temporaryDirectory()
        let photoID = UUID()
        var history = EditHistory()
        history.record(before: snapshot(exposure: 0),
                       current: snapshot(exposure: 0.5))
        history.record(before: snapshot(exposure: 0.5),
                       current: snapshot(exposure: 1))
        XCTAssertTrue(EditHistoryStore.save(
            history, photoID: photoID, directory: directory))

        let loaded = try XCTUnwrap(EditHistoryStore.load(
            photoID: photoID, directory: directory))
        XCTAssertEqual(loaded, history)
        var restored = loaded
        XCTAssertEqual(restored.undo(current: snapshot(exposure: 1)),
                       snapshot(exposure: 0.5),
                       "التراجع يعمل بعد الاستعادة")

        XCTAssertTrue(EditHistoryStore.clear(
            photoID: photoID, directory: directory))
        XCTAssertNil(EditHistoryStore.load(
            photoID: photoID, directory: directory),
            "المسح يحذف الملف فعلًا")
    }

    func testHistoryLimitsAndCorruptionTolerance() throws {
        let directory = try temporaryDirectory()
        let photoID = UUID()
        var history = EditHistory()
        for step in 0..<100 {
            history.record(before: snapshot(exposure: Double(step)),
                           current: snapshot(exposure: Double(step + 1)))
        }
        XCTAssertEqual(history.undoCount, EditHistory.maxEntries,
                       "حد ذاكرة الجلسة محترم")
        XCTAssertTrue(EditHistoryStore.save(
            history, photoID: photoID, directory: directory))
        let loaded = try XCTUnwrap(EditHistoryStore.load(
            photoID: photoID, directory: directory))
        XCTAssertEqual(loaded.undoCount,
                       EditHistory.maxPersistedEntries,
                       "حد الحفظ الدائم أحدث الخطوات فقط")

        // ملف تالف أو لصورة أخرى: بداية فارغة لا انهيار
        let url = EditHistoryStore.fileURL(photoID: photoID,
                                           directory: directory)
        try Data([0x00, 0x01, 0x02]).write(to: url)
        XCTAssertNil(EditHistoryStore.load(
            photoID: photoID, directory: directory))
        XCTAssertNil(EditHistoryStore.load(
            photoID: UUID(), directory: directory))
    }

    func testHistoryCodableRoundTripWithMasks() throws {
        var edit = EditSettings()
        edit.masks = [mask(.brush)]
        var history = EditHistory()
        history.record(
            before: EditSnapshot(edit: EditSettings(), presetName: nil),
            current: EditSnapshot(edit: edit, presetName: "بريست"))
        let decoded = try JSONDecoder().decode(
            EditHistory.self, from: JSONEncoder().encode(history))
        XCTAssertEqual(decoded, history)
    }

    // MARK: - سياقات وTIFF ‏16-bit

    func testContextsAreLinearHalfFloat() {
        XCTAssertEqual(ImageEditor.previewContext.workingFormat, .RGBAh)
        XCTAssertEqual(ImageEditor.exportContext.workingFormat, .RGBAh)
        XCTAssertNotNil(ImageEditor.previewContext.workingColorSpace)
        XCTAssertNotNil(ImageEditor.exportContext.workingColorSpace)
    }

    func testTIFF16EncodingIsReally16Bit() throws {
        let source = solidImage(red: 0.4, green: 0.5, blue: 0.6)
        let data = try XCTUnwrap(ImageEditor.encodeTIFF16(source))
        XCTAssertEqual(ImageEditor.tiffBitsPerSample(data), 16,
                       "وسم BitsPerSample في الملف نفسه 16")
        let imageSource = try XCTUnwrap(
            CGImageSourceCreateWithData(data as CFData, nil))
        let cgImage = try XCTUnwrap(
            CGImageSourceCreateImageAtIndex(imageSource, 0, nil))
        XCTAssertEqual(cgImage.bitsPerComponent, 16)
        XCTAssertEqual(cgImage.width, 64)
        XCTAssertEqual(cgImage.height, 64)
    }

    func testTIFF16FromEditedDataAndHalfConversion() throws {
        let size = CGSize(width: 32, height: 32)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let gray = renderer.image { context in
            UIColor(white: 0.5, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
        let data = try XCTUnwrap(gray.jpegData(compressionQuality: 1))
        var edit = EditSettings()
        edit.masks = [mask(.radial)]
        let tiff = try XCTUnwrap(
            ImageEditor.renderTIFF16Data(data: data, edit: edit))
        XCTAssertEqual(ImageEditor.tiffBitsPerSample(tiff), 16)

        // تحويل نصف-عائم: 0 و0.5 و1 وقيم شاذة
        XCTAssertEqual(ImageEditor.uint16(fromHalf: 0x0000), 0)
        XCTAssertLessThanOrEqual(
            abs(Int(ImageEditor.uint16(fromHalf: 0x3800)) - 32_767), 1)
        XCTAssertEqual(ImageEditor.uint16(fromHalf: 0x3C00), 65_535)
        XCTAssertEqual(ImageEditor.uint16(fromHalf: 0xBC00), 0,
                       "السالب يُقصّ لصفر")
        XCTAssertEqual(ImageEditor.uint16(fromHalf: 0x7C00), 65_535,
                       "اللانهاية تُقصّ للحد الأعلى")
    }

    func testTIFFBitsPerSampleRejectsNonTIFF() {
        XCTAssertNil(ImageEditor.tiffBitsPerSample(Data([1, 2, 3])))
        XCTAssertNil(ImageEditor.tiffBitsPerSample(Data()))
    }
}
