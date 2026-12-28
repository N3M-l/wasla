import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation

/// منحنى قوة إزالة النويز المقترحة من ISO الصورة نفسها (المرحلة 05).
///
/// منطق نقي قابل للاختبار دون جهاز: نقاط ارتكاز متدرجة لوغاريتميًا
/// (كل مضاعفة ISO خطوة متساوية)، وقيم 0...100 بأسلوب منزلقات
/// المحرر. ISO مجهول أو غير صالح يعني «لا اقتراح» بصراحة — لا
/// نخترع قوة لصورة لا نعرف أيزوها.
///
/// حدود التقنية بصدق: هذا ليس إزالة نويز بالذكاء الاصطناعي ولا
/// يدّعي مستوى Lightroom Denoise؛ التنفيذ الفعلي CINoiseReduction
/// ووسيط لوني (CIMedianFilter) وتمويه لوني ممزوج من Core Image،
/// وحدودها موثقة في README.
///
/// عند غياب ISO (PNG/مصدّرة/معرض) لا يتعطل التلقائي:
/// `NoiseEstimator` يقدّر الضوضاء من الصورة نفسها (انحراف
/// المناطق المسطحة) ويقترح قيمًا بمصدر معلن «تحليل الصورة».
enum NoiseCurve {

    /// مصدر الاقتراح بصدق: ISO معروف أو تحليل بكسلات الصورة.
    enum Source: Equatable, Sendable {
        case iso(Int)
        case imageAnalysis
    }

    struct Suggestion: Equatable, Sendable {
        /// ضوضاء الإضاءة 0...100
        var luminance: Double
        /// ضوضاء اللون 0...100
        var color: Double
        /// حفظ التفاصيل 0...100 — ينخفض كلما ارتفع ISO
        var detail: Double
        var source: Source = .imageAnalysis
    }

    /// نقاط الارتكاز: (ISO، إضاءة، لون). مضبوطة محافظة لحفظ
    /// ملامح اللاعبين والعشب: عند ISO 6400 (أعلى عيّنة حقيقية
    /// لدينا) الإضاءة 58 لا 100.
    private static let anchors: [(iso: Double, luminance: Double, color: Double)] = [
        (100, 5, 10),
        (400, 12, 18),
        (800, 20, 25),
        (1600, 32, 35),
        (3200, 45, 45),
        (6400, 58, 55),
        (12800, 70, 65),
        (25600, 80, 72),
        (51200, 86, 78),
    ]

    /// اقتراح لصورة واحدة من أيزوها؛ nil إن كان ISO مجهولًا/غير صالح.
    static func suggested(iso: Int?) -> Suggestion? {
        guard let iso, iso > 0 else { return nil }
        let value = Double(iso)
        let luminance: Double
        let color: Double
        if value <= anchors[0].iso {
            luminance = anchors[0].luminance
            color = anchors[0].color
        } else if value >= anchors[anchors.count - 1].iso {
            luminance = anchors[anchors.count - 1].luminance
            color = anchors[anchors.count - 1].color
        } else {
            var lower = anchors[0]
            var upper = anchors[anchors.count - 1]
            for index in 1..<anchors.count where value <= anchors[index].iso {
                lower = anchors[index - 1]
                upper = anchors[index]
                break
            }
            // استيفاء خطي على محور log2(ISO): مضاعفة الأيزو خطوة واحدة
            let fraction = (log2(value) - log2(lower.iso))
                / (log2(upper.iso) - log2(lower.iso))
            luminance = lower.luminance
                + fraction * (upper.luminance - lower.luminance)
            color = lower.color + fraction * (upper.color - lower.color)
        }
        let detail = min(75, max(30, 75 - luminance * 0.5))
        return Suggestion(luminance: rounded(luminance),
                          color: rounded(color),
                          detail: rounded(detail),
                          source: .iso(iso))
    }

    private static func rounded(_ value: Double) -> Double {
        (value * 10).rounded() / 10
    }

    /// تطبيق الاقتراح على وصفة تعديل: يمس قيم النويز فقط ويحفظ
    /// بقية التعديلات والوضع (سريع/جودة) كما هي.
    static func applying(_ suggestion: Suggestion,
                         to edit: EditSettings) -> EditSettings {
        var result = edit
        result.noiseReduction = suggestion.luminance
        result.colorNoiseReduction = suggestion.color
        result.noiseDetail = suggestion.detail
        return result
    }

    /// جماعي حسب ISO كل صورة على حدة: صورة ISO 250 لا تأخذ قوة
    /// صورة ISO 6400. من لا ISO معروف له يُتخطى في هذه الدالة
    /// النقية؛ مسار التطبيق يمرر تقدير تحليل الصورة بدل التخطي.
    static func applySuggestedBatch(
        _ items: [(iso: Int?, edit: EditSettings)]
    ) -> (edits: [EditSettings], applied: Int, skippedNoISO: Int) {
        var edits: [EditSettings] = []
        edits.reserveCapacity(items.count)
        var applied = 0
        var skipped = 0
        for item in items {
            if let suggestion = suggested(iso: item.iso) {
                edits.append(applying(suggestion, to: item.edit))
                applied += 1
            } else {
                edits.append(item.edit)
                skipped += 1
            }
        }
        return (edits, applied, skipped)
    }
}

/// تنفيذ إزالة النويز بمرشحات Core Image المتاحة فعليًا على الجهاز:
///
/// - ضوضاء الإضاءة: `CINoiseReduction` (noiseLevel + sharpness
///   لحفظ الحواف، وتقوده قيمة «حفظ التفاصيل»).
/// - ضوضاء اللون: وسيط `CIMedianFilter` ممزوج بشفافية متناسبة
///   (يقتل بقع اللون دون مسح الحواف)، وفي وضع الجودة طبقة
///   تمويه غاوسي خفيفة ممزوجة فوقه لتنعيم تدرجات اللون.
/// - وضع سريع: مرور واحد خفيف (للمباريات والتسليم الفوري).
/// - وضع جودة: وسيط + تمويه لوني + CINoiseReduction كامل +
///   استرجاع تفاصيل خفيف بقناع حدة صغير النطاق.
///
/// لا نموذج ذكاء اصطناعي هنا ولا ادعاء به؛ على ISO شديد الارتفاع
/// ستبقى بقايا نويز أو ليونة — هذا حدّ التقنية الموثق.
enum NoiseEngine {

    static func apply(_ edit: EditSettings, to input: CIImage) -> CIImage {
        let luminance = clamped(edit.noiseReduction)
        let color = clamped(edit.colorNoiseReduction)
        guard luminance > 0 || color > 0 else { return input }
        let detail = clamped(edit.noiseDetail)
        var image = input

        switch edit.noiseMode {
        case .fast:
            if color > 0 {
                image = medianBlend(image, alpha: color / 100 * 0.5)
            }
            if luminance > 0 {
                image = luminanceReduction(image,
                                           strength: luminance / 100 * 0.045,
                                           detail: detail)
            }
        case .quality:
            if color > 0 {
                image = medianBlend(image, alpha: color / 100 * 0.75)
                image = blurBlend(image,
                                  radius: 1 + color / 100 * 2,
                                  alpha: color / 100 * 0.35)
            }
            if luminance > 0 {
                image = luminanceReduction(image,
                                           strength: luminance / 100 * 0.06,
                                           detail: detail)
                // استرجاع تفاصيل محافظ: حدة صغيرة النطاق بقدر
                // قيمة الحفظ، دون إعادة إبراز النويز بقوة.
                if detail > 0 {
                    let f = CIFilter.unsharpMask()
                    f.inputImage = image
                    f.radius = 1.2
                    f.intensity = Float(detail / 100 * 0.25)
                    image = (f.outputImage ?? image).cropped(to: input.extent)
                }
            }
        }
        return image.cropped(to: input.extent)
    }

    private static func clamped(_ value: Double) -> Double {
        min(100, max(0, value))
    }

    private static func luminanceReduction(_ image: CIImage,
                                           strength: Double,
                                           detail: Double) -> CIImage {
        let f = CIFilter.noiseReduction()
        f.inputImage = image
        f.noiseLevel = Float(strength)
        // حفظ التفاصيل يقود حدة المرشح: 0 يعني أنعم، 100 أحدّ حواف
        f.sharpness = Float(0.2 + detail / 100 * 0.6)
        return (f.outputImage ?? image).cropped(to: image.extent)
    }

    /// وسيط لوني ممزوج: alpha 0 يعني الأصل، 1 يعني الوسيط كاملًا.
    private static func medianBlend(_ image: CIImage, alpha: Double) -> CIImage {
        guard let median = CIFilter(name: "CIMedianFilter") else { return image }
        median.setValue(image, forKey: kCIInputImageKey)
        guard let filtered = median.outputImage else { return image }
        return blend(foreground: filtered.cropped(to: image.extent),
                     background: image, alpha: alpha)
    }

    private static func blurBlend(_ image: CIImage, radius: Double,
                                  alpha: Double) -> CIImage {
        let f = CIFilter.gaussianBlur()
        f.inputImage = image
        f.radius = Float(radius)
        guard let blurred = f.outputImage else { return image }
        return blend(foreground: blurred.cropped(to: image.extent),
                     background: image, alpha: alpha)
    }

    private static func blend(foreground: CIImage, background: CIImage,
                              alpha: Double) -> CIImage {
        guard alpha > 0 else { return background }
        guard let constant = CIFilter(name: "CIConstantColorGenerator"),
              let blender = CIFilter(name: "CIBlendWithAlphaMask")
        else { return background }
        constant.setValue(CIColor(red: 1, green: 1, blue: 1,
                                  alpha: CGFloat(min(1, alpha))),
                          forKey: kCIInputColorKey)
        guard let mask = constant.outputImage?.cropped(to: background.extent)
        else { return background }
        blender.setValue(foreground, forKey: kCIInputImageKey)
        blender.setValue(background, forKey: kCIInputBackgroundImageKey)
        blender.setValue(mask, forKey: kCIInputMaskImageKey)
        return (blender.outputImage ?? background).cropped(to: background.extent)
    }
}

/// تقدير ضوضاء من الصورة نفسها عند غياب ISO (PNG/مصدّرة/معرض):
/// نقسم نسخة قريبة من الدقة الأصلية إلى كتل 16×16 ونأخذ
/// الانحراف المعياري للإضاءة واللون في أهدأ ربع من الكتل
/// (مناطق مسطحة: سماء/جدار/عشب بعيد) — الحواف والملمس في
/// الكتل الصاخبة تُستبعد بالربع الأدنى، فيبقى أرضية النويز.
/// تقدير محافظ بسقوف، لا يدّعي معرفة ISO، ومصدره معلن.
enum NoiseEstimator {

    /// من بيانات صورة: فك مصغر بسقف 1600px (تصغير أكبر يمحو
    /// النويز بالمتوسط فيكذب التقدير). يعمل خارج الخيط الرئيسي
    /// عند الاستدعاء من الواجهة/الدفعات.
    static func estimate(data: Data) -> NoiseCurve.Suggestion? {
        guard let cg = VisionSmartAnalyzer.downscaledImage(
            data: data, maxPixel: 1600) else { return nil }
        return estimate(cgImage: cg)
    }

    static func estimate(cgImage: CGImage) -> NoiseCurve.Suggestion? {
        guard let pixels = rgbaPixels(cgImage) else { return nil }
        return estimate(rgba: pixels.bytes,
                        width: pixels.width, height: pixels.height)
    }

    /// قلب نقي قابل للاختبار: RGBA بايتات صفًا صفًا.
    static func estimate(rgba bytes: [UInt8], width: Int,
                         height: Int) -> NoiseCurve.Suggestion? {
        let block = 16
        guard width >= block * 2, height >= block * 2,
              bytes.count >= width * height * 4 else { return nil }
        var luminanceSigmas: [Double] = []
        var colorSigmas: [Double] = []
        for blockY in stride(from: 0, to: height - block + 1, by: block) {
            for blockX in stride(from: 0, to: width - block + 1, by: block) {
                var sumL = 0.0, sumL2 = 0.0
                var sumRG = 0.0, sumRG2 = 0.0
                var sumBG = 0.0, sumBG2 = 0.0
                let n = Double(block * block)
                for y in blockY..<(blockY + block) {
                    var i = (y * width + blockX) * 4
                    for _ in 0..<block {
                        let r = Double(bytes[i]) / 255
                        let g = Double(bytes[i + 1]) / 255
                        let b = Double(bytes[i + 2]) / 255
                        let lum = 0.2126 * r + 0.7152 * g + 0.0722 * b
                        sumL += lum; sumL2 += lum * lum
                        let rg = r - g, bg = b - g
                        sumRG += rg; sumRG2 += rg * rg
                        sumBG += bg; sumBG2 += bg * bg
                        i += 4
                    }
                }
                func sigma(_ sum: Double, _ sum2: Double) -> Double {
                    let mean = sum / n
                    return sqrt(max(0, sum2 / n - mean * mean))
                }
                luminanceSigmas.append(sigma(sumL, sumL2))
                colorSigmas.append(
                    (sigma(sumRG, sumRG2) + sigma(sumBG, sumBG2)) / 2)
            }
        }
        guard luminanceSigmas.count >= 4 else { return nil }
        return suggestion(
            luminanceSigma: lowerQuartile(luminanceSigmas),
            colorSigma: lowerQuartile(colorSigmas))
    }

    /// تحويل انحراف المناطق المسطحة لقوة منزلقات محافظة:
    /// صورة نظيفة (σ≈0.004) تأخذ حدًا أدنى خفيفًا 5 لا صفرًا
    /// حتى يعمل «تطبيق» دائمًا، وصاخبة (σ≈0.06) نحو 50.
    static func suggestion(luminanceSigma: Double,
                           colorSigma: Double) -> NoiseCurve.Suggestion {
        let luminance = clamp((luminanceSigma - 0.004) * 900, 5, 75)
        let color = clamp((colorSigma - 0.003) * 800, 5, 70)
        let detail = clamp(75 - luminance * 0.5, 30, 75)
        return NoiseCurve.Suggestion(
            luminance: (luminance * 10).rounded() / 10,
            color: (color * 10).rounded() / 10,
            detail: (detail * 10).rounded() / 10,
            source: .imageAnalysis)
    }

    /// اقتراح واحد دائمًا عند توفر صورة: ISO إن عُرف، وإلا تحليل.
    static func suggestion(iso: Int?, data: Data?)
        -> NoiseCurve.Suggestion? {
        if let byISO = NoiseCurve.suggested(iso: iso) { return byISO }
        guard let data else { return nil }
        return estimate(data: data)
    }

    private static func lowerQuartile(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        let index = min(sorted.count - 1,
                        max(0, Int(Double(sorted.count) * 0.25)))
        return sorted[index]
    }

    private static func clamp(_ value: Double, _ low: Double,
                              _ high: Double) -> Double {
        min(high, max(low, value))
    }

    private static func rgbaPixels(_ cgImage: CGImage)
        -> (bytes: [UInt8], width: Int, height: Int)? {
        let width = cgImage.width, height = cgImage.height
        guard width > 0, height > 0 else { return nil }
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(
            data: &bytes, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.interpolationQuality = .none
        context.draw(cgImage, in: CGRect(x: 0, y: 0,
                                         width: width, height: height))
        return (bytes, width, height)
    }
}
