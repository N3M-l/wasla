import Foundation
import CoreImage
import CoreImage.CIFilterBuiltins
import Vision

/// قناع لاعب حقيقي بتقسيم أشخاص Vision النظامي (المرحلة 07):
/// إضاءة/ظلال/وضوح على الشخص، وتقليل نويز الخلفية منفصلًا،
/// كما لوحة الأقنعة في مرجع المستخدم (إضافة = على اللاعب،
/// طرح/عكس = على الخلفية). لا شخص مكتشف = لا أثر مدّعى،
/// الصورة ترجع كما هي والواجهة تبيّن نتيجة الكشف.
/// القناع يُحسب على نسخة 512px ويُخزن مؤقتًا ببصمة محتوى
/// مصغرة، فلا يتكرر التقسيم مع كل سحب منزلق.
enum PersonMaskEngine {

    private static let cacheLock = NSLock()
    private static var cache: [UInt64: CIImage] = [:]
    private static var misses: Set<UInt64> = []

    /// تطبيق تعديل القناع فوق صورة معالجة جزئيًا.
    static func apply(edit: EditSettings, to image: CIImage) -> CIImage {
        guard edit.maskEnabled,
              edit.maskExposure != 0 || edit.maskShadows != 0
                || edit.maskClarity != 0
                || edit.maskBackgroundNoise > 0
        else { return image }
        guard let mask = personMask(for: image) else { return image }

        // مقدمة: إضاءة اللاعب منفصلة
        var foreground = image
        if edit.maskExposure != 0 {
            let f = CIFilter.exposureAdjust()
            f.inputImage = foreground
            f.ev = Float(edit.maskExposure)
            foreground = f.outputImage ?? foreground
        }
        if edit.maskShadows != 0 {
            let f = CIFilter.highlightShadowAdjust()
            f.inputImage = foreground
            f.shadowAmount = Float(edit.maskShadows / 100)
            f.highlightAmount = 1
            foreground = f.outputImage ?? foreground
        }
        if edit.maskClarity != 0 {
            let f = CIFilter.unsharpMask()
            f.inputImage = foreground
            f.radius = 8
            f.intensity = Float(edit.maskClarity / 100 * 0.6)
            foreground = f.outputImage ?? foreground
        }

        // خلفية: نويز أقل دون مساس بتفاصيل اللاعب
        var background = image
        if edit.maskBackgroundNoise > 0 {
            let f = CIFilter.noiseReduction()
            f.inputImage = background
            f.noiseLevel = Float(edit.maskBackgroundNoise / 100 * 0.09)
            f.sharpness = 0.35
            background = f.outputImage ?? background
        }

        var effectiveMask = mask
        if edit.maskInverted {
            let invert = CIFilter.colorInvert()
            invert.inputImage = mask
            effectiveMask = invert.outputImage ?? mask
        }
        let blend = CIFilter.blendWithMask()
        blend.inputImage = foreground
        blend.backgroundImage = background
        blend.maskImage = effectiveMask
        return blend.outputImage?.cropped(to: image.extent) ?? image
    }

    /// هل يكتشف Vision شخصًا في هذه المعاينة؟ للواجهة بصدق
    /// قبل تفعيل القناع — لا قناع وهمي فوق صورة بلا لاعب.
    static func detectsPerson(data: Data) -> Bool {
        guard let cg = VisionSmartAnalyzer.downscaledImage(
            data: data, maxPixel: 512) else { return false }
        let request = VNDetectHumanRectanglesRequest()
        let handler = VNImageRequestHandler(cgImage: cg, options: [:])
        try? handler.perform([request])
        return (request.results ?? []).contains { $0.confidence > 0.4 }
    }

    /// قناع أبيض=شخص بمقاس امتداد الصورة، مخزن مؤقتًا.
    static func personMask(for image: CIImage) -> CIImage? {
        let key = contentKey(for: image)
        cacheLock.lock()
        if let cached = cache[key] {
            cacheLock.unlock()
            return scaled(cached, to: image.extent)
        }
        if misses.contains(key) {
            cacheLock.unlock()
            return nil
        }
        cacheLock.unlock()

        // تقسيم على نسخة مصغرة: أسرع وذاكرة أقل، والقناع
        // الناعم لا يحتاج دقة كاملة
        let extent = image.extent
        guard extent.width > 0, extent.height > 0 else { return nil }
        let scale = min(1, 512 / max(extent.width, extent.height))
        let small = image.transformed(
            by: CGAffineTransform(scaleX: scale, y: scale))
        let request = VNGeneratePersonSegmentationRequest()
        request.qualityLevel = .balanced
        request.outputPixelFormat = kCVPixelFormatType_OneComponent8
        let handler = VNImageRequestHandler(ciImage: small,
                                            options: [:])
        try? handler.perform([request])
        guard let buffer = request.results?.first?.pixelBuffer else {
            cacheLock.lock()
            misses.insert(key)
            if misses.count > 64 { misses.removeAll() }
            cacheLock.unlock()
            return nil
        }
        let mask = CIImage(cvPixelBuffer: buffer)
        // تحقق أن القناع فيه شخص فعلًا لا أسود كامل
        guard maskHasPerson(mask) else {
            cacheLock.lock()
            misses.insert(key)
            cacheLock.unlock()
            return nil
        }
        cacheLock.lock()
        if cache.count > 24 { cache.removeAll() }
        cache[key] = mask
        cacheLock.unlock()
        return scaled(mask, to: extent)
    }

    private static func scaled(_ mask: CIImage,
                               to extent: CGRect) -> CIImage {
        let maskExtent = mask.extent
        guard maskExtent.width > 0, maskExtent.height > 0 else {
            return mask
        }
        let transform = CGAffineTransform(
            scaleX: extent.width / maskExtent.width,
            y: extent.height / maskExtent.height)
            .translatedBy(x: extent.origin.x, y: extent.origin.y)
        return mask.transformed(by: transform).cropped(to: extent)
    }

    private static func maskHasPerson(_ mask: CIImage) -> Bool {
        let average = CIFilter.areaAverage()
        average.inputImage = mask
        average.extent = mask.extent
        guard let output = average.outputImage else { return false }
        var pixel = [UInt8](repeating: 0, count: 4)
        ImageEditor.context.render(
            output, toBitmap: &pixel, rowBytes: 4,
            bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
            format: .RGBA8,
            colorSpace: CGColorSpaceCreateDeviceRGB())
        // متوسط فوق 1% يعني حضور شخص فعلي في القناع
        return pixel[0] > 3
    }

    /// مفتاح محتوى من تصغير 16×16: نفس الصورة بأي مقاس عرض
    /// تشارك القناع نفسه، وصورة مختلفة لا ترث قناع غيرها عمليًا.
    private static func contentKey(for image: CIImage) -> UInt64 {
        let tiny = image.transformed(by: CGAffineTransform(
            scaleX: 16 / max(image.extent.width, 1),
            y: 16 / max(image.extent.height, 1)))
        var bytes = [UInt8](repeating: 0, count: 16 * 16 * 4)
        ImageEditor.context.render(
            tiny, toBitmap: &bytes, rowBytes: 64,
            bounds: CGRect(x: 0, y: 0, width: 16, height: 16),
            format: .RGBA8,
            colorSpace: CGColorSpaceCreateDeviceRGB())
        // FNV-1a
        var hash: UInt64 = 1469598103934665603
        for byte in bytes {
            hash ^= UInt64(byte)
            hash = hash &* 1099511628211
        }
        return hash
    }
}
