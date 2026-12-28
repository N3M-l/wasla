import XCTest
import UIKit
@testable import Wasla

final class WaslaTests: XCTestCase {

    // MARK: - مستخرج المعاينة المدمجة

    /// يبني مقطع JPEG اصطناعيًا بالحد الأدنى الذي يقبله المحلّل:
    /// SOI + SOF + SOS + بيانات + EOI.
    private func jpegSegment(marker: UInt8, width: Int, height: Int,
                             precision: UInt8 = 8, components: UInt8 = 3) -> Data {
        var bytes: [UInt8] = [0xFF, 0xD8]                       // SOI
        // SOF: الطول 8 + 3*components، ثم دقة/ارتفاع/عرض/مكونات
        let sofLength = 8 + 3 * Int(components)
        bytes += [0xFF, marker, UInt8(sofLength >> 8), UInt8(sofLength & 0xFF),
                  precision,
                  UInt8(height >> 8), UInt8(height & 0xFF),
                  UInt8(width >> 8), UInt8(width & 0xFF),
                  components]
        for _ in 0..<components { bytes += [1, 0x11, 0] }
        bytes += [0xFF, 0xDA, 0x00, 0x08, 1, 1, 0, 0, 0x3F, 0x00]  // SOS
        bytes += [0x11, 0x22, 0x33]                                // بيانات مضغوطة
        bytes += [0xFF, 0xD9]                                      // EOI
        return Data(bytes)
    }

    func testExtractorPicksLargestDisplayablePreview() {
        let small = jpegSegment(marker: 0xC0, width: 640, height: 480)
        let large = jpegSegment(marker: 0xC0, width: 6000, height: 4000)
        let container = Data([0x00, 0x01]) + small + Data([0x02]) + large
        let result = EmbeddedPreviewExtractor.extract(from: container)
        XCTAssertEqual(result?.size, CGSize(width: 6000, height: 4000))
        XCTAssertEqual(result?.data, large)
    }

    func testExtractorRejectsRawSOF3Segment() {
        // SOF3 بعمق 14 ومكونين = بيانات RAW الخام، تظهر سوداء إن قُبلت
        let raw = jpegSegment(marker: 0xC3, width: 6000, height: 4000,
                              precision: 14, components: 2)
        XCTAssertNil(EmbeddedPreviewExtractor.extract(from: raw))
    }

    func testExtractorReturnsNilForGarbage() {
        XCTAssertNil(EmbeddedPreviewExtractor.extract(from: Data([0x00, 0x11, 0x22])))
        XCTAssertNil(EmbeddedPreviewExtractor.extract(from: Data()))
    }

    // MARK: - التعديلات والبريستات

    func testNeutralEditSettings() {
        XCTAssertTrue(EditSettings().isNeutral)
        var edit = EditSettings()
        edit.exposure = 0.5
        XCTAssertFalse(edit.isNeutral)
    }

    /// «قبل» في المقارنة: هندسة فقط بنفس القص والاستقامة،
    /// وكل تعديلات اللون والإضاءة صفر حتى يطابق الإطار.
    func testGeometryOnlyKeepsCropAndStraightenOnly() {
        var edit = EditSettings()
        edit.exposure = 1.2
        edit.contrast = 40
        edit.saturation = -30
        edit.noiseReduction = 60
        edit.straighten = 1.4
        edit.crop.x = 0.1
        edit.crop.y = 0.05
        edit.crop.width = 0.8
        edit.crop.height = 0.9
        edit.crop.flipHorizontal = true
        let before = edit.geometryOnly
        XCTAssertEqual(before.crop, edit.crop)
        XCTAssertEqual(before.straighten, 1.4)
        XCTAssertEqual(before.exposure, 0)
        XCTAssertEqual(before.contrast, 0)
        XCTAssertEqual(before.saturation, 0)
        XCTAssertEqual(before.noiseReduction, 0)
        var expected = EditSettings()
        expected.crop = edit.crop
        expected.straighten = 1.4
        XCTAssertEqual(before, expected)
    }

    func testPresetLibraryIntegrity() {
        XCTAssertEqual(PresetLibrary.all.count, 17)
        let names = PresetLibrary.all.map(\.name)
        XCTAssertEqual(Set(names).count, names.count, "أسماء البريستات يجب أن تكون فريدة")
        for preset in PresetLibrary.all {
            XCTAssertFalse(preset.edit.isNeutral, "بريست «\(preset.name)» بلا أثر")
        }
    }

    // MARK: - صيغ RAW

    func testRawFormatDetection() {
        XCTAssertTrue(RawFormat.isRaw(extension: "CR3"))
        XCTAssertTrue(RawFormat.isRaw(extension: "nef"))
        XCTAssertTrue(RawFormat.isRaw(extension: "ARW"))
        XCTAssertFalse(RawFormat.isRaw(extension: "JPG"))
        XCTAssertEqual(RawFormat.brandID(forExtension: "RAF"), "fujifilm")
        XCTAssertNil(RawFormat.brandID(forExtension: "PNG"))
    }

    // MARK: - العدّادات والأخطاء

    func testOperationTally() {
        var tally = OperationTally()
        tally.recordSuccess(); tally.recordSuccess()
        tally.recordFailure()
        tally.recordSkipped()
        XCTAssertEqual(tally.total, 4)
        XCTAssertTrue(tally.summary(action: "الاستيراد").contains("نجح 2"))
    }

    func testErrorDescriptionsAreArabicAndPresent() {
        let errors: [WaslaError] = [
            .fileReadFailed(name: "a.CR3"),
            .fileWriteFailed(name: "b.jpg"),
            .noPreview(name: "c.NEF"),
            .renderFailed(name: "d.ARW"),
            .unsupportedFormat(extension: "XYZ"),
            .unsupportedRaw(name: "f.CR3", format: "CR3"),
            .exportFailed(name: "e.jpg"),
            .importFailed(reason: "سبب"),
        ]
        for error in errors {
            XCTAssertFalse((error.errorDescription ?? "").isEmpty)
        }
    }

    // MARK: - التسمية الفريدة والتصدير

    func testUniqueFileNameAvoidsExisting() {
        let dir = URL(fileURLWithPath: "/tmp/wasla-test")
        let existing: Set<String> = ["IMG_1-edited.jpg", "IMG_1-edited-2.jpg"]
        let url = UniqueFileName.uniqueURL(in: dir, baseName: "IMG_1-edited",
                                           pathExtension: "jpg") {
            existing.contains($0.lastPathComponent)
        }
        XCTAssertEqual(url.lastPathComponent, "IMG_1-edited-3.jpg")
    }

    func testExportNeverOverwritesSameName() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("wasla-export-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        var photo = PhotoItem(fileName: "IMG_0001.CR3", format: "CR3", fileSize: 3)
        photo.previewData = Data([0xFF, 0xD8, 0xFF])
        let first = try ExportService.exportEdited(photo, directory: dir)
        let second = try ExportService.exportEdited(photo, directory: dir)
        XCTAssertNotEqual(first, second)
        XCTAssertTrue(FileManager.default.fileExists(atPath: first.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.path))
        XCTAssertEqual(try Data(contentsOf: first), photo.previewData)
    }

    func testExportWithoutPreviewThrows() {
        let photo = PhotoItem(fileName: "IMG_0002.CR3", format: "CR3", fileSize: 0)
        // المرحلة 05: RAW بلا أصل وبلا معاينة رسالته صريحة عن RAW
        XCTAssertThrowsError(try ExportService.exportEdited(photo)) { error in
            XCTAssertEqual(error as? WaslaError,
                           .unsupportedRaw(name: "IMG_0002.CR3", format: "CR3"))
        }
    }

    // MARK: - مرجع المحرر: تراجع/إعادة وEXIF والأبيض/الأسود

    func testEditHistoryUndoRedo() {
        var history = EditHistory()
        let start = EditSnapshot(edit: EditSettings(), presetName: nil)
        var edited = EditSettings()
        edited.exposure = 0.35
        let after = EditSnapshot(edit: edited, presetName: nil)
        XCTAssertFalse(history.canUndo)
        history.record(before: start, current: start)
        XCTAssertFalse(history.canUndo, "لا تاريخ لتغيير معدوم")
        history.record(before: start, current: after)
        XCTAssertTrue(history.canUndo)
        XCTAssertEqual(history.undo(current: after), start)
        XCTAssertTrue(history.canRedo)
        XCTAssertEqual(history.redo(current: start), after)
        XCTAssertFalse(history.canRedo)
        history.reset()
        XCTAssertFalse(history.canUndo)
    }

    func testPhotoExifFormattingOnlyRealValues() {
        var exif = PhotoExif()
        XCTAssertTrue(exif.isEmpty)
        XCTAssertEqual(exif.stripParts, [])
        exif.iso = 3200
        exif.focalLengthMM = 400
        exif.aperture = 2.8
        exif.exposureSeconds = 1.0 / 1600
        XCTAssertEqual(exif.stripParts,
                       ["ISO 3200", "400mm", "ƒ/2.8", "1/1600s"])
        XCTAssertEqual(PhotoExif.shutterText(2), "2s")
        XCTAssertNil(PhotoExif.read(previewData: Data([0x00, 0x01]),
                                     originalURL: nil, fallbackISO: nil),
                     "بيانات تالفة لا تخترع EXIF")
        XCTAssertEqual(PhotoExif.read(previewData: nil, originalURL: nil,
                                      fallbackISO: 800)?.iso, 800)
    }

    func testWhitesBlacksActuallyRender() throws {
        // صورة رمادية صغيرة مولدة فعليًا: الأبيض/الأسود يجب أن
        // يغيّرا البكسلات، لا أن يكونا منزلقين ميتين.
        let size = CGSize(width: 32, height: 32)
        let renderer = UIGraphicsImageRenderer(size: size)
        let gray = renderer.image { context in
            UIColor(white: 0.5, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
        let data = try XCTUnwrap(gray.jpegData(compressionQuality: 1))
        var edit = EditSettings()
        edit.whites = 100
        edit.blacks = 100
        let rendered = try XCTUnwrap(ImageEditor.render(data: data,
                                                        edit: edit))
        let neutral = try XCTUnwrap(ImageEditor.render(data: data,
                                                       edit: EditSettings()))
        XCTAssertNotEqual(rendered.jpegData(compressionQuality: 1),
                          neutral.jpegData(compressionQuality: 1))
    }
}
