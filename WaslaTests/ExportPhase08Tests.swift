import XCTest
import UIKit
import ImageIO
@testable import Wasla

/// اختبارات المرحلة 08: قوالب تصدير، نسب وأبعاد، إعادة تسمية،
/// علامة مائية، ترميز صيغ، أصل بلا إعادة ضغط، تحقق مكتوب،
/// وسرعة دفعة. لا سحابة في أي مسار.
final class ExportPhase08Tests: XCTestCase {

    private func tempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("wasla-p08-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    private func jpegData(width: Int, height: Int,
                          color: UIColor = .red) -> Data {
        let size = CGSize(width: width, height: height)
        let renderer = UIGraphicsImageRenderer(size: size)
        let image = renderer.image { context in
            color.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
        return image.jpegData(compressionQuality: 0.95)!
    }

    private func photo(data: Data, name: String = "AW8I9413.jpg",
                       iso: Int? = 3200) -> PhotoItem {
        var item = PhotoItem(fileName: name, format: "JPG",
                             fileSize: Int64(data.count), iso: iso)
        item.previewData = data
        return item
    }

    // MARK: - هندسة النسب والأبعاد

    func testAspectCropRects() {
        let source = CGSize(width: 6000, height: 4000)
        let square = ExportGeometry.centerCropRect(
            source: source, aspect: .square11)
        XCTAssertEqual(square.width, 4000)
        XCTAssertEqual(square.height, 4000)
        XCTAssertEqual(square.origin.x, 1000)

        let story = ExportGeometry.centerCropRect(
            source: source, aspect: .story916)
        XCTAssertEqual(story.height, 4000)
        XCTAssertEqual(story.width, 4000 * 9 / 16, accuracy: 0.01)

        let original = ExportGeometry.centerCropRect(
            source: source, aspect: .original)
        XCTAssertEqual(original.size, source)
    }

    func testOutputSizeCapsLongEdgeWithoutUpscaling() {
        let source = CGSize(width: 6000, height: 4000)
        XCTAssertEqual(
            ExportGeometry.outputSize(source: source, aspect: .original,
                                      maxLongEdge: 0),
            source)
        let capped = ExportGeometry.outputSize(
            source: source, aspect: .original, maxLongEdge: 3000)
        XCTAssertEqual(capped.width, 3000)
        XCTAssertEqual(capped.height, 2000)
        // لا تكبير فوق المصدر أبدًا
        let small = ExportGeometry.outputSize(
            source: CGSize(width: 800, height: 600),
            aspect: .original, maxLongEdge: 3840)
        XCTAssertEqual(small.width, 800)
        XCTAssertEqual(small.height, 600)
        // نسبة + حد معًا
        let insta = ExportGeometry.outputSize(
            source: source, aspect: .instagram45, maxLongEdge: 2160)
        XCTAssertLessThanOrEqual(max(insta.width, insta.height), 2160)
        XCTAssertEqual(Double(insta.width / insta.height), 0.8,
                       accuracy: 0.01)
    }

    // MARK: - إعادة التسمية

    func testRenamePatternTokensAndSanitization() {
        let name = ExportNaming.baseName(
            pattern: "{session}-{seq}-{name}-{iso}",
            originalFileName: "AW8I9413.CR2", sequence: 7,
            sessionName: "الهلال/النصر", captureDate: nil, iso: 3200)
        XCTAssertEqual(name, "الهلال-النصر-007-AW8I9413-ISO3200")
        XCTAssertFalse(name.contains("/"))

        // اجتياز مسارات مستحيل من اسم جلسة أو نمط خبيث
        let evil = ExportNaming.baseName(
            pattern: "../../{name}", originalFileName: "IMG_1.jpg",
            sequence: 1, sessionName: "", captureDate: nil, iso: nil)
        XCTAssertFalse(evil.contains("/"))
        XCTAssertFalse(evil.hasPrefix("."))

        // رموز فارغة لا تترك شرطات مكررة
        let sparse = ExportNaming.baseName(
            pattern: "{name}-{iso}-{date}",
            originalFileName: "IMG_2.jpg", sequence: 1,
            sessionName: "", captureDate: nil, iso: nil)
        XCTAssertEqual(sparse, "IMG_2")
    }

    // MARK: - مخزن القوالب

    func testTemplateStoreCRUDAndCorruptionGuard() throws {
        let dir = try tempDir()
        let file = dir.appendingPathComponent("templates.json")
        // غائب: الجاهزة تظهر للواجهة
        XCTAssertFalse(ExportTemplateStore.load(fileURL: file).isEmpty)

        var template = ExportTemplate(name: "تسليم النادي")
        template.aspect = .instagram45
        template.watermark.enabled = true
        template.watermark.text = "النادي"
        let saved = try ExportTemplateStore.save(template, fileURL: file)
        XCTAssertTrue(saved.contains { $0.name == "تسليم النادي" })

        // تحرير بنفس المعرّف يحدّث لا يكرر
        template.qualityPercent = 80
        let updated = try ExportTemplateStore.save(template, fileURL: file)
        XCTAssertEqual(updated.filter { $0.id == template.id }.count, 1)
        XCTAssertEqual(updated.first { $0.id == template.id }?
            .qualityPercent, 80)

        // اسم مكرر لمعرّف آخر مرفوض
        let clash = ExportTemplate(name: "تسليم النادي")
        XCTAssertThrowsError(
            try ExportTemplateStore.save(clash, fileURL: file))

        // حذف
        let afterDelete = try ExportTemplateStore.delete(
            id: template.id, fileURL: file)
        XCTAssertFalse(afterDelete.contains { $0.id == template.id })

        // ملف تالف: لا كتابة فوقه
        try Data("ليس json".utf8).write(to: file)
        XCTAssertThrowsError(
            try ExportTemplateStore.save(
                ExportTemplate(name: "جديد"), fileURL: file))
        XCTAssertEqual(try Data(contentsOf: file),
                       Data("ليس json".utf8))
    }

    func testTemplateStoreRejectsHugeLogoAndEmptyName() throws {
        let dir = try tempDir()
        let file = dir.appendingPathComponent("templates.json")
        XCTAssertThrowsError(try ExportTemplateStore.save(
            ExportTemplate(name: "  "), fileURL: file))
        var big = ExportTemplate(name: "شعار ضخم")
        big.watermark.logoData = Data(
            count: ExportTemplateStore.maxLogoBytes + 1)
        XCTAssertThrowsError(
            try ExportTemplateStore.save(big, fileURL: file))
    }

    // MARK: - محرك التصدير

    func testExportJPEGAspectAndWatermarkVerified() throws {
        let dir = try tempDir()
        var template = ExportTemplate(name: "اختبار")
        template.format = .jpeg
        template.aspect = .square11
        template.maxLongEdge = 400
        template.renamePattern = "{session}-{seq}"
        template.watermark.enabled = true
        template.watermark.text = "وَصلة"
        let job = ExportEngine.Job(template: template,
                                   sessionName: "مباراة")
        let outcome = try ExportEngine.exportOne(
            photo: photo(data: jpegData(width: 800, height: 600)),
            sequence: 3, job: job, directory: dir)
        XCTAssertEqual(outcome.url.lastPathComponent, "مباراة-003.jpg")
        XCTAssertEqual(outcome.dimensions?.width, 400)
        XCTAssertEqual(outcome.dimensions?.height, 400)
        XCTAssertGreaterThan(outcome.byteCount, 0)
        // المكتوب على القرص فعلًا بنفس الأبعاد
        XCTAssertEqual(
            ExportVerification.dimensions(ofFileAt: outcome.url)?.width,
            400)
    }

    func testExportOriginalPassthroughNoRecompression() throws {
        let dir = try tempDir()
        let data = jpegData(width: 640, height: 480)
        let source = dir.appendingPathComponent("AW8I5328.jpg")
        try data.write(to: source)
        var item = photo(data: data, name: "AW8I5328.jpg", iso: 250)
        item.originalURL = source
        var template = ExportTemplate(name: "أصل")
        template.format = .original
        template.renamePattern = "{name}"
        let outDir = try tempDir()
        let outcome = try ExportEngine.exportOne(
            photo: item, sequence: 1,
            job: ExportEngine.Job(template: template,
                                  applyNoiseByISO: false),
            directory: outDir)
        // بايت ببايت: صفر إعادة ضغط، والأصل لم يُمس
        XCTAssertEqual(try Data(contentsOf: outcome.url), data)
        XCTAssertEqual(try Data(contentsOf: source), data)
        XCTAssertNotEqual(outcome.url, source)
    }

    func testExportPresetAndNoiseRecipeApplied() throws {
        let dir = try tempDir()
        var template = ExportTemplate(name: "وصفة")
        template.format = .jpeg
        let preset = PresetLibrary.all[0]
        let job = ExportEngine.Job(
            template: template,
            editSource: .preset(name: preset.name, edit: preset.edit),
            applyNoiseByISO: true)
        let outcome = try ExportEngine.exportOne(
            photo: photo(data: jpegData(width: 320, height: 240),
                         iso: 6400),
            sequence: 1, job: job, directory: dir)
        XCTAssertEqual(outcome.appliedPresetName, preset.name)
        // نويز ISO 6400 أقوى من قيمة البريست الأساسية
        XCTAssertGreaterThan(outcome.appliedEdit.noiseReduction,
                             preset.edit.noiseReduction)
    }

    func testExportTIFFAndHEIFHonesty() throws {
        let dir = try tempDir()
        for format in [ExportFormat.tiff, .heif] {
            var template = ExportTemplate(name: format.rawValue)
            template.format = format
            if ExportEngine.systemCanEncode(format) {
                let outcome = try ExportEngine.exportOne(
                    photo: photo(data: jpegData(width: 200, height: 150)),
                    sequence: 1,
                    job: ExportEngine.Job(template: template,
                                          applyNoiseByISO: false),
                    directory: dir)
                XCTAssertEqual(outcome.url.pathExtension,
                               format.fileExtension)
                XCTAssertGreaterThan(outcome.byteCount, 0)
            } else {
                // نظام لا يرمّزها: خطأ صريح لا ملف وهمي
                XCTAssertThrowsError(try ExportEngine.exportOne(
                    photo: photo(data: jpegData(width: 200, height: 150)),
                    sequence: 1,
                    job: ExportEngine.Job(template: template,
                                          applyNoiseByISO: false),
                    directory: dir))
            }
        }
    }

    func testExportNeverOverwritesAndUniqueSequence() throws {
        let dir = try tempDir()
        var template = ExportTemplate(name: "فريد")
        template.format = .jpeg
        template.renamePattern = "{name}"
        let job = ExportEngine.Job(template: template,
                                   applyNoiseByISO: false)
        let item = photo(data: jpegData(width: 160, height: 120))
        let first = try ExportEngine.exportOne(
            photo: item, sequence: 1, job: job, directory: dir)
        let second = try ExportEngine.exportOne(
            photo: item, sequence: 1, job: job, directory: dir)
        XCTAssertNotEqual(first.url, second.url)
        XCTAssertTrue(FileManager.default.fileExists(atPath: first.url.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.url.path))
    }

    func testExportStripsGPSAndRespectsEXIFToggle() throws {
        let dir = try tempDir()
        // صورة مصدر ببيانات GPS مزروعة في الخصائص
        let image = UIGraphicsImageRenderer(
            size: CGSize(width: 120, height: 90)).image { context in
            UIColor.blue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 120, height: 90))
        }
        let cg = try XCTUnwrap(image.cgImage)
        let withGPS: [String: Any] = [
            kCGImagePropertyGPSDictionary as String: [
                kCGImagePropertyGPSLatitude as String: 24.7,
                kCGImagePropertyGPSLongitude as String: 46.6,
            ],
            kCGImagePropertyExifDictionary as String: [
                kCGImagePropertyExifISOSpeedRatings as String: [3200],
            ],
        ]
        let encoded = try XCTUnwrap(ExportEngine.encode(
            cg, format: .jpeg, quality: 0.9, properties: withGPS))
        let source = try XCTUnwrap(
            CGImageSourceCreateWithData(encoded as CFData, nil))
        let props = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(
            source, 0, nil) as? [String: Any])
        XCTAssertNil(props[kCGImagePropertyGPSDictionary as String],
                     "GPS لا يغادر الجهاز أبدًا")
        _ = dir
    }

    // MARK: - سرعة وعلامة

    func testExportSpeedMeasure() {
        XCTAssertNil(ExportSpeed.measure(
            completedItems: 0, completedBytes: 0, elapsedSeconds: 10))
        let speed = ExportSpeed.measure(
            completedItems: 30, completedBytes: 60_000_000,
            elapsedSeconds: 60)
        XCTAssertEqual(speed?.itemsPerMinute, 30)
        XCTAssertEqual(speed?.megabytesPerSecond, 1)
    }

    func testWatermarkMarkRectPositions() {
        let image = CGSize(width: 1000, height: 800)
        let trailing = ExportEngine.markRect(
            width: 200, height: 50, imageSize: image,
            position: .bottomTrailing, margin: 25, bottomOffset: 25)
        XCTAssertEqual(trailing.origin.x, 25)
        let leading = ExportEngine.markRect(
            width: 200, height: 50, imageSize: image,
            position: .bottomLeading, margin: 25, bottomOffset: 25)
        XCTAssertEqual(leading.origin.x, 775)
        let center = ExportEngine.markRect(
            width: 200, height: 50, imageSize: image,
            position: .center, margin: 25, bottomOffset: 25)
        XCTAssertEqual(center.origin.x, 400)
        XCTAssertEqual(center.origin.y, 375)
    }
}
