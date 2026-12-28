import Foundation
import ImageIO
import UIKit
import UniformTypeIdentifiers

/// محرك «تعديل وتصدير» (المرحلة 08): وصفة واحدة تنفذ دفعة
/// واحدة — بريست/أوتو/حالي + نويز حسب ISO عند الطلب — ثم
/// قص نسبة وتصغير وعلامة مائية وترميز بصيغة القالب، وكتابة
/// ذرية باسم فريد، وتحقق أبعاد وحجم الملف المكتوب فعلًا،
/// وحذف أي ناتج جزئي عند الفشل. الأصل لا يُمس أبدًا،
/// وGPS لا يغادر الجهاز في أي ملف مصدّر.
///
/// صدق المسار محفوظ من المرحلة 05: RAW يدعمه النظام يُفك من
/// الأصل، وغير المدعوم من معاينته المدمجة موسومًا بمساره،
/// ولا ادعاء RAW عند استخدام JPEG.
enum ExportEngine {

    struct Job: Sendable {
        var template: ExportTemplate
        var editSource: ExportEditSource = .current
        /// نويز مقترح من ISO كل صورة فوق الوصفة المختارة.
        var applyNoiseByISO = false
        var sessionName = ""
    }

    struct Outcome: Sendable {
        var url: URL
        var path: RenderPath
        var dimensions: CGSize?
        var byteCount: Int64
        /// الوصفة النهائية المنفذة فعلًا (لحفظها على السجل).
        var appliedEdit: EditSettings
        var appliedPresetName: String?
    }

    /// هل يدعم نظام هذا الجهاز ترميز الصيغة فعلًا؟ يُسأل
    /// ImageIO نفسه، لا قائمة مفترضة.
    static func systemCanEncode(_ format: ExportFormat) -> Bool {
        switch format {
        case .original:
            return true
        case .jpeg, .heif, .tiff:
            let identifier = utType(for: format).identifier
            let types = CGImageDestinationCopyTypeIdentifiers()
                as? [String] ?? []
            return types.contains(identifier)
        }
    }

    private static func utType(for format: ExportFormat) -> UTType {
        switch format {
        case .original, .jpeg: return .jpeg
        case .heif: return .heic
        case .tiff: return .tiff
        }
    }

    /// تنفيذ صورة واحدة من الدفعة. يعمل في الخلفية؛ الذاكرة
    /// صورة واحدة في كل مرة (الدفعة تسلسلية في الطابور).
    static func exportOne(photo: PhotoItem,
                          sequence: Int,
                          job: Job,
                          directory: URL) throws -> Outcome {
        let template = job.template
        guard systemCanEncode(template.format) else {
            throw WaslaError.exportFailed(
                name: "\(photo.fileName) — نظام هذا الجهاز لا يرمّز \(template.format.rawValue)")
        }

        // 1) الوصفة النهائية
        var edit: EditSettings
        var presetName: String?
        switch job.editSource {
        case .current:
            edit = photo.edit
            presetName = photo.appliedPresetName
        case .preset(let name, let presetEdit):
            edit = presetEdit
            presetName = name
        case .auto:
            guard let preview = photo.previewData else {
                throw WaslaError.noPreview(name: photo.fileName)
            }
            edit = AutoEnhance.analyze(data: preview, iso: photo.iso)
            presetName = "أوتو"
        }
        if job.applyNoiseByISO {
            // ISO معروف فقط؛ المجهول يبقى بوصفته بلا تخمين.
            if let suggestion = NoiseCurve.suggested(iso: photo.iso) {
                edit = NoiseCurve.applying(suggestion, to: edit)
            }
        }

        let baseName = ExportNaming.baseName(
            pattern: template.renamePattern,
            originalFileName: photo.fileName,
            sequence: sequence,
            sessionName: job.sessionName,
            captureDate: nil,
            iso: photo.iso)

        // 2) الأصل كما هو: نسخ بلا إعادة ضغط حين لا تعديل
        //    ولا قص ولا تصغير ولا علامة. أي شرط ينكسر يعني
        //    مسار رسم كامل بصيغة القالب (أو JPEG إن كان القالب
        //    «الأصل» مع تعديل — يُصرّح في النتيجة بالمسار).
        let wantsTransform = !edit.isNeutral
            || template.aspect != .original
            || template.maxLongEdge > 0
            || template.watermark.isActive
        if template.format == .original && !wantsTransform {
            return try copyOriginal(photo: photo, baseName: baseName,
                                    edit: edit, presetName: presetName,
                                    directory: directory)
        }

        // 2ب) TIFF 16-bit فعلي حين لا قص نسبة ولا تصغير ولا
        //     علامة: من RAW الأصلي أو الأصل القياسي مباشرة
        //     بعمق موثّق، لا من CGImage ‏8-bit. مع أي تحويل
        //     هندسي يبقى مسار 8-bit أدناه موثقًا في التقرير.
        if template.format == .tiff,
           template.aspect == .original,
           template.maxLongEdge == 0,
           !template.watermark.isActive {
            let tiff: (data: Data, path: RenderPath)?
            if RawFormat.isRaw(extension: photo.format),
               let url = photo.originalURL,
               FileManager.default.fileExists(atPath: url.path),
               RawSupport.isSystemSupported(extension: photo.format) {
                let r = try RawEngine.renderTIFF16(url: url, edit: edit)
                tiff = (r.data, .rawOriginal)
            } else if let url = photo.originalURL,
                      !RawFormat.isRaw(extension: photo.format),
                      let source = try? Data(contentsOf: url,
                                             options: [.mappedIfSafe]),
                      let data = ImageEditor.renderTIFF16Data(
                        data: source, edit: edit) {
                tiff = (data, .standardOriginal)
            } else if let preview = photo.previewData,
                      let data = ImageEditor.renderTIFF16Data(
                        data: preview, edit: edit) {
                tiff = (data, RawFormat.isRaw(extension: photo.format)
                        ? .embeddedPreview : .previewOnly)
            } else {
                tiff = nil
            }
            if let tiff {
                guard ImageEditor.tiffBitsPerSample(tiff.data) == 16 else {
                    throw WaslaError.renderFailed(name: photo.fileName)
                }
                let dims = Self.dimensions(ofData: tiff.data)
                let written = try writeVerified(
                    tiff.data, baseName: baseName,
                    pathExtension: "tiff",
                    expectedDimensions: dims ?? .zero,
                    photoName: photo.fileName, directory: directory)
                return Outcome(url: written.url, path: tiff.path,
                               dimensions: written.dimensions,
                               byteCount: written.byteCount,
                               appliedEdit: edit,
                               appliedPresetName: presetName)
            }
        }

        // 3) رسم كامل الدقة من المصدر الصحيح
        let rendered = try render(photo: photo, edit: edit)
        var image = rendered.cgImage

        // 4) قص النسبة ثم حد البعد الأطول
        let output = ExportGeometry.outputSize(
            source: CGSize(width: image.width, height: image.height),
            aspect: template.aspect,
            maxLongEdge: template.maxLongEdge)
        if output.width > 0,
           Int(output.width) != image.width
            || Int(output.height) != image.height {
            let crop = ExportGeometry.centerCropRect(
                source: CGSize(width: image.width, height: image.height),
                aspect: template.aspect)
            if let cropped = image.cropping(to: crop) {
                image = cropped
            }
            if Int(output.width) != image.width
                || Int(output.height) != image.height {
                image = try resized(image, to: output,
                                    name: photo.fileName)
            }
        }

        // 5) علامة مائية/شعار
        if template.watermark.isActive {
            image = try watermarked(image, settings: template.watermark,
                                    name: photo.fileName)
        }

        // 6) ترميز وكتابة وتحقق
        let format: ExportFormat = template.format == .original
            ? .jpeg : template.format
        let properties = template.includeEXIF
            ? PhotoExif.exportProperties(fromOriginalAt: photo.originalURL)
            : nil
        guard let data = encode(image, format: format,
                                quality: template.clampedQuality,
                                properties: properties) else {
            throw WaslaError.renderFailed(name: photo.fileName)
        }
        let expected = CGSize(width: image.width, height: image.height)
        let written = try writeVerified(
            data, baseName: baseName,
            pathExtension: format.fileExtension ?? "jpg",
            expectedDimensions: expected,
            photoName: photo.fileName, directory: directory)
        return Outcome(url: written.url, path: rendered.path,
                       dimensions: written.dimensions,
                       byteCount: written.byteCount,
                       appliedEdit: edit,
                       appliedPresetName: presetName)
    }

    // MARK: - رسم من المصدر الصحيح

    private struct Rendered {
        var cgImage: CGImage
        var path: RenderPath
    }

    private static func render(photo: PhotoItem,
                               edit: EditSettings) throws -> Rendered {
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
            guard let url = photo.originalURL else {
                throw WaslaError.noPreview(name: photo.fileName)
            }
            do {
                let result = try RawEngine.render(url: url, edit: edit)
                return Rendered(cgImage: result.cgImage, path: .rawOriginal)
            } catch let error as WaslaError {
                if let preview = photo.previewData,
                   let cg = ImageEditor.renderCGImage(
                       data: preview, edit: edit) {
                    return Rendered(cgImage: cg, path: .embeddedPreview)
                }
                throw error
            }
        case .embeddedPreviewOnly, .previewOnly:
            guard let preview = photo.previewData,
                  let cg = ImageEditor.renderCGImage(
                      data: preview, edit: edit) else {
                throw WaslaError.noPreview(name: photo.fileName)
            }
            return Rendered(
                cgImage: cg,
                path: decision == .embeddedPreviewOnly
                    ? .embeddedPreview : .previewOnly)
        case .standardOriginal:
            guard let url = photo.originalURL else {
                throw WaslaError.noPreview(name: photo.fileName)
            }
            let data: Data
            do {
                data = try Data(contentsOf: url, options: [.mappedIfSafe])
            } catch {
                throw WaslaError.fileReadFailed(name: photo.fileName)
            }
            guard let cg = ImageEditor.renderCGImage(
                data: data, edit: edit) else {
                throw WaslaError.renderFailed(name: photo.fileName)
            }
            return Rendered(cgImage: cg, path: .standardOriginal)
        case .unsupported:
            if RawFormat.isRaw(extension: photo.format) {
                throw WaslaError.unsupportedRaw(
                    name: photo.fileName,
                    format: photo.format.uppercased())
            }
            throw WaslaError.unsupportedFormat(
                extension: photo.format.uppercased())
        }
    }

    private static func dimensions(ofData data: Data) -> CGSize? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil)
                as? [String: Any],
              let w = (props[kCGImagePropertyPixelWidth as String]
                as? NSNumber)?.doubleValue,
              let h = (props[kCGImagePropertyPixelHeight as String]
                as? NSNumber)?.doubleValue, w > 0, h > 0
        else { return nil }
        return CGSize(width: w, height: h)
    }

    // MARK: - نسخ الأصل

    private static func copyOriginal(photo: PhotoItem,
                                     baseName: String,
                                     edit: EditSettings,
                                     presetName: String?,
                                     directory: URL) throws -> Outcome {
        guard let source = photo.originalURL,
              FileManager.default.fileExists(atPath: source.path) else {
            throw WaslaError.noPreview(name: photo.fileName)
        }
        let ext = source.pathExtension.lowercased()
        let url = UniqueFileName.uniqueURL(
            in: directory, baseName: baseName,
            pathExtension: ext.isEmpty ? "jpg" : ext)
        do {
            try FileManager.default.copyItem(at: source, to: url)
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw WaslaError.fileWriteFailed(name: url.lastPathComponent)
        }
        // تحقق: حجم مطابق للأصل وأبعاد مقروءة إن أمكن
        let sourceSize = fileSize(source)
        let writtenSize = fileSize(url)
        guard writtenSize > 0, writtenSize == sourceSize else {
            try? FileManager.default.removeItem(at: url)
            throw WaslaError.exportFailed(name: photo.fileName)
        }
        let isRaw = RawFormat.isRaw(extension: photo.format)
        return Outcome(
            url: url,
            path: isRaw ? .rawOriginal : .standardOriginal,
            dimensions: ExportVerification.dimensions(ofFileAt: url),
            byteCount: writtenSize,
            appliedEdit: edit, appliedPresetName: presetName)
    }

    // MARK: - تصغير وعلامة مائية

    private static func resized(_ image: CGImage, to size: CGSize,
                                name: String) throws -> CGImage {
        let width = Int(size.width), height = Int(size.height)
        guard width > 0, height > 0,
              let context = CGContext(
                  data: nil, width: width, height: height,
                  bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else {
            throw WaslaError.renderFailed(name: name)
        }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0,
                                       width: width, height: height))
        guard let result = context.makeImage() else {
            throw WaslaError.renderFailed(name: name)
        }
        return result
    }

    /// تركيب الشعار/النص فوق الصورة بموضع وحجم وشفافية القالب.
    /// النص أبيض بظل خفيف ليقرأ على الملعب والسماء معًا.
    private static func watermarked(_ image: CGImage,
                                    settings: WatermarkSettings,
                                    name: String) throws -> CGImage {
        let width = image.width, height = image.height
        guard let context = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else {
            throw WaslaError.renderFailed(name: name)
        }
        let full = CGRect(x: 0, y: 0, width: width, height: height)
        context.draw(image, in: full)
        context.setAlpha(CGFloat(settings.clampedOpacity))

        let margin = CGFloat(width) * 0.025
        let markWidth = CGFloat(width)
            * CGFloat(settings.clampedSizePercent) / 100
        var cursorY = margin

        // الشعار أولًا (أسفل العلامة)، ثم النص فوقه
        if let logoData = settings.logoData,
           let logo = UIImage(data: logoData)?.cgImage,
           logo.width > 0, logo.height > 0 {
            let logoHeight = markWidth
                * CGFloat(logo.height) / CGFloat(logo.width)
            let rect = markRect(width: markWidth, height: logoHeight,
                                imageSize: full.size,
                                position: settings.position,
                                margin: margin, bottomOffset: cursorY)
            context.draw(logo, in: rect)
            cursorY += logoHeight + margin * 0.4
        }

        let text = settings.text
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty {
            let fontSize = max(14, markWidth * 0.16)
            let font = UIFont.systemFont(ofSize: fontSize,
                                         weight: .semibold)
            let attributes: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: UIColor.white,
            ]
            let textSize = (text as NSString).size(
                withAttributes: attributes)
            let rect = markRect(width: textSize.width,
                                height: textSize.height,
                                imageSize: full.size,
                                position: settings.position,
                                margin: margin, bottomOffset: cursorY)
            // سياق CGContext أصله أسفل-يسار؛ نرسم النص بمصفوفة
            // نص مقلوبة حتى لا يظهر معكوسًا.
            context.saveGState()
            context.translateBy(x: 0, y: CGFloat(height))
            context.scaleBy(x: 1, y: -1)
            let flipped = CGRect(
                x: rect.origin.x,
                y: CGFloat(height) - rect.origin.y - rect.height,
                width: rect.width, height: rect.height)
            context.setShadow(
                offset: CGSize(width: 0, height: 1),
                blur: max(2, fontSize * 0.08),
                color: UIColor.black.withAlphaComponent(0.55).cgColor)
            (text as NSString).draw(in: flipped,
                                    withAttributes: attributes)
            context.restoreGState()
        }

        guard let result = context.makeImage() else {
            throw WaslaError.renderFailed(name: name)
        }
        return result
    }

    /// مستطيل علامة بموضعها. الإحداثيات بأصل أسفل-يسار
    /// (CGContext)؛ «البداية/الطرف» بمعنى RTL: البداية يمين.
    static func markRect(width: CGFloat, height: CGFloat,
                         imageSize: CGSize,
                         position: WatermarkPosition,
                         margin: CGFloat,
                         bottomOffset: CGFloat) -> CGRect {
        let x: CGFloat
        switch position {
        case .bottomLeading:
            x = imageSize.width - margin - width
        case .bottomTrailing:
            x = margin
        case .bottomCenter, .center:
            x = (imageSize.width - width) / 2
        }
        let y = position == .center
            ? (imageSize.height - height) / 2
            : bottomOffset
        return CGRect(x: max(0, x), y: max(0, y),
                      width: width, height: height)
    }

    // MARK: - ترميز وكتابة موثقة

    static func encode(_ image: CGImage, format: ExportFormat,
                       quality: Double,
                       properties: [String: Any]?) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data, utType(for: format).identifier as CFString, 1, nil)
        else { return nil }
        var options: [String: Any] = [
            kCGImagePropertyOrientation as String: 1,
        ]
        if format.usesQuality {
            options[kCGImageDestinationLossyCompressionQuality as String]
                = quality
        }
        if let properties {
            for (key, value) in properties { options[key] = value }
        }
        // GPS محذوف دائمًا حتى لو تسرب في الخصائص
        options[kCGImagePropertyGPSDictionary as String] = nil
        CGImageDestinationAddImage(destination, image,
                                   options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    private struct Written {
        var url: URL
        var dimensions: CGSize?
        var byteCount: Int64
    }

    /// كتابة ذرية باسم فريد ثم تحقق أبعاد وحجم المكتوب فعلًا؛
    /// أي فشل يحذف الناتج الجزئي ولا يسلّم ملفًا ناقصًا.
    private static func writeVerified(_ data: Data,
                                      baseName: String,
                                      pathExtension: String,
                                      expectedDimensions: CGSize,
                                      photoName: String,
                                      directory: URL) throws -> Written {
        let url = UniqueFileName.uniqueURL(
            in: directory, baseName: baseName,
            pathExtension: pathExtension)
        do {
            try data.write(to: url, options: [.atomic])
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw WaslaError.fileWriteFailed(name: url.lastPathComponent)
        }
        let written = ExportVerification.dimensions(ofFileAt: url)
        let size = fileSize(url)
        guard size > 0, size == Int64(data.count),
              let written,
              ExportVerification.dimensionsMatch(
                  expected: expectedDimensions, actual: written)
        else {
            try? FileManager.default.removeItem(at: url)
            throw WaslaError.exportFailed(name: photoName)
        }
        return Written(url: url, dimensions: written, byteCount: size)
    }

    private static func fileSize(_ url: URL) -> Int64 {
        let attributes = try? FileManager.default
            .attributesOfItem(atPath: url.path)
        return (attributes?[.size] as? NSNumber)?.int64Value ?? 0
    }
}
