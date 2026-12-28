import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit
import ImageIO

/// محرك تعديل بـ Core Image على GPU: تعريض وتباين وحرارة لون وحدة
/// وتقليل ضوضاء لأيزو عالٍ، دون أي تمويه افتراضي يفسد الحدة.
enum ImageEditor {
    static let context = CIContext(options: [.useSoftwareRenderer: false])

    /// معاينة رخيصة أثناء سحب المنزلقات: تصغير المصدر أولًا
    /// لحد أقصى 1600 بكسل، والتصدير يبقى كامل الدقة دائمًا.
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
        let edited = apply(previewEdit, to: scaled)
        guard let cg = context.createCGImage(edited, from: edited.extent)
        else { return nil }
        return UIImage(cgImage: cg)
    }

    static func render(data: Data, edit: EditSettings) -> UIImage? {
        guard let cg = renderCGImage(data: data, edit: edit) else { return nil }
        return UIImage(cgImage: cg)
    }

    static func renderCGImage(data: Data, edit: EditSettings,
                              colorSpace: OutputColorSpace = .sRGB) -> CGImage? {
        guard var image = CIImage(data: data, options: [.applyOrientationProperty: true]) else { return nil }
        image = apply(edit, to: image)
        return context.createCGImage(image, from: image.extent,
                                     format: .RGBA8,
                                     colorSpace: colorSpace.cgColorSpace)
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
            image = image.transformed(by: CGAffineTransform(rotationAngle: rad))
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
        // في إحداثيات الصورة الكاملة؛ بلا شخص مكتشف لا أثر
        image = PersonMaskEngine.apply(edit: e, to: image)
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
        blur.radius = 2
        guard let mask = blur.outputImage?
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
        return image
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
