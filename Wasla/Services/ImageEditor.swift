import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit

/// محرك تعديل بـ Core Image على GPU: تعريض وتباين وحرارة لون وحدة
/// وتقليل ضوضاء لأيزو عالٍ، دون أي تمويه افتراضي يفسد الحدة.
enum ImageEditor {
    static let context = CIContext(options: [.useSoftwareRenderer: false])

    static func render(data: Data, edit: EditSettings) -> UIImage? {
        guard let cg = renderCGImage(data: data, edit: edit) else { return nil }
        return UIImage(cgImage: cg)
    }

    static func renderCGImage(data: Data, edit: EditSettings) -> CGImage? {
        guard var image = CIImage(data: data, options: [.applyOrientationProperty: true]) else { return nil }
        image = apply(edit, to: image)
        return context.createCGImage(image, from: image.extent)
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
        let edited = apply(edit, to: scaled)
        guard let cg = context.createCGImage(edited, from: edited.extent) else { return nil }
        return UIImage(cgImage: cg).jpegData(compressionQuality: 0.8)
    }

    static func apply(_ e: EditSettings, to input: CIImage) -> CIImage {
        var image = input

        // تسوية الأفق
        if e.straighten != 0 {
            let rad = CGFloat(e.straighten * .pi / 180)
            image = image.transformed(by: CGAffineTransform(rotationAngle: rad))
        }
        // تقليل الضوضاء قبل الحدة، وبقوة تحفظ الحواف
        if e.noiseReduction > 0 {
            let f = CIFilter.noiseReduction()
            f.inputImage = image
            f.noiseLevel = Float(e.noiseReduction / 100 * 0.06)
            f.sharpness = 0.45
            image = f.outputImage ?? image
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
            let f = CIFilter.highlightShadowAdjust()
            f.inputImage = image
            f.highlightAmount = Float(1 + e.highlights / 200)
            f.shadowAmount = Float(e.shadows / 100)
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
        // الوضوح وإزالة الضباب: قناع تفاصيل موضعي
        let detail = e.clarity + e.dehaze * 0.7
        if detail != 0 {
            let f = CIFilter.unsharpMask()
            f.inputImage = image
            f.radius = 8
            f.intensity = Float(detail / 100 * 0.6)
            image = f.outputImage ?? image
        }
        // الحدة أخيرًا
        if e.sharpness > 0 {
            let f = CIFilter.sharpenLuminance()
            f.inputImage = image
            f.sharpness = Float(e.sharpness / 100 * 1.2)
            image = f.outputImage ?? image
        }
        return image
    }
}
