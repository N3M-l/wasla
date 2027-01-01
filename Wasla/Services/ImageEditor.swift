import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit
import ImageIO
import UniformTypeIdentifiers

/// محرك تعديل بـ Core Image على GPU: تعريض وتباين وحرارة لون وحدة
/// وتقليل ضوضاء لأيزو عالٍ، دون أي تمويه افتراضي يفسد الحدة.
///
/// اتساق المعاينة والتصدير: المساران يمران بـ apply نفسها
/// وبفضاء عمل واحد (extended linear sRGB) وصيغة عمل RGBAh
/// (نصف-عائم 16-bit؛ RGBAf غير متاح على iOS أصلًا). الفرق
/// المعلن فقط: المعاينة من مصدر مصغّر (1600px، و900px أثناء
/// سحب منزلق مع نويز سريع) والتصدير كامل الدقة بجودة الوصفة،
/// وTIFF يُخرج 16-bit بينما JPEG بطبيعته 8-bit.
enum ImageEditor {

    /// فضاء العمل الخطي الصريح — هو افتراضي Core Image نفسه،
    /// نثبّته حتى لا يتغير سلوك المرشحات بتغير افتراضيات نظام.
    static var linearWorkingColorSpace: CGColorSpace {
        CGColorSpace(name: CGColorSpace.extendedLinearSRGB)
            ?? CGColorSpaceCreateDeviceRGB()
    }

    /// سياق المعاينة والمصغرات: RGBAh خطي، كاش وسيطات مفعّل
    /// لسلاسة سحب المنزلقات، وسقف ذاكرة صريح (ميغابايت).
    static let previewContext = CIContext(options: [
        .useSoftwareRenderer: false,
        .workingFormat: CIFormat.RGBAh.rawValue,
        .workingColorSpace: linearWorkingColorSpace,
        .cacheIntermediates: true,
        .memoryTarget: 256,
    ])

    /// سياق التصدير كامل الدقة: نفس فضاء/صيغة العمل، بلا كاش
    /// وسيطات حتى لا تتراكم مخازن صورة 45MP في الذاكرة، وسقف
    /// ذاكرة أعلى يناسب رسمًا واحدًا كبيرًا في كل مرة.
    static let exportContext = CIContext(options: [
        .useSoftwareRenderer: false,
        .workingFormat: CIFormat.RGBAh.rawValue,
        .workingColorSpace: linearWorkingColorSpace,
        .cacheIntermediates: false,
        .memoryTarget: 640,
    ])

    /// الاسم القديم للسياق — معاينة/فحوص صغيرة (قناع شخص،
    /// هيستوغرام). التصدير يستخدم exportContext صراحة.
    static var context: CIContext { previewContext }

    /// معاينة رخيصة أثناء سحب المنزلقات: تصغير المصدر أولًا
    /// لحد أقصى 1600 بكسل، والتصدير يبقى كامل الدقة دائمًا.
    /// الوصفة نفسها بلا أي طبقة مختلفة عن التصدير.
    // A cancelled high-resolution render may still be executing in Core Image.
    // Keep the small tracking pass independent of that context and its cache.
    private static let trackingContext = CIContext(options: [
        .useSoftwareRenderer: false,
        .workingFormat: CIFormat.RGBAh.rawValue,
        .workingColorSpace: linearWorkingColorSpace,
        .cacheIntermediates: false,
        .memoryTarget: 48
    ])

    static func renderInteractive(_ source: CGImage, edit: EditSettings) -> UIImage? {
        var fast = edit
        fast.noiseMode = .fast
        let result = apply(fast, to: CIImage(cgImage: source))
        guard !Task.isCancelled, let frame = trackingContext.createCGImage(result, from: result.extent)
        else { return nil }
        return UIImage(cgImage: frame)
    }

    // Compute the two endpoints once. During an AI-strength gesture only
    // their mix changes. Use sRGB to match the model's byte-space blend.
    struct NoisePreview: @unchecked Sendable {
        let edit: EditSettings
        let zoomed: Bool
        let input: CGImage
        let output: CGImage

        static func key(_ edit: EditSettings) -> EditSettings {
            var copy = AIDenoiseEngine.editWithoutTraditionalNoise(edit)
            copy.aiNoiseStrength = 100
            return copy
        }

        private static let mixer = CIContext(options: [
            .workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            .cacheIntermediates: false
        ])

        func blend(_ amount: Double, interactive: Bool) -> UIImage? {
            let start = CIImage(cgImage: input)
            let end = CIImage(cgImage: output)
            let scale = interactive ? min(1, 512 / max(start.extent.width, start.extent.height)) : 1
            let transform = CGAffineTransform(scaleX: scale, y: scale)
            let filter = CIFilter.dissolveTransition()
            filter.inputImage = start.transformed(by: transform)
            filter.targetImage = end.transformed(by: transform)
            filter.time = Float(min(100, max(0, amount)) / 100)
            guard let mixed = filter.outputImage,
                  let frame = Self.mixer.createCGImage(mixed, from: mixed.extent) else { return nil }
            return UIImage(cgImage: frame)
        }
    }

    static func prepareNoisePreview(data: Data, edit: EditSettings, zoomed: Bool) -> NoisePreview? {
        let key = NoisePreview.key(edit)
        var clean = key
        clean.aiNoiseEnabled = false
        guard let source = renderPreview(data: data, edit: clean,
                                         maxDimension: zoomed ? 3200 : 1600)?.cgImage,
              !Task.isCancelled,
              let output = AIDenoiseEngine.denoise(source, strength: 100)
        else { return nil }
        return NoisePreview(edit: key, zoomed: zoomed, input: source, output: output)
    }

    static func renderPreview(data: Data, edit: EditSettings,
                              maxDimension: CGFloat = 1600,
                              forceFastNoise: Bool = false) -> UIImage? {
        guard let source = CIImage(data: data,
                                   options: [.applyOrientationProperty: true])
        else { return nil }
        let extent = source.extent
        guard extent.width > 0, extent.height > 0 else { return nil }
        let scale = min(1, maxDimension / max(extent.width, extent.height))
        let scaled = scale < 1
            ? source.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            : source
        // أثناء سحب المنزلق: نويز سريع ومعاينة أصغر لسلاسة
        // التمرير/السحب، وعند الإفلات رسم كامل بجودة الوصفة.
        // التصدير لا يمر من هنا أصلًا فيبقى كامل الجودة.
        var previewEdit = edit
        if forceFastNoise { previewEdit.noiseMode = .fast }
        // نويز AI محلي: لا يُشغَّل أثناء سحب المنزلق (ثوانٍ
        // للصورة)؛ عند الإفلات يحل محل التقليدي، وعند فشل
        // النموذج ترجع المعاينة للتقليدي كما كان.
        if AIDenoiseEngine.isActive(edit), !forceFastNoise, !Task.isCancelled {
            let cleanEdit = AIDenoiseEngine
                .editWithoutTraditionalNoise(previewEdit)
            let clean = apply(cleanEdit, to: scaled)
            if let cg = context.createCGImage(clean, from: clean.extent),
               let denoised = AIDenoiseEngine.denoise(
                   cg, strength: edit.aiNoiseStrength) {
                return UIImage(cgImage: denoised)
            }
        }
        guard !Task.isCancelled else { return nil }
        let edited = apply(previewEdit, to: scaled)
        guard let cg = context.createCGImage(edited, from: edited.extent)
        else { return nil }
        return UIImage(cgImage: cg)
    }

    static func render(data: Data, edit: EditSettings) -> UIImage? {
        guard let cg = renderCGImage(data: data, edit: edit) else { return nil }
        return UIImage(cgImage: cg)
    }

    /// رسم كامل الدقة للتصدير. الصيغة الافتراضية RGBA8
    /// لJPEG/HEIF؛ مرّر .RGBAh لمسار 16-bit (TIFF).
    static func renderCGImage(data: Data, edit: EditSettings,
                              colorSpace: OutputColorSpace = .sRGB,
                              format: CIFormat = .RGBA8) -> CGImage? {
        guard let source = CIImage(data: data, options: [.applyOrientationProperty: true]) else { return nil }
        // نويز AI على الصورة المرسومة sRGB كاملة الدقة،
        // يحل محل التقليدي؛ فشله يعني رسمًا تقليديًا كاملًا
        // لا تصديرًا مكسورًا ولا صورة بلا نويز بصمت.
        if AIDenoiseEngine.isActive(edit), format == .RGBA8 {
            let clean = apply(
                AIDenoiseEngine.editWithoutTraditionalNoise(edit),
                to: source)
            if let cg = exportContext.createCGImage(
                clean, from: clean.extent, format: .RGBA8,
                colorSpace: colorSpace.cgColorSpace),
               let denoised = AIDenoiseEngine.denoise(
                   cg, strength: edit.aiNoiseStrength) {
                return denoised
            }
        }
        let image = apply(edit, to: source)
        return exportContext.createCGImage(
            image, from: image.extent,
            format: format,
            colorSpace: colorSpace.cgColorSpace)
    }

    /// تصدير TIFF 16-bit فعلي من بيانات مصدر (JPEG/HEIF/TIFF
    /// أصلي أو معاينة): نفس وصفة apply، وإخراج موثّق العمق.
    static func renderTIFF16Data(data: Data, edit: EditSettings,
                                 colorSpace: OutputColorSpace = .sRGB)
        -> Data? {
        guard let source = CIImage(
            data: data, options: [.applyOrientationProperty: true])
        else { return nil }
        // نويز AI يعمل في مجال sRGB ‏8-bit بطبيعة النموذج؛
        // معه يُرمَّز TIFF بعمق 16-bit موثّق من ناتج AI،
        // وبدونه يبقى مسار 16-bit الأصلي كاملًا. فشل النموذج
        // يرجع للمسار الأصلي بالتقليدي.
        if AIDenoiseEngine.isActive(edit), AIDenoiseEngine.isAvailable,
           let cg = renderCGImage(data: data, edit: edit,
                                  colorSpace: colorSpace) {
            return encodeTIFF16(CIImage(cgImage: cg),
                                colorSpace: colorSpace)
        }
        let image = apply(edit, to: source)
        return encodeTIFF16(image, colorSpace: colorSpace)
    }

    /// ترميز CIImage إلى TIFF بعمق 16-bit لكل قناة والتحقق من
    /// العمق في الملف الناتج نفسه (وسم BitsPerSample) قبل
    /// تسليمه — لا ادعاء 16-bit على ملف 8-bit. المسار الأول
    /// tiffRepresentation بصيغة RGBAh؛ إن لم يوثّق العمق
    /// 16-bit على هذا النظام، بديل يدوي بشرائح أفقية يحوّل
    /// نصف-العائم إلى UInt16 ويرمّز عبر ImageIO.
    static func encodeTIFF16(_ image: CIImage,
                             colorSpace: OutputColorSpace = .sRGB)
        -> Data? {
        if let data = exportContext.tiffRepresentation(
            of: image, format: .RGBAh,
            colorSpace: colorSpace.cgColorSpace, options: [:]),
           tiffBitsPerSample(data) == 16 {
            return data
        }
        return encodeTIFF16Manually(image, colorSpace: colorSpace)
    }

    /// عمق العينة من ترويسة TIFF نفسها (وسم 258) — منطق نقي
    /// يقرأ IFD الأول بصيغتي ترتيب البايتات. nil إن لا وسم
    /// أو ملف ليس TIFF.
    static func tiffBitsPerSample(_ data: Data) -> Int? {
        let bytes = [UInt8](data.prefix(64 * 1024))
        guard bytes.count >= 8 else { return nil }
        let littleEndian: Bool
        if bytes[0] == 0x49, bytes[1] == 0x49 {
            littleEndian = true
        } else if bytes[0] == 0x4D, bytes[1] == 0x4D {
            littleEndian = false
        } else {
            return nil
        }
        func uint16(_ offset: Int) -> Int? {
            guard offset + 1 < bytes.count else { return nil }
            let first = Int(bytes[offset])
            let second = Int(bytes[offset + 1])
            return littleEndian ? first | (second << 8)
                : (first << 8) | second
        }
        func uint32(_ offset: Int) -> Int? {
            guard offset + 3 < bytes.count else { return nil }
            var value = 0
            for index in 0..<4 {
                let byte = Int(bytes[offset + index])
                value |= littleEndian ? byte << (index * 8)
                    : byte << ((3 - index) * 8)
            }
            return value
        }
        guard uint16(2) == 42, let ifdOffset = uint32(4),
              let entryCount = uint16(ifdOffset)
        else { return nil }
        for index in 0..<entryCount {
            let entry = ifdOffset + 2 + index * 12
            guard entry + 11 < bytes.count else { return nil }
            guard uint16(entry) == 258 else { continue }
            // القيمة: SHORT واحد أو أكثر؛ الأول يكفي للعمق،
            // ويُقرأ من حقل القيمة نفسه إن كان العدد صغيرًا
            // أو من إزاحة إن تجاوز 4 بايتات
            let type = uint16(entry + 2) ?? 0
            let count = uint32(entry + 4) ?? 0
            guard type == 3, count >= 1 else { return nil }
            if count <= 2 {
                return uint16(entry + 8)
            }
            guard let valueOffset = uint32(entry + 8) else {
                return nil
            }
            return uint16(valueOffset)
        }
        return nil
    }

    /// بديل يدوي موثّق: رسم بشرائح RGBAh وتحويلها UInt16
    /// RGB بلا ألفا، ثم ترميز ImageIO. ذاكرة الناتج بحجم
    /// TIFF نفسه تقريبًا؛ لا يُستخدم إلا إن فشل توثيق المسار
    /// الأول، ولا يسلّم إلا بعد التحقق من عمق الملف.
    private static func encodeTIFF16Manually(
        _ image: CIImage, colorSpace: OutputColorSpace) -> Data? {
        let extent = image.extent
        let width = Int(extent.width.rounded())
        let height = Int(extent.height.rounded())
        guard width > 0, height > 0,
              width <= 65_535, height <= 65_535 else { return nil }
        var pixels = [UInt16](repeating: 0, count: width * height * 3)
        let stripRows = 256
        var row = 0
        while row < height {
            let rows = min(stripRows, height - row)
            // شرائح CI من الأسفل؛ نملأ المخزن من الأعلى حتى
            // يطابق ترتيب صفوف CGImage
            let stripRect = CGRect(
                x: extent.origin.x,
                y: extent.origin.y + CGFloat(height - row - rows),
                width: CGFloat(width), height: CGFloat(rows))
            var half = [UInt16](repeating: 0,
                                 count: width * rows * 4)
            exportContext.render(
                image, toBitmap: &half, rowBytes: width * 4 * 2,
                bounds: stripRect, format: .RGBAh,
                colorSpace: colorSpace.cgColorSpace)
            for stripRow in 0..<rows {
                // أول صف في مخزن CI هو الأعلى داخل الشريحة
                let destinationRow = row + stripRow
                for column in 0..<width {
                    let source = (stripRow * width + column) * 4
                    let destination = (destinationRow * width
                                       + column) * 3
                    for channel in 0..<3 {
                        pixels[destination + channel] =
                            uint16(fromHalf: half[source + channel])
                    }
                }
            }
            row += rows
        }
        let bytesPerRow = width * 3 * 2
        let pixelData = pixels.withUnsafeBytes { Data($0) }
        guard let provider = CGDataProvider(data: pixelData as CFData),
              let cgImage = CGImage(
                width: width, height: height,
                bitsPerComponent: 16, bitsPerPixel: 48,
                bytesPerRow: bytesPerRow,
                space: colorSpace.cgColorSpace,
                bitmapInfo: CGBitmapInfo(
                    rawValue: CGImageAlphaInfo.none.rawValue
                        | CGBitmapInfo.byteOrder16Little.rawValue),
                provider: provider, decode: nil,
                shouldInterpolate: false, intent: .defaultIntent)
        else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data, UTType.tiff.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(
            destination, cgImage,
            [kCGImagePropertyOrientation as String: 1] as CFDictionary)
        guard CGImageDestinationFinalize(destination),
              tiffBitsPerSample(data as Data) == 16
        else { return nil }
        return data as Data
    }

    /// تحويل IEEE 754 نصف-عائم إلى UInt16 مقصوص 0...65535.
    static func uint16(fromHalf bits: UInt16) -> UInt16 {
        let sign = (bits >> 15) & 1
        let exponent = Int((bits >> 10) & 0x1F)
        let fraction = Double(bits & 0x3FF) / 1024
        let value: Double
        switch exponent {
        case 0:
            value = fraction * pow(2, -14)
        case 31:
            value = fraction == 0 ? .infinity : .nan
        default:
            value = (1 + fraction) * pow(2, Double(exponent - 15))
        }
        let signed = sign == 1 ? -value : value
        guard signed.isFinite else {
            return signed > 0 ? UInt16.max : 0
        }
        return UInt16(min(max(signed, 0), 1) * 65_535)
    }

    /// مصغرة صغيرة تعكس التعديل الحالي — تُصغّر أولًا لتكون رخيصة،
    /// وتُولّد في الخلفية عند الاستيراد وبعد كل تعديل.
    static func thumbnailData(data: Data, edit: EditSettings, maxDimension: CGFloat = 480) -> Data? {
        guard let source = CIImage(data: data, options: [.applyOrientationProperty: true]) else { return nil }
        let extent = source.extent
        guard extent.width > 0, extent.height > 0 else { return nil }
        let scale = min(1, maxDimension / max(extent.width, extent.height))
        let scaled = scale < 1
            ? source.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            : source
        // المصغرة بوضع النويز السريع دائمًا: رخيصة وكافية للشبكة،
        // والجودة الكاملة عند التصدير ومعاينة 100%.
        var thumbnailEdit = edit
        thumbnailEdit.noiseMode = .fast
        // المصغرة لا تشغّل نموذج AI (ثوانٍ لكل صورة في الشبكة)؛
        // التقليدي السريع يكفيها، وAI يظهر في المعاينة والتصدير
        thumbnailEdit.aiNoiseEnabled = false
        let edited = apply(thumbnailEdit, to: scaled)
        guard let cg = context.createCGImage(edited, from: edited.extent) else { return nil }
        return UIImage(cgImage: cg).jpegData(compressionQuality: 0.8)
    }

    /// خيارات تطبيق الوصفة: عند معالجة RAW الأصلي قد تتولى مرحلة
    /// فك الترميز النويز والحدة فتُتخطى طبقتا Core Image حتى لا
    /// تتضاعف المعالجة (RawEngine).
    struct ApplyOptions: Sendable {
        var includeNoise = true
        var includeSharpness = true
    }

    static func apply(_ e: EditSettings, to input: CIImage,
                      options: ApplyOptions = ApplyOptions()) -> CIImage {
        var image = input

        // تسوية الأفق
        if e.straighten != 0 {
            let rad = CGFloat(e.straighten * .pi / 180)
            let box = image.extent
            if box.width > 0 && box.height > 0 {
                let fit = CropGeometry.straightenInscribedScale(
                    angleDegrees: e.straighten, aspect: Double(box.width / box.height))
                let zoom = CGFloat(1 / fit)
                let transform = CGAffineTransform(translationX: box.midX, y: box.midY)
                    .rotated(by: rad).scaledBy(x: zoom, y: zoom)
                    .translatedBy(x: -box.midX, y: -box.midY)
                image = image.clampedToExtent().transformed(by: transform).cropped(to: box)
            }
        }
        // إزالة النويز (إضاءة ولون، وضعان) قبل الحدة — NoiseEngine
        if options.includeNoise {
            image = NoiseEngine.apply(e, to: image)
        }
        // التعريض
        if e.exposure != 0 {
            let f = CIFilter.exposureAdjust()
            f.inputImage = image
            f.ev = Float(e.exposure)
            image = f.outputImage ?? image
        }
        // حرارة اللون والصبغة
        if e.temperature != 0 || e.tint != 0 {
            let f = CIFilter.temperatureAndTint()
            f.inputImage = image
            f.neutral = CIVector(x: 6500, y: 0)
            f.targetNeutral = CIVector(x: CGFloat(6500 - e.temperature), y: CGFloat(e.tint))
            image = f.outputImage ?? image
        }
        // الأبيض والأسود: منحنى درجات فعلي — الأسود الموجب يرفع
        // نقطة السواد (بهتان) والسالب يعمّق الظلال، والأبيض الموجب
        // يرفع الدرجات العليا نحو القص والسالب يخفض نقطة البياض.
        // (كانت القيمتان في الوصفة والبريستات بلا تطبيق قبل مرجع
        // المحرر 2026-12-27؛ صارتا تعملان فعلًا.)
        if e.whites != 0 || e.blacks != 0 {
            let f = CIFilter.toneCurve()
            f.inputImage = image
            let blackLift = max(0, e.blacks / 100 * 0.18)
            let whitePoint = min(1, 1 + e.whites / 100 * 0.18)
            f.point0 = CGPoint(x: 0, y: CGFloat(blackLift))
            f.point1 = CGPoint(x: 0.25,
                                y: CGFloat(0.25 + e.blacks / 100 * 0.06))
            f.point2 = CGPoint(x: 0.5,
                               y: CGFloat(min(0.65, max(0.35,
                                   0.5 + (e.blacks + e.whites) / 100 * 0.03))))
            f.point3 = CGPoint(x: 0.75,
                                y: CGFloat(0.75 + e.whites / 100 * 0.06))
            f.point4 = CGPoint(x: 1, y: CGFloat(whitePoint))
            image = f.outputImage ?? image
        }
        // الإضاءات والظلال
        if e.highlights != 0 || e.shadows != 0 {
            // Signed, monotone curve. Both controls have headroom on either
            // side of neutral, without requesting highlightAmount above 1.
            let f = CIFilter.toneCurve()
            f.inputImage = image
            let shadows = min(1, max(-1, e.shadows / 100))
            let lights = min(1, max(-1, e.highlights / 100))
            f.point0 = .zero
            f.point1 = CGPoint(x: 0.25, y: CGFloat(0.25 + shadows * 0.115))
            f.point2 = CGPoint(x: 0.5, y: CGFloat(0.5 + (shadows + lights) * 0.032))
            f.point3 = CGPoint(x: 0.75, y: CGFloat(0.75 + lights * 0.115))
            f.point4 = CGPoint(x: 1, y: 1)
            image = f.outputImage ?? image
        }
        // التباين والتشبع
        if e.contrast != 0 || e.saturation != 0 {
            let f = CIFilter.colorControls()
            f.inputImage = image
            f.contrast = Float(1 + e.contrast / 200)
            f.saturation = Float(1 + e.saturation / 100)
            image = f.outputImage ?? image
        }
        // الحيوية
        if e.vibrance != 0 {
            let f = CIFilter.vibrance()
            f.inputImage = image
            f.amount = Float(e.vibrance / 100)
            image = f.outputImage ?? image
        }
        // منحنى الدرجات اليدوي (المرحلة 06): خمس نقاط بمواضع
        // x ثابتة وy قابلة للسحب في الواجهة
        if !e.curveIsIdentity {
            let points = e.curvePoints.sorted { $0.x < $1.x }
            if points.count >= 2 {
                let f = CIFilter.toneCurve()
                f.inputImage = image
                func point(_ index: Int, fallback: Double) -> CGPoint {
                    guard points.indices.contains(index) else {
                        return CGPoint(x: fallback, y: fallback)
                    }
                    let p = points[index]
                    return CGPoint(x: min(max(p.x, 0), 1),
                                   y: min(max(p.y, 0), 1))
                }
                f.point0 = point(0, fallback: 0)
                f.point1 = point(1, fallback: 0.25)
                f.point2 = point(2, fallback: 0.5)
                f.point3 = point(3, fallback: 0.75)
                f.point4 = point(4, fallback: 1)
                image = f.outputImage ?? image
            }
        }
        // HSL وتدرج الألوان بمكعب لون واحد مخزن مؤقتًا
        if !e.hsl.isNeutral || !e.grading.isNeutral {
            image = ColorCubeEngine.apply(hsl: e.hsl,
                                          grading: e.grading, to: image)
        }
        // الملمس: تفاصيل دقيقة نصف قطر صغير
        if e.texture != 0 {
            let f = CIFilter.unsharpMask()
            f.inputImage = image
            f.radius = 2
            f.intensity = Float(e.texture / 100 * 0.5)
            image = f.outputImage ?? image
        }
        // الوضوح: تباين موضعي نصف قطر واسع
        if e.clarity != 0 {
            let f = CIFilter.unsharpMask()
            f.inputImage = image
            f.radius = 8
            f.intensity = Float(e.clarity / 100 * 0.6)
            image = f.outputImage ?? image
        }
        // إزالة الضباب: تعميق أسود وتباين وتشبع معًا، لا مجرد حدة
        if e.dehaze != 0 {
            let amount = e.dehaze / 100
            let curve = CIFilter.toneCurve()
            curve.inputImage = image
            curve.point0 = CGPoint(x: 0, y: 0)
            curve.point1 = CGPoint(x: 0.25,
                                   y: CGFloat(0.25 - amount * 0.05))
            curve.point2 = CGPoint(x: 0.5,
                                   y: CGFloat(0.5 - amount * 0.02))
            curve.point3 = CGPoint(x: 0.75,
                                   y: CGFloat(0.75 + amount * 0.03))
            curve.point4 = CGPoint(x: 1, y: 1)
            image = curve.outputImage ?? image
            let controls = CIFilter.colorControls()
            controls.inputImage = image
            controls.contrast = Float(1 + amount * 0.18)
            controls.saturation = Float(1 + amount * 0.22)
            image = controls.outputImage ?? image
        }
        // تظليل الحواف: سالب يظلّل، موجب يفتّح الحواف
        if e.vignette != 0 {
            let extent = image.extent
            let f = CIFilter.vignetteEffect()
            f.inputImage = image
            f.center = CGPoint(x: extent.midX, y: extent.midY)
            f.radius = Float(max(extent.width, extent.height) * 0.75)
            f.intensity = Float(-e.vignette / 100 * 1.4)
            f.falloff = 0.55
            image = f.outputImage ?? image
        }
        // الحدة قبل القص
        if options.includeSharpness, e.sharpness > 0 {
            let f = CIFilter.sharpenLuminance()
            f.inputImage = image
            f.sharpness = Float(e.sharpness / 100 * 1.2)
            image = f.outputImage ?? image
        }
        // قناع اللاعب (المرحلة 07) قبل القص حتى يتبع الشخص
        // في إحداثيات الصورة الكاملة؛ بلا شخص مكتشف لا أثر.
        // يبقى كما هو لتوافق الوصفات القديمة.
        image = PersonMaskEngine.apply(edit: e, to: image)
        // الأقنعة المتعددة بعده بنفس الإطار قبل القص،
        // بالترتيب الذي رتّبها به المستخدم في القائمة
        if !e.masks.isEmpty {
            image = MaskEngine.apply(masks: e.masks, to: image)
        }
        // البصريات تعمل في كل مسار (معاينة/تصدير، RAW وJPEG):
        // كانت مشروطة بمفاتيح CIRAWFilter قد لا يعرضها النظام
        // فتبدو ميتة. هنا معالجة حقيقية على الجهاز دائمًا،
        // ومفاتيح RAW النظامية تُضبط أيضًا عند توفرها.
        if e.chromaticAberration > 0 {
            image = removeChromaticAberration(
                image, strength: e.chromaticAberration / 100)
        }
        if e.lensCorrection {
            image = correctLens(image)
        }
        // القص والقلب والتدوير الربعي أخيرًا (غير مدمر)
        image = applyCrop(e.crop, to: image)
        return image
    }

    /// إزالة انحراف لوني حقيقية (defringe): الحواف القوية هي
    /// مواضع الهالات اللونية، فنمزج نسخة رمادية فوق الصورة
    /// بقناع حواف مموّه — تختفي الهالة ويبقى لون المناطق
    /// المسطحة كما هو. تعمل على أي مصدر لا RAW فقط.
    static func removeChromaticAberration(_ input: CIImage,
                                          strength: Double) -> CIImage {
        let amount = min(max(strength, 0), 1)
        guard amount > 0 else { return input }
        let grayFilter = CIFilter.colorControls()
        grayFilter.inputImage = input
        grayFilter.saturation = 0
        guard let gray = grayFilter.outputImage else { return input }
        let edges = CIFilter.edges()
        edges.inputImage = input
        edges.intensity = Float(2.5 * amount)
        guard let edgeImage = edges.outputImage else { return input }
        let blur = CIFilter.gaussianBlur()
        blur.inputImage = edgeImage
        blur.radius = Float(2 + 3 * amount)
        guard let blurred = blur.outputImage?
            .cropped(to: input.extent) else { return input }
        // تضخيم قناع الحواف: قيمه الخام خافتة فكان المزج
        // جزئيًا لا يزيل الهالة فعليًا عند قوة كاملة.
        let amplify = CIFilter.colorMatrix()
        amplify.inputImage = blurred
        let gain = Float(1 + 3 * amount)
        amplify.rVector = CIVector(x: CGFloat(gain), y: 0, z: 0, w: 0)
        amplify.gVector = CIVector(x: 0, y: CGFloat(gain), z: 0, w: 0)
        amplify.bVector = CIVector(x: 0, y: 0, z: CGFloat(gain), w: 0)
        guard let mask = amplify.outputImage?
            .cropped(to: input.extent) else { return input }
        let blend = CIFilter.blendWithMask()
        blend.inputImage = gray
        blend.backgroundImage = input
        blend.maskImage = mask
        return blend.outputImage?.cropped(to: input.extent) ?? input
    }

    /// تصحيح عدسة تقريبي على الجهاز: فكّ تشوه برميلي خفيف
    /// ورفع تظليل الزوايا. ليس ملف عدسة معايرًا لكل عدسة،
    /// والواجهة تصرّح بذلك؛ لكنه أثر حقيقي في المعاينة
    /// والتصدير لا مفتاح ميت.
    static func correctLens(_ input: CIImage) -> CIImage {
        let extent = input.extent
        guard extent.width > 0, extent.height > 0 else { return input }
        var image = input
        let distortion = CIFilter.bumpDistortion()
        distortion.inputImage = image
        distortion.center = CGPoint(x: extent.midX, y: extent.midY)
        distortion.radius = Float(max(extent.width, extent.height) * 0.85)
        distortion.scale = -0.12
        if let corrected = distortion.outputImage {
            image = corrected.cropped(to: extent)
        }
        let vignette = CIFilter.vignetteEffect()
        vignette.inputImage = image
        vignette.center = CGPoint(x: extent.midX, y: extent.midY)
        vignette.radius = Float(max(extent.width, extent.height) * 0.8)
        vignette.intensity = -0.45
        vignette.falloff = 0.6
        if let brightened = vignette.outputImage {
            image = brightened.cropped(to: extent)
        }
        return image
    }

    /// قص بمستطيل معياري فوق امتداد الصورة الحالي، ثم قلب
    /// وتدوير ربعي. إحداثيات CI أصلها أسفل اليسار، وy في
    /// الوصفة من الأعلى كما تراه الواجهة، فتُعكس هنا.
    static func applyCrop(_ crop: CropSettings, to input: CIImage) -> CIImage {
        var image = input
        let clamped = CropGeometry.clamp(crop)
        if !(clamped.x == 0 && clamped.y == 0
             && clamped.width == 1 && clamped.height == 1) {
            let extent = image.extent
            let rect = CGRect(
                x: extent.origin.x + CGFloat(clamped.x) * extent.width,
                y: extent.origin.y
                    + CGFloat(1 - clamped.y - clamped.height) * extent.height,
                width: CGFloat(clamped.width) * extent.width,
                height: CGFloat(clamped.height) * extent.height)
            image = image.cropped(to: rect)
            // إعادة الأصل لصفر حتى لا تنزاح المعاينة والتصدير
            image = image.transformed(
                by: CGAffineTransform(translationX: -rect.origin.x,
                                      y: -rect.origin.y))
        }
        if clamped.flipHorizontal || clamped.flipVertical {
            // مصفوفة صريحة حول مركز الامتداد: الصياغة السابقة
            // (إزاحة ثم قياس) كانت تترك الامتداد بأصل سالب
            // بعيد عن الصفر، فتضيع الصورة خارج إطار الرسم
            // في المعاينة وتبدو الأزرار ميتة. هنا الامتداد
            // نفسه قبل القلب وبعده تمامًا.
            let extent = image.extent
            let transform = CGAffineTransform(
                a: clamped.flipHorizontal ? -1 : 1, b: 0,
                c: 0, d: clamped.flipVertical ? -1 : 1,
                tx: clamped.flipHorizontal
                    ? extent.minX + extent.maxX : 0,
                ty: clamped.flipVertical
                    ? extent.minY + extent.maxY : 0)
            image = image.transformed(by: transform)
        }
        let turns = ((clamped.quarterTurns % 4) + 4) % 4
        if turns != 0 {
            // تدوير باتجاه عقارب الساعة كما يراه المستخدم:
            // زاوية CI عكس عقارب الساعة فتكون سالبة
            let angle = -CGFloat(turns) * .pi / 2
            image = image.transformed(
                by: CGAffineTransform(rotationAngle: angle))
        }
        // تطبيع الأصل لصفر دائمًا بعد أي هندسة (قص/قلب/تدوير
        // فوق امتداد استقامة منزاح) حتى يرسم إطار المعاينة
        // والتصدير الصورة كاملة لا جزءًا منزاحًا منها.
        let finalExtent = image.extent
        if finalExtent.origin.x != 0 || finalExtent.origin.y != 0 {
            image = image.transformed(
                by: CGAffineTransform(
                    translationX: -finalExtent.origin.x,
                    y: -finalExtent.origin.y))
        }
        // قص صريح للإطار النهائي: يثبّت الامتداد بعد القلب/
        // التدوير فلا يرسم createCGImage خارج المحتوى
        return image.cropped(to: CGRect(
            x: 0, y: 0,
            width: finalExtent.width, height: finalExtent.height))
    }
}


/// كاش مصغرات مفكوكة بمقاس الخلية: كانت كل خلية شبكة/شريط
/// تفك `UIImage(data:)` في جسمها عند كل إعادة تقييم، فتتقطع
/// السلاسة مع مئات الصور. هنا فك واحد مصغر (384px كحد أقصى،
/// أكبر خلية 160pt) خارج الخيط الرئيسي عند التحميل، وبحث
/// قاموسي رخيص داخل الخلية، وحد ذاكرة صريح.
enum ThumbnailImageCache {
    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 400
        cache.totalCostLimit = 64 * 1024 * 1024
        return cache
    }()

    static let maxPixel = 384

    /// صورة الخلية: من الكاش إن وُجدت، وإلا فك مصغر واحد
    /// يُخزن. آمن من أي خيط (NSCache).
    static func image(id: UUID, data: Data) -> UIImage? {
        let key = id.uuidString as NSString
        if let cached = cache.object(forKey: key) { return cached }
        guard let decoded = decode(data: data, maxPixel: maxPixel)
        else { return nil }
        store(id: id, image: decoded)
        return decoded
    }

    /// تخزين صورة مفكوكة مسبقًا (تحميل خلفي/تجديد مصغرة).
    static func store(id: UUID, data: Data) {
        if let decoded = decode(data: data, maxPixel: maxPixel) {
            store(id: id, image: decoded)
        }
    }

    static func store(id: UUID, image: UIImage) {
        let cost = Int(image.size.width * image.scale
                       * image.size.height * image.scale) * 4
        cache.setObject(image, forKey: id.uuidString as NSString,
                        cost: max(cost, 1))
    }

    static func remove(id: UUID) {
        cache.removeObject(forKey: id.uuidString as NSString)
    }

    /// فك مصغر عبر ImageIO بسقف بكسل — لا فك كامل ثم تصغير.
    static func decode(data: Data, maxPixel: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(
            data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(
            source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }
}
