import XCTest
import CoreGraphics
@testable import Wasla

/// اختبارات المرحلة 06: حقول المحرر الجديدة وتوافق الوصفات القديمة،
/// محرك مكعب الألوان (HSL + تدرج)، هندسة القص، تحليل XMP،
/// تصدير/استيراد البريست وقصّ القيم الشاذة، ونسخ مجموعات التعديل.
///
/// افتراضات الواجهة (لم تكن ملفات المرحلة 06 موجودة وقت الكتابة،
/// فطُوبق الوصف المعطى حرفيًا؛ إن اختلف التنفيذ عدّل هذه النقاط فقط):
/// - `HSLAdjustments` قنوات `red/orange/yellow/green/aqua/blue/purple/magenta`
///   كلٌّ منها بقيم `hue/saturation/luminance` (Double، صفر = محايد).
/// - `ColorGrading` عجلات `shadows/midtones/highlights` بقيم
///   `hue` (درجات 0...360) و`saturation/luminance` (صفر = محايد).
/// - `CurvePoint` بقيمتي `x/y` في 0...1، و`CropSettings` بإحداثيات
///   معيارية 0...1 وافتراضي إطار كامل.
/// - `ColorCubeEngine.transform(red:green:blue:hsl:grading:)` مدخلات
///   ومخرجات 0...1، والمخرجات ثلاثية تُقرأ موضعيًا (.0/.1/.2).
/// - `CropGeometry.rect(forAspect:in:)` النسبة Double (عرض/ارتفاع)،
///   و`clamp(_:in:)` على CGRect داخل CGSize،
///   و`straightenInscribedScale(angleDegrees:aspect:)`،
///   و`outputSize(crop:imageSize:)`.
/// - `XMPParser.parse(data:)` يرمي عند الفراغ ويعيد EditSettings،
///   والحرارة المطلقة في XMP تتحول لإزاحة (الدافئ موجب).
/// - `PresetStore.exportData(name:edit:)` و`importPreset(data:)`
///   يعيدان Preset، و`clamp(_:)` يعيد EditSettings مقصوصة.
/// - `EditClipboard.applying(groups:from:to:)` المجموعات Set<EditGroup>.
final class EditorPhase06Tests: XCTestCase {

    // MARK: - توافق الوصفات القديمة مع حقول المرحلة 06

    func testEditSettingsDecodesPrePhase06JSONWithDefaults() throws {
        // وصفة محفوظة قبل المرحلة 06: كل الحقول القديمة بلا أي جديد
        let legacy = """
        {"exposure":0.35,"contrast":18,"highlights":-25,"shadows":20,
         "whites":5,"blacks":-5,"temperature":300,"tint":4,"vibrance":22,
         "saturation":8,"clarity":18,"dehaze":10,"sharpness":45,
         "noiseReduction":20,"straighten":1.5,
         "colorNoiseReduction":30,"noiseDetail":65,"noiseMode":"سريع"}
        """
        let decoded = try JSONDecoder().decode(
            EditSettings.self, from: Data(legacy.utf8))

        // القديم لا يُصفَّر ولا يتغير
        XCTAssertEqual(decoded.exposure, 0.35)
        XCTAssertEqual(decoded.contrast, 18)
        XCTAssertEqual(decoded.highlights, -25)
        XCTAssertEqual(decoded.shadows, 20)
        XCTAssertEqual(decoded.temperature, 300)
        XCTAssertEqual(decoded.saturation, 8)
        XCTAssertEqual(decoded.sharpness, 45)
        XCTAssertEqual(decoded.noiseReduction, 20)
        XCTAssertEqual(decoded.straighten, 1.5)
        XCTAssertEqual(decoded.colorNoiseReduction, 30)
        XCTAssertEqual(decoded.noiseDetail, 65)
        XCTAssertEqual(decoded.noiseMode, .fast)

        // الجديد يأخذ افتراضياته المحايدة
        let fresh = EditSettings()
        XCTAssertEqual(decoded.texture, 0)
        XCTAssertEqual(decoded.vignette, 0)
        XCTAssertEqual(decoded.chromaticAberration, 0)
        XCTAssertFalse(decoded.lensCorrection)
        XCTAssertEqual(decoded.hsl, fresh.hsl)
        XCTAssertEqual(decoded.grading, fresh.grading)
        XCTAssertEqual(decoded.crop, fresh.crop)
        XCTAssertEqual(decoded.curvePoints, fresh.curvePoints)
    }

    func testEditSettingsPhase06FieldsRoundTrip() throws {
        var edit = EditSettings()
        edit.texture = 35
        edit.vignette = -40
        edit.hsl.red.saturation = 60
        edit.hsl.blue.hue = -20
        edit.hsl.green.luminance = 15
        edit.grading.shadows.hue = 220
        edit.grading.shadows.strength = 45
        edit.grading.highlights.hue = 45
        edit.grading.highlights.strength = 30
        edit.crop.x = 0.1
        edit.crop.y = 0.05
        edit.crop.width = 0.8
        edit.crop.height = 0.9
        edit.crop.quarterTurns = 1
        edit.crop.flipHorizontal = true
        edit.crop.aspectName = "3:2"
        edit.curvePoints = [CurvePoint(x: 0, y: 0),
                            CurvePoint(x: 0.5, y: 0.62),
                            CurvePoint(x: 1, y: 1)]
        edit.lensCorrection = true
        edit.chromaticAberration = 55

        let roundTrip = try JSONDecoder().decode(
            EditSettings.self,
            from: JSONEncoder().encode(edit))
        XCTAssertEqual(roundTrip, edit)
        XCTAssertFalse(edit.isNeutral)
        XCTAssertTrue(EditSettings().isNeutral)
    }

    func testCropSettingsDefaultIsFullFrame() {
        let crop = CropSettings()
        XCTAssertEqual(crop.x, 0)
        XCTAssertEqual(crop.y, 0)
        XCTAssertEqual(crop.width, 1)
        XCTAssertEqual(crop.height, 1)
        XCTAssertEqual(crop.quarterTurns, 0)
        XCTAssertFalse(crop.flipHorizontal)
        XCTAssertFalse(crop.flipVertical)
    }

    // MARK: - محرك مكعب الألوان: HSL وتدرج

    private func spread(_ rgb: (Double, Double, Double)) -> Double {
        max(rgb.0, rgb.1, rgb.2) - min(rgb.0, rgb.1, rgb.2)
    }

    func testColorCubeNeutralIsIdentity() {
        let samples: [(Double, Double, Double)] = [
            (0, 0, 0), (1, 1, 1), (0.5, 0.5, 0.5),
            (0.8, 0.3, 0.2), (0.1, 0.6, 0.9), (0.25, 0.75, 0.4),
        ]
        for (r, g, b) in samples {
            let out = ColorCubeEngine.transform(
                red: r, green: g, blue: b,
                hsl: HSLAdjustments(), grading: ColorGrading())
            XCTAssertEqual(out.0, r, accuracy: 0.01, "أحمر (\(r),\(g),\(b))")
            XCTAssertEqual(out.1, g, accuracy: 0.01)
            XCTAssertEqual(out.2, b, accuracy: 0.01)
        }
    }

    func testColorCubeRedSaturationRaisesRedPixelSaturation() {
        var hsl = HSLAdjustments()
        hsl.red.saturation = 100
        let pixel = (0.8, 0.3, 0.3)
        let out = ColorCubeEngine.transform(
            red: pixel.0, green: pixel.1, blue: pixel.2,
            hsl: hsl, grading: ColorGrading())
        XCTAssertGreaterThan(spread((out.0, out.1, out.2)),
                             spread(pixel) + 0.05,
                             "تشبع الأحمر يجب أن يرفع تشبع بكسل أحمر")
        // الناتج يبقى داخل المدى
        for channel in [out.0, out.1, out.2] {
            XCTAssertTrue((0...1).contains(channel))
        }

        // وخفضه يشبّع أقل (باتجاه الرمادي)
        hsl.red.saturation = -100
        let desaturated = ColorCubeEngine.transform(
            red: pixel.0, green: pixel.1, blue: pixel.2,
            hsl: hsl, grading: ColorGrading())
        XCTAssertLessThan(spread((desaturated.0, desaturated.1,
                                  desaturated.2)),
                          spread(pixel))
    }

    func testColorCubeShadowGradingTintsDarkMoreThanLight() {
        var grading = ColorGrading()
        grading.shadows.hue = 220      // أزرق
        grading.shadows.strength = 80

        func shift(_ value: Double) -> Double {
            let out = ColorCubeEngine.transform(
                red: value, green: value, blue: value,
                hsl: HSLAdjustments(), grading: grading)
            return abs(out.0 - value) + abs(out.1 - value)
                + abs(out.2 - value)
        }
        let darkShift = shift(0.1)
        let lightShift = shift(0.9)
        XCTAssertGreaterThan(darkShift, 0.02,
                             "تدرج الظلال يجب أن يلوّن الداكن فعلًا")
        XCTAssertGreaterThan(darkShift, lightShift * 2,
                             "أثر الظلال على الداكن أكبر بوضوح من الفاتح")
    }

    // MARK: - هندسة القص

    func testCropRectForAspectIsCenteredAndMaximal() {
        let image = CGSize(width: 4000, height: 3000)

        let square = CropGeometry.rect(forAspect: 1, in: image)
        XCTAssertEqual(square.width, 3000, accuracy: 0.5)
        XCTAssertEqual(square.height, 3000, accuracy: 0.5)
        XCTAssertEqual(square.minX, 500, accuracy: 0.5)
        XCTAssertEqual(square.minY, 0, accuracy: 0.5)

        let wide = CropGeometry.rect(forAspect: 16.0 / 9.0, in: image)
        XCTAssertEqual(wide.width, 4000, accuracy: 0.5)
        XCTAssertEqual(wide.height, 2250, accuracy: 0.5)
        XCTAssertEqual(wide.minX, 0, accuracy: 0.5)
        XCTAssertEqual(wide.minY, 375, accuracy: 0.5)

        // نسبة الصورة نفسها تعطي الإطار كاملًا
        let full = CropGeometry.rect(forAspect: 4.0 / 3.0, in: image)
        XCTAssertEqual(full, CGRect(origin: .zero, size: image))
    }

    func testCropClampKeepsRectInsideImage() {
        // clamp(rect:) يعمل على مستطيل معياري 0...1
        let inside = CGRect(x: 0.1, y: 0.1, width: 0.5, height: 0.5)
        XCTAssertEqual(CropGeometry.clamp(rect: inside), inside)

        let oversized = CropGeometry.clamp(
            rect: CGRect(x: -0.2, y: -0.1, width: 1.4, height: 1.2))
        XCTAssertTrue(CGRect(x: 0, y: 0, width: 1, height: 1)
            .contains(oversized))
        XCTAssertGreaterThan(oversized.width, 0)
        XCTAssertGreaterThan(oversized.height, 0)

        let corner = CropGeometry.clamp(
            rect: CGRect(x: 0.9, y: 0.9, width: 0.5, height: 0.5))
        XCTAssertLessThanOrEqual(corner.maxX, 1)
        XCTAssertLessThanOrEqual(corner.maxY, 1)
        XCTAssertGreaterThanOrEqual(corner.minX, 0)
        XCTAssertGreaterThanOrEqual(corner.minY, 0)
    }

    func testStraightenInscribedScale() {
        XCTAssertEqual(
            CropGeometry.straightenInscribedScale(angleDegrees: 0, aspect: 1.5),
            1, accuracy: 0.001)
        let small = CropGeometry.straightenInscribedScale(
            angleDegrees: 3, aspect: 1.5)
        let large = CropGeometry.straightenInscribedScale(
            angleDegrees: 12, aspect: 1.5)
        XCTAssertLessThan(small, 1)
        XCTAssertGreaterThan(small, 0.8)
        XCTAssertLessThan(large, small,
                          "زاوية أكبر تعني تصغيرًا أكبر للإحاطة")
        XCTAssertGreaterThan(large, 0.5)
        // الإشارة لا تهم: الميل يمينًا أو يسارًا بنفس المقدار
        XCTAssertEqual(
            CropGeometry.straightenInscribedScale(angleDegrees: -12, aspect: 1.5),
            large, accuracy: 0.001)
    }

    func testCropOutputSizeAndQuarterTurns() {
        let image = CGSize(width: 4000, height: 3000)

        var half = CropSettings()
        half.width = 0.5
        half.height = 0.5
        XCTAssertEqual(
            CropGeometry.outputSize(crop: half, imageSize: image),
            CGSize(width: 2000, height: 1500))

        // ربع دورة يبدّل العرض والارتفاع
        var rotated = CropSettings()
        rotated.quarterTurns = 1
        XCTAssertEqual(
            CropGeometry.outputSize(crop: rotated, imageSize: image),
            CGSize(width: 3000, height: 4000))

        var rotatedHalf = half
        rotatedHalf.quarterTurns = 3
        XCTAssertEqual(
            CropGeometry.outputSize(crop: rotatedHalf, imageSize: image),
            CGSize(width: 1500, height: 2000))

        // نصف دورة لا يبدّل
        var upsideDown = CropSettings()
        upsideDown.quarterTurns = 2
        XCTAssertEqual(
            CropGeometry.outputSize(crop: upsideDown, imageSize: image),
            image)
    }

    // MARK: - تحليل XMP

    func testXMPParserMapsCrsExposureContrastTemperature() throws {
        let xmp = """
        <x:xmpmeta xmlns:x="adobe:ns:meta/">
         <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
          <rdf:Description rdf:about=""
            xmlns:crs="http://ns.adobe.com/camera-raw-settings/1.0/"
            crs:Exposure2012="+0.70"
            crs:Contrast2012="+25"
            crs:Temperature="7500"
            crs:Tint="+10"/>
         </rdf:RDF>
        </x:xmpmeta>
        """
        let edit = try XMPParser.parse(data: Data(xmp.utf8)).edit
        XCTAssertEqual(edit.exposure, 0.7, accuracy: 0.001)
        XCTAssertEqual(edit.contrast, 25, accuracy: 0.001)
        // حرارة مطلقة دافئة تتحول لإزاحة موجبة عن الحياد
        XCTAssertGreaterThan(edit.temperature, 0)
    }

    func testXMPParserEmptyDataThrows() {
        XCTAssertThrowsError(try XMPParser.parse(data: Data()))
        XCTAssertThrowsError(
            try XMPParser.parse(data: Data("ليس XMP".utf8)))
    }

    // MARK: - البريست: جولة كاملة وقصّ الشاذ

    func testPresetStoreExportImportRoundTrip() throws {
        var edit = EditSettings()
        edit.exposure = 0.45
        edit.contrast = 20
        edit.texture = 30
        edit.hsl.orange.saturation = 25
        edit.grading.shadows.hue = 210
        edit.grading.shadows.strength = 35
        edit.curvePoints = [CurvePoint(x: 0, y: 0.05),
                            CurvePoint(x: 1, y: 0.95)]
        edit.lensCorrection = true

        let data = try PresetStore.exportData(
            UserPreset(id: UUID(), name: "ملعب ليلي 06",
                       edit: edit, createdAt: Date()))
        XCTAssertFalse(data.isEmpty)
        let imported = try PresetStore.importPreset(data: data)
        XCTAssertEqual(imported.name, "ملعب ليلي 06")
        XCTAssertEqual(imported.edit, edit)
    }

    func testPresetStoreClampClipsOutliers() {
        var wild = EditSettings()
        wild.exposure = 99
        wild.contrast = 500
        wild.saturation = -500
        wild.sharpness = 999
        wild.noiseReduction = -50
        wild.straighten = 90
        wild.texture = 500
        wild.vignette = -500
        wild.chromaticAberration = 500
        wild.curvePoints = [CurvePoint(x: -1, y: 2),
                            CurvePoint(x: 2, y: -1)]
        wild.crop.width = 5
        wild.crop.height = -1

        let clamped = PresetStore.clamp(wild)
        XCTAssertLessThanOrEqual(clamped.exposure, 3)
        XCTAssertLessThanOrEqual(clamped.contrast, 100)
        XCTAssertGreaterThanOrEqual(clamped.saturation, -100)
        XCTAssertLessThanOrEqual(clamped.sharpness, 100)
        XCTAssertGreaterThanOrEqual(clamped.noiseReduction, 0)
        XCTAssertLessThanOrEqual(abs(clamped.straighten), 15)
        XCTAssertLessThanOrEqual(abs(clamped.texture), 100)
        XCTAssertLessThanOrEqual(abs(clamped.vignette), 100)
        XCTAssertLessThanOrEqual(abs(clamped.chromaticAberration), 100)
        for point in clamped.curvePoints {
            XCTAssertTrue((0...1).contains(point.x))
            XCTAssertTrue((0...1).contains(point.y))
        }
        XCTAssertLessThanOrEqual(clamped.crop.width, 1)
        XCTAssertGreaterThanOrEqual(clamped.crop.height, 0)

        // القيم السليمة لا يمسّها القصّ
        var sane = EditSettings()
        sane.exposure = 0.5
        sane.contrast = -20
        XCTAssertEqual(PresetStore.clamp(sane), sane)
    }

    // MARK: - نسخ مجموعات التعديل

    private func makeSource() -> EditSettings {
        var source = EditSettings()
        source.exposure = 0.8
        source.contrast = 30
        source.highlights = -40
        source.shadows = 35
        source.temperature = 500
        source.saturation = 25
        source.hsl.red.saturation = 50
        source.grading.shadows.strength = 40
        source.curvePoints = [CurvePoint(x: 0, y: 0.1),
                               CurvePoint(x: 1, y: 0.9)]
        source.texture = 45
        source.vignette = -30
        source.sharpness = 70
        source.noiseReduction = 60
        source.colorNoiseReduction = 55
        source.noiseMode = .fast
        source.straighten = 2.5
        source.crop.width = 0.75
        source.crop.aspectName = "4:5"
        source.lensCorrection = true
        source.chromaticAberration = 65
        return source
    }

    private func makeTarget() -> EditSettings {
        var target = EditSettings()
        target.exposure = -0.2
        target.saturation = -10
        target.texture = 5
        target.sharpness = 20
        target.noiseReduction = 10
        target.crop.width = 0.9
        return target
    }

    func testEditClipboardCopiesOnlySelectedGroups() {
        let source = makeSource()
        let target = makeTarget()

        // الإضاءة فقط: تنتقل، واللون والتأثيرات تبقى للهدف
        let lightOnly = EditClipboard.applying(
            groups: [.light], from: source, to: target)
        XCTAssertEqual(lightOnly.exposure, source.exposure)
        XCTAssertEqual(lightOnly.contrast, source.contrast)
        XCTAssertEqual(lightOnly.highlights, source.highlights)
        XCTAssertEqual(lightOnly.shadows, source.shadows)
        XCTAssertEqual(lightOnly.saturation, target.saturation)
        XCTAssertEqual(lightOnly.texture, target.texture)
        XCTAssertEqual(lightOnly.noiseReduction, target.noiseReduction)
        XCTAssertEqual(lightOnly.crop, target.crop)

        // اللون فقط: حرارة وتشبع وHSL وتدرج، دون إضاءة
        let colorOnly = EditClipboard.applying(
            groups: [.color], from: source, to: target)
        XCTAssertEqual(colorOnly.temperature, source.temperature)
        XCTAssertEqual(colorOnly.saturation, source.saturation)
        XCTAssertEqual(colorOnly.hsl, source.hsl)
        XCTAssertEqual(colorOnly.grading, source.grading)
        XCTAssertEqual(colorOnly.exposure, target.exposure)

        // المنحنى والتأثيرات والتفاصيل
        let curveEffectsDetail = EditClipboard.applying(
            groups: [.curve, .effects, .detail],
            from: source, to: target)
        XCTAssertEqual(curveEffectsDetail.curvePoints, source.curvePoints)
        XCTAssertEqual(curveEffectsDetail.texture, source.texture)
        XCTAssertEqual(curveEffectsDetail.vignette, source.vignette)
        XCTAssertEqual(curveEffectsDetail.sharpness, source.sharpness)
        XCTAssertEqual(curveEffectsDetail.exposure, target.exposure)
        XCTAssertEqual(curveEffectsDetail.noiseReduction,
                       target.noiseReduction)

        // النويز والقص والبصريات
        let noiseCropOptics = EditClipboard.applying(
            groups: [.noise, .crop, .optics],
            from: source, to: target)
        XCTAssertEqual(noiseCropOptics.noiseReduction,
                       source.noiseReduction)
        XCTAssertEqual(noiseCropOptics.colorNoiseReduction,
                       source.colorNoiseReduction)
        XCTAssertEqual(noiseCropOptics.noiseMode, source.noiseMode)
        XCTAssertEqual(noiseCropOptics.crop, source.crop)
        XCTAssertEqual(noiseCropOptics.straighten, source.straighten)
        XCTAssertEqual(noiseCropOptics.lensCorrection,
                       source.lensCorrection)
        XCTAssertEqual(noiseCropOptics.chromaticAberration,
                       source.chromaticAberration)
        XCTAssertEqual(noiseCropOptics.saturation, target.saturation)
    }

    func testBatchPastePreservesGeometryAndLocalEditsUnlessRequested() {
        var source = makeSource()
        source.maskEnabled = true
        source.maskExposure = 1
        let target = makeTarget()
        let pasted = EditClipboard.applying(groups: EditGroup.defaults,
                                           from: source, to: target)
        XCTAssertEqual(pasted.texture, source.texture)
        XCTAssertEqual(pasted.crop, target.crop)
        XCTAssertEqual(pasted.straighten, target.straighten)
        XCTAssertEqual(pasted.maskEnabled, target.maskEnabled)
        XCTAssertEqual(pasted.maskExposure, target.maskExposure)
        let masks = EditClipboard.applying(groups: [.masks], from: source, to: target)
        XCTAssertEqual(masks.maskExposure, source.maskExposure)
        XCTAssertEqual(masks.texture, target.texture)
    }

    func testEditClipboardEmptyAndAllGroups() {
        let source = makeSource()
        let target = makeTarget()

        XCTAssertEqual(
            EditClipboard.applying(groups: [], from: source, to: target),
            target,
            "بلا مجموعات يبقى الهدف كما هو")

        XCTAssertEqual(
            EditClipboard.applying(groups: Set(EditGroup.allCases),
                                   from: source, to: target),
            source,
            "كل المجموعات تنسخ الوصفة كاملة")
        XCTAssertEqual(Set(EditGroup.allCases),
                       [.light, .color, .curve, .effects,
                        .detail, .noise, .crop, .optics, .masks])
    }
}
