import XCTest
import UIKit
@testable import Wasla

/// ملاحظات المستخدم 5 و7: التدوير والقلب يعملان فعليًا في
/// الرسم (لا مجرد قيم وصفة)، والبصريات بمفتاحين لهما أثر
/// حقيقي على أي مصدر. صورة غير متماثلة وبكسلات مفحوصة.
final class EditorNotes58Tests: XCTestCase {

    /// يسار أحمر ويمين أزرق وشريط علوي أخضر — أي قلب أو
    /// تدوير يغيّر مواضع الألوان بصورة قابلة للقياس.
    private func asymmetricPNG(width: Int = 200,
                               height: Int = 100) -> Data {
        let size = CGSize(width: width, height: height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let image = renderer.image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0,
                                width: width / 2, height: height))
            UIColor.blue.setFill()
            context.fill(CGRect(x: width / 2, y: 0,
                                width: width / 2, height: height))
            UIColor.green.setFill()
            context.fill(CGRect(x: 0, y: 0, width: width,
                                height: height / 5))
        }
        return image.pngData()!
    }

    /// لون بكسل بإحداثيات معيارية من الأعلى يسارًا.
    private func pixel(_ image: UIImage, x: Double,
                       y: Double) -> (r: Double, g: Double, b: Double) {
        let cg = image.cgImage!
        let width = cg.width
        let height = cg.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let context = CGContext(
            data: &pixels, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        // ذاكرة سياق البتات صفها الأول أعلى الصورة أصلًا؛
        // قلب إضافي هنا كان يعكس y فيقرأ الشريط الأخضر
        // أسفل والتدوير بعكس اتجاهه (بناء 13)
        context.draw(cg, in: CGRect(x: 0, y: 0,
                                    width: width, height: height))
        let px = min(width - 1, max(0, Int(x * Double(width))))
        let py = min(height - 1, max(0, Int(y * Double(height))))
        let offset = (py * width + px) * 4
        return (Double(pixels[offset]) / 255,
                Double(pixels[offset + 1]) / 255,
                Double(pixels[offset + 2]) / 255)
    }

    func testFlipHorizontalMirrorsPixels() throws {
        var edit = EditSettings()
        edit.crop.flipHorizontal = true
        let rendered = try XCTUnwrap(
            ImageEditor.render(data: asymmetricPNG(), edit: edit))
        XCTAssertEqual(rendered.size.width, 200, accuracy: 1)
        XCTAssertEqual(rendered.size.height, 100, accuracy: 1)
        // اليسار صار أزرق واليمين أحمر، والشريط الأخضر باقٍ أعلى
        let left = pixel(rendered, x: 0.25, y: 0.6)
        let right = pixel(rendered, x: 0.75, y: 0.6)
        XCTAssertGreaterThan(left.b, 0.7)
        XCTAssertGreaterThan(right.r, 0.7)
        XCTAssertGreaterThan(pixel(rendered, x: 0.5, y: 0.1).g, 0.5)
    }

    func testFlipVerticalMirrorsPixels() throws {
        var edit = EditSettings()
        edit.crop.flipVertical = true
        let rendered = try XCTUnwrap(
            ImageEditor.render(data: asymmetricPNG(), edit: edit))
        // الشريط الأخضر نزل أسفل، والأحمر بقي يسارًا
        XCTAssertGreaterThan(pixel(rendered, x: 0.5, y: 0.9).g, 0.5)
        XCTAssertGreaterThan(pixel(rendered, x: 0.25, y: 0.4).r, 0.7)
        XCTAssertGreaterThan(pixel(rendered, x: 0.75, y: 0.4).b, 0.7)
    }

    func testQuarterTurnSwapsDimensionsAndRotates() throws {
        var edit = EditSettings()
        edit.crop.quarterTurns = 1
        let rendered = try XCTUnwrap(
            ImageEditor.render(data: asymmetricPNG(), edit: edit))
        XCTAssertEqual(rendered.size.width, 100, accuracy: 1)
        XCTAssertEqual(rendered.size.height, 200, accuracy: 1)
        // تدوير عقارب الساعة: الأحمر اليساري يصعد أعلى،
        // والأزرق اليميني ينزل أسفل
        XCTAssertGreaterThan(pixel(rendered, x: 0.5, y: 0.25).r, 0.7)
        XCTAssertGreaterThan(pixel(rendered, x: 0.5, y: 0.75).b, 0.7)
    }

    func testGeometryAccumulatesWithCropAndStraighten() throws {
        var edit = EditSettings()
        edit.straighten = 2
        edit.crop.x = 0.1
        edit.crop.y = 0.1
        edit.crop.width = 0.8
        edit.crop.height = 0.8
        edit.crop.flipHorizontal = true
        edit.crop.quarterTurns = 1
        let rendered = try XCTUnwrap(
            ImageEditor.render(data: asymmetricPNG(), edit: edit))
        XCTAssertGreaterThan(rendered.size.width, 0)
        XCTAssertGreaterThan(rendered.size.height, 0)
        // بعد القص والتدوير الربعي الطول أكبر من العرض
        XCTAssertGreaterThan(rendered.size.height, rendered.size.width)
    }

    func testChromaticAberrationToggleHasRealEffect() throws {
        // حافة حادة أبيض/أسود بهالة وردية على الحد
        let size = CGSize(width: 200, height: 100)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor.black.setFill()
            context.fill(CGRect(x: 104, y: 0, width: 96, height: 100))
            UIColor.magenta.setFill()
            context.fill(CGRect(x: 98, y: 0, width: 6, height: 100))
        }
        let data = image.pngData()!
        let plain = try XCTUnwrap(
            ImageEditor.render(data: data, edit: EditSettings()))
        var edit = EditSettings()
        edit.chromaticAberration = 100
        let cleaned = try XCTUnwrap(
            ImageEditor.render(data: data, edit: edit))
        func fringeSaturation(_ img: UIImage) -> Double {
            let p = pixel(img, x: 0.505, y: 0.5)
            return max(p.r, p.g, p.b) - min(p.r, p.g, p.b)
        }
        XCTAssertLessThan(fringeSaturation(cleaned),
                          fringeSaturation(plain),
                          "إزالة الانحراف يجب أن تخفف هالة الحافة")
    }

    func testLensCorrectionHasRealEffectSameSize() throws {
        let data = asymmetricPNG()
        let plain = try XCTUnwrap(
            ImageEditor.render(data: data, edit: EditSettings()))
        var edit = EditSettings()
        edit.lensCorrection = true
        let corrected = try XCTUnwrap(
            ImageEditor.render(data: data, edit: edit))
        XCTAssertEqual(corrected.size.width, plain.size.width,
                       accuracy: 1)
        XCTAssertEqual(corrected.size.height, plain.size.height,
                       accuracy: 1)
        // زاوية الصورة تتغير فعليًا (رفع تظليل/فك تشوه)
        let before = pixel(plain, x: 0.02, y: 0.6)
        let after = pixel(corrected, x: 0.02, y: 0.6)
        XCTAssertTrue(abs(before.r - after.r) > 0.01
                      || abs(before.b - after.b) > 0.01,
                      "تصحيح العدسة بلا أثر على البكسلات")
    }

    /// مساواة PhotoItem يجب أن ترى تغيير التعديل: مقارنة id
    /// وحده تجعل السلايدر يغيّر القيمة دون أن تراه الواجهة.
    func testPhotoItemEqualitySeesEditChange() {
        let base = PhotoItem(fileName: "A.CR2", format: "CR2",
                             fileSize: 1)
        var edited = base
        edited.edit.exposure = 1.5
        XCTAssertNotEqual(base, edited)
        var starred = base
        starred.isStarred = true
        XCTAssertNotEqual(base, starred)
        XCTAssertEqual(base, base)
    }
}
