import Foundation
import ImageIO
import UIKit
import Photos
import UniformTypeIdentifiers

/// تصدير بكامل الدقة من المصدر الصحيح (المرحلة 05):
///
/// - RAW يدعمه النظام: فكّ الأصل نفسه بـ CIRAWFilter كامل
///   الدقة وتطبيق الوصفة فوقه — لا المعاينة المدمجة أبدًا.
/// - RAW لا يدعمه النظام: المعاينة المدمجة إن وجدت، موسومة
///   «معاينة JPEG مدمجة فقط» في النتيجة والواجهة، وبلا معاينة
///   خطأ عربي صريح. لا ادعاء RAW عند استخدام JPEG.
/// - JPEG/HEIF/TIFF: الأصل نفسه؛ بلا تعديل يُسلَّم كما هو صفر
///   إعادة ضغط، وبالتعديل يُرسم من الأصل كامل الدقة.
/// - بعد الكتابة يُتحقق من أبعاد الملف المكتوب فعلًا مقابل
///   المتوقع؛ فشل التحقق يحذف الناتج ويرمي خطأ بدل تسليم
///   ملف ناقص بصمت.
///
/// كل تصدير باسم فريد لا يستبدل ملفًا موجودًا، وكتابة ذرية،
/// والأخطاء تُرمى لا تُبتلع. الأصل لا يُعدَّل ولا يُحذف أبدًا.
enum ExportService {

    struct ExportResult: Sendable {
        var url: URL
        /// المسار الفعلي المستخدم — للوسم الصادق في الواجهة
        var path: RenderPath
        /// أبعاد الملف المصدّر كما قُرئت من رأسه بعد الكتابة
        var dimensions: CGSize?
    }

    /// يكتب الصورة المعدّلة في ملف مؤقت فريد الاسم جاهز للمشاركة.
    static func exportEdited(_ photo: PhotoItem,
                             directory: URL = FileManager.default.temporaryDirectory) throws -> URL {
        try exportEditedDetailed(photo, directory: directory).url
    }

    static func exportEditedDetailed(
        _ photo: PhotoItem,
        colorSpace: OutputColorSpace = .sRGB,
        directory: URL = FileManager.default.temporaryDirectory
    ) throws -> ExportResult {
        let hasOriginal = photo.originalURL.map {
            FileManager.default.fileExists(atPath: $0.path)
        } ?? false
        let decision = RawPathDecision.decide(
            format: photo.format,
            hasOriginal: hasOriginal,
            systemSupportsRaw: RawSupport.isSystemSupported(
                extension: photo.format),
            hasPreview: photo.previewData != nil)

        switch decision {
        case .rawOriginal:
            guard let originalURL = photo.originalURL else {
                throw WaslaError.noPreview(name: photo.fileName)
            }
            do {
                let rendered = try RawEngine.render(
                    url: originalURL, edit: photo.edit,
                    colorSpace: colorSpace)
                return try writeRendered(
                    rendered.cgImage, photo: photo, path: .rawOriginal,
                    colorSpace: colorSpace,
                    properties: PhotoExif.exportProperties(
                        fromOriginalAt: originalURL),
                    directory: directory)
            } catch let error as WaslaError {
                // النظام أعلن الدعم لكن فكّ هذا الملف بعينه فشل:
                // معاينة مدمجة موسومة إن وجدت، وإلا الخطأ نفسه.
                if photo.previewData != nil {
                    return try exportFromPreview(
                        photo, path: .embeddedPreview,
                        colorSpace: colorSpace, directory: directory)
                }
                throw error
            }
        case .embeddedPreviewOnly:
            return try exportFromPreview(
                photo, path: .embeddedPreview,
                colorSpace: colorSpace, directory: directory)
        case .standardOriginal:
            guard let originalURL = photo.originalURL else {
                throw WaslaError.noPreview(name: photo.fileName)
            }
            if photo.edit.isNeutral {
                // بلا تعديل: الأصل كما هو، صفر فقدان
                let ext = originalURL.pathExtension.lowercased()
                return try writePayload(
                    try readOriginal(originalURL, photo: photo),
                    photo: photo, path: .standardOriginal,
                    pathExtension: ext.isEmpty ? "jpg" : ext,
                    expectedDimensions: ExportVerification.dimensions(
                        ofFileAt: originalURL),
                    directory: directory)
            }
            let data = try readOriginal(originalURL, photo: photo)
            return try renderAndWrite(
                data: data, photo: photo, path: .standardOriginal,
                colorSpace: colorSpace,
                properties: PhotoExif.exportProperties(
                    fromOriginalAt: originalURL),
                directory: directory)
        case .previewOnly:
            return try exportFromPreview(
                photo, path: .previewOnly,
                colorSpace: colorSpace, directory: directory)
        case .unsupported:
            if RawPathDecision.isKnownFormat(photo.format) {
                if RawFormat.isRaw(extension: photo.format) {
                    throw WaslaError.unsupportedRaw(
                        name: photo.fileName,
                        format: photo.format.uppercased())
                }
                throw WaslaError.noPreview(name: photo.fileName)
            }
            throw WaslaError.unsupportedFormat(
                extension: photo.format.uppercased())
        }
    }

    // MARK: - مسارات داخلية

    private static func readOriginal(_ url: URL,
                                     photo: PhotoItem) throws -> Data {
        do {
            return try Data(contentsOf: url, options: [.mappedIfSafe])
        } catch {
            throw WaslaError.fileReadFailed(name: photo.fileName)
        }
    }

    /// تصدير من بيانات معاينة (مدمجة أو محفوظة) — موسوم دائمًا
    /// بمساره الحقيقي، وبلا تعديل تُسلَّم البيانات كما هي.
    private static func exportFromPreview(
        _ photo: PhotoItem, path: RenderPath,
        colorSpace: OutputColorSpace, directory: URL
    ) throws -> ExportResult {
        guard let data = photo.previewData else {
            throw WaslaError.noPreview(name: photo.fileName)
        }
        if photo.edit.isNeutral {
            return try writePayload(
                data, photo: photo, path: path, pathExtension: "jpg",
                expectedDimensions: dimensions(ofData: data),
                directory: directory)
        }
        return try renderAndWrite(
            data: data, photo: photo, path: path,
            colorSpace: colorSpace,
            properties: PhotoExif.exportProperties(
                fromOriginalAt: photo.originalURL),
            directory: directory)
    }

    private static func renderAndWrite(
        data: Data, photo: PhotoItem, path: RenderPath,
        colorSpace: OutputColorSpace, properties: [String: Any]?,
        directory: URL
    ) throws -> ExportResult {
        guard let cgImage = ImageEditor.renderCGImage(
            data: data, edit: photo.edit, colorSpace: colorSpace)
        else {
            throw WaslaError.renderFailed(name: photo.fileName)
        }
        return try writeRendered(cgImage, photo: photo, path: path,
                                 colorSpace: colorSpace,
                                 properties: properties,
                                 directory: directory)
    }

    private static func writeRendered(
        _ cgImage: CGImage, photo: PhotoItem, path: RenderPath,
        colorSpace: OutputColorSpace, properties: [String: Any]?,
        directory: URL
    ) throws -> ExportResult {
        guard let jpeg = encodeJPEG(cgImage, quality: 0.99,
                                    colorSpace: colorSpace,
                                    properties: properties)
        else {
            throw WaslaError.renderFailed(name: photo.fileName)
        }
        return try writePayload(
            jpeg, photo: photo, path: path, pathExtension: "jpg",
            expectedDimensions: CGSize(width: cgImage.width,
                                       height: cgImage.height),
            directory: directory)
    }

    /// كتابة ذرية باسم فريد ثم تحقق أبعاد الملف المكتوب فعلًا.
    /// أبعاد متوقعة مجهولة (بيانات بلا رأس قابل للقراءة) تعني
    /// تخطي التحقق لا اختلاق نجاحه.
    private static func writePayload(
        _ payload: Data, photo: PhotoItem, path: RenderPath,
        pathExtension: String, expectedDimensions: CGSize?,
        directory: URL
    ) throws -> ExportResult {
        let base = (photo.fileName as NSString).deletingPathExtension
            + "-edited"
        let url = UniqueFileName.uniqueURL(in: directory, baseName: base,
                                           pathExtension: pathExtension)
        do {
            try payload.write(to: url, options: [.atomic])
        } catch {
            throw WaslaError.fileWriteFailed(name: url.lastPathComponent)
        }
        let writtenDimensions = ExportVerification.dimensions(ofFileAt: url)
        if let expectedDimensions {
            guard let writtenDimensions,
                  ExportVerification.dimensionsMatch(
                    expected: expectedDimensions, actual: writtenDimensions)
            else {
                try? FileManager.default.removeItem(at: url)
                throw WaslaError.exportFailed(name: photo.fileName)
            }
        }
        return ExportResult(url: url, path: path,
                            dimensions: writtenDimensions)
    }

    private static func dimensions(ofData data: Data) -> CGSize? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0,
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil)
                as? [String: Any],
              let width = (props[kCGImagePropertyPixelWidth as String]
                as? NSNumber)?.doubleValue,
              let height = (props[kCGImagePropertyPixelHeight as String]
                as? NSNumber)?.doubleValue,
              width > 0, height > 0
        else { return nil }
        return CGSize(width: width, height: height)
    }

    /// ترميز JPEG عبر ImageIO بجودة محددة وملف ICC لفضاء اللون
    /// المطلوب وخصائص EXIF (بلا GPS — انظر PhotoExif).
    static func encodeJPEG(_ cgImage: CGImage, quality: Double,
                           colorSpace: OutputColorSpace,
                           properties: [String: Any]?) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data, UTType.jpeg.identifier as CFString, 1, nil)
        else { return nil }
        var options: [String: Any] = [
            kCGImageDestinationLossyCompressionQuality as String: quality,
            kCGImagePropertyOrientation as String: 1,
        ]
        if let properties {
            for (key, value) in properties { options[key] = value }
        }
        CGImageDestinationAddImage(destination, cgImage,
                                   options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    /// حفظ في مكتبة الصور بكامل الدقة من نفس مسار التصدير.
    static func saveToLibrary(_ photo: PhotoItem) async throws {
        let url = try exportEdited(photo)
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: url)
        }
    }

    // لا رفع سحابي بقرار المستخدم (2026-12-27): التصدير محلي
    // لألبوم الصور والملفات والمشاركة، وهو يرفع بنفسه.
}
