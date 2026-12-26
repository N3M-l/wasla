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
