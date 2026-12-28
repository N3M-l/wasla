import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation

/// محرك الأقنعة المتعددة: يولّد قناع كل AdjustmentMask
/// برمجيًا بإحداثيات معيارية فوق امتداد الصورة الحالي، فيعمل
/// المنطق نفسه بدقة المعاينة المصغرة وبدقة التصدير الكاملة،
/// ثم يمزج نسخة معدّلة فوق الصورة بـ CIBlendWithMask
/// (أبيض = التعديل كامل، أسود = الأصل، رمادي = بينهما).
///
/// - خطي/شعاعي: تدرجات Core Image بلا دقة ثابتة أصلًا.
/// - فرشاة: تُرسم ضرباتها في خريطة رمادية بسقف 1600px للضلع
///   الأطول ثم تُمدّ لامتداد الصورة — حواف الفرشاة ناعمة
///   بطبيعتها فلا يظهر فرق عند التصدير الكامل، والرسم مخزن
///   مؤقتًا ببصمة محتوى فلا يتكرر مع سحب منزلقات التعديل.
/// - شخص/خلفية: تقسيم Vision نفسه في PersonMaskEngine؛ بلا
///   شخص مكتشف يُتخطى القناع بلا أثر مدّعى.
enum MaskEngine {

    /// تطبيق كل الأقنعة المفعّلة بالترتيب فوق الصورة.
    static func apply(masks: [AdjustmentMask], to image: CIImage) -> CIImage {
        var result = image
        for mask in masks where mask.hasEffect {
            result = apply(mask: mask, to: result)
        }
        return result
    }

    static func apply(mask: AdjustmentMask, to image: CIImage) -> CIImage {
        guard mask.hasEffect,
              let maskImage = maskImage(for: mask, extent: image.extent,
                                        source: image)
        else { return image }
        let adjusted = applyAdjustments(mask.adjustments.sanitized,
                                        to: image)
        let blend = CIFilter.blendWithMask()
        blend.inputImage = adjusted
        blend.backgroundImage = image
        blend.maskImage = maskImage
        return blend.outputImage?.cropped(to: image.extent) ?? image
    }

    /// تعديلات القناع على نسخة كاملة قبل المزج — نفس مرشحات
    /// المحرر العام حتى تتطابق المعاينة والتصدير.
    static func applyAdjustments(_ adjustments: MaskAdjustments,
                                 to input: CIImage) -> CIImage {
        var image = input
        if adjustments.exposure != 0 {
            let filter = CIFilter.exposureAdjust()
            filter.inputImage = image
            filter.ev = Float(adjustments.exposure)
            image = filter.outputImage ?? image
        }
        if adjustments.shadows != 0 {
            let filter = CIFilter.highlightShadowAdjust()
            filter.inputImage = image
            filter.shadowAmount = Float(adjustments.shadows / 100)
            filter.highlightAmount = 1
            image = filter.outputImage ?? image
        }
        if adjustments.saturation != 0 {
            let filter = CIFilter.colorControls()
            filter.inputImage = image
            filter.saturation = Float(1 + adjustments.saturation / 100)
            image = filter.outputImage ?? image
        }
        if adjustments.clarity != 0 {
            let filter = CIFilter.unsharpMask()
            filter.inputImage = image
            filter.radius = 8
            filter.intensity = Float(adjustments.clarity / 100 * 0.6)
            image = filter.outputImage ?? image
        }
        if adjustments.noiseReduction > 0 {
            let filter = CIFilter.noiseReduction()
            filter.inputImage = image
            filter.noiseLevel = Float(
                adjustments.noiseReduction / 100 * 0.09)
            filter.sharpness = 0.35
            image = filter.outputImage ?? image
        }
        return image
    }

    /// صورة القناع (أبيض = داخل) بمقاس الامتداد، مع العكس.
    /// nil يعني لا قناع فعلي (فرشاة فارغة/لا شخص) فلا مزج.
    static func maskImage(for mask: AdjustmentMask, extent: CGRect,
                          source: CIImage) -> CIImage? {
        guard extent.width > 0, extent.height > 0 else { return nil }
        let base: CIImage?
        switch mask.kind {
        case .brush:
            base = brushMask(mask, extent: extent)
        case .linear:
            base = linearMask(mask, extent: extent)
        case .radial:
            base = radialMask(mask, extent: extent)
        case .person:
            base = PersonMaskEngine.personMask(for: source)
        case .background:
            base = PersonMaskEngine.personMask(for: source)
                .map { inverted($0, extent: extent) }
        }
        guard var result = base else { return nil }
        result = result.cropped(to: extent)
        if mask.isInverted {
            result = inverted(result, extent: extent)
        }
        return result
    }

    private static func inverted(_ image: CIImage,
                                 extent: CGRect) -> CIImage {
        let filter = CIFilter.colorInvert()
        filter.inputImage = image
        return filter.outputImage?.cropped(to: extent) ?? image
    }

    /// نقطة معيارية (y من الأعلى) إلى إحداثيات CI (y من الأسفل).
    private static func ciPoint(_ point: MaskPoint,
                                extent: CGRect) -> CGPoint {
        CGPoint(x: extent.origin.x + CGFloat(point.x) * extent.width,
                y: extent.origin.y
                    + CGFloat(1 - point.y) * extent.height)
    }

    private static func linearMask(_ mask: AdjustmentMask,
                                   extent: CGRect) -> CIImage? {
        let endpoints = MaskGeometry.linearEndpoints(mask)
        let filter = CIFilter.linearGradient()
        filter.point0 = ciPoint(endpoints.start, extent: extent)
        filter.point1 = ciPoint(endpoints.end, extent: extent)
        filter.color0 = CIColor.white
        filter.color1 = CIColor.black
        return filter.outputImage?.cropped(to: extent)
    }

    private static func radialMask(_ mask: AdjustmentMask,
                                   extent: CGRect) -> CIImage? {
        let feather = MaskClamp.unit(mask.radialFeather, fallback: 0.55)
        let filter = CIFilter.radialGradient()
        filter.center = .zero
        filter.radius0 = Float(max(0, 1 - feather))
        filter.radius1 = 1
        filter.color0 = CIColor.white
        filter.color1 = CIColor.black
        guard let unit = filter.outputImage else { return nil }
        // تدرج دائري في فضاء الوحدة يُمدّ بأنصاف أقطار معيارية
        // مستقلة للعرض والارتفاع فيصير بيضاويًا عند الحاجة،
        // وبدقة الامتداد الفعلية مهما كانت (معاينة أو تصدير).
        let center = ciPoint(mask.radialCenter.clamped, extent: extent)
        let transform = CGAffineTransform(
            a: CGFloat(MaskClamp.value(mask.radialRadiusX, 0.02...1.5,
                                       fallback: 0.32)) * extent.width,
            b: 0, c: 0,
            d: CGFloat(MaskClamp.value(mask.radialRadiusY, 0.02...1.5,
                                       fallback: 0.32)) * extent.height,
            tx: center.x, ty: center.y)
        return unit.transformed(by: transform).cropped(to: extent)
    }

    // MARK: - فرشاة

    private static let brushCacheLock = NSLock()
    private static var brushCache: [UInt64: CIImage] = [:]
    /// سقف خريطة الفرشاة: حواف ناعمة، فلا حاجة لدقة كاملة.
    static let brushRasterMaxDimension: CGFloat = 1600

    private static func brushMask(_ mask: AdjustmentMask,
                                  extent: CGRect) -> CIImage? {
        let strokes = mask.brushStrokes.filter { !$0.isEmpty }
        guard !strokes.isEmpty else { return nil }
        let scale = min(1, brushRasterMaxDimension
                        / max(extent.width, extent.height))
        let rasterWidth = max(1, Int((extent.width * scale).rounded()))
        let rasterHeight = max(1, Int((extent.height * scale).rounded()))
        let key = brushCacheKey(mask, strokes: strokes,
                                width: rasterWidth, height: rasterHeight)
        brushCacheLock.lock()
        let cached = brushCache[key]
        brushCacheLock.unlock()
        let raster: CIImage
        if let cached {
            raster = cached
        } else {
            guard let drawn = drawBrush(mask, strokes: strokes,
                                        width: rasterWidth,
                                        height: rasterHeight)
            else { return nil }
            raster = drawn
            brushCacheLock.lock()
            if brushCache.count > 16 { brushCache.removeAll() }
            brushCache[key] = drawn
            brushCacheLock.unlock()
        }
        // مدّ الخريطة لامتداد الصورة الفعلي (أصل قد لا يكون صفرًا
        // بعد الاستقامة) — نفس المنطق للمعاينة والتصدير.
        let transform = CGAffineTransform(
            a: extent.width / CGFloat(rasterWidth), b: 0, c: 0,
            d: extent.height / CGFloat(rasterHeight),
            tx: extent.origin.x, ty: extent.origin.y)
        return raster.transformed(by: transform).cropped(to: extent)
    }

    private static func drawBrush(_ mask: AdjustmentMask,
                                  strokes: [[MaskPoint]],
                                  width: Int, height: Int) -> CIImage? {
        let colorSpace = CGColorSpaceCreateDeviceGray()
        guard let context = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return nil }
        context.setFillColor(gray: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let lineWidth = CGFloat(
            MaskClamp.value(mask.brushSize, 0.01...0.6, fallback: 0.12))
            * CGFloat(min(width, height))
        context.setStrokeColor(gray: 1, alpha: 1)
        context.setFillColor(gray: 1, alpha: 1)
        context.setLineWidth(max(1, lineWidth))
        context.setLineCap(.round)
        context.setLineJoin(.round)
        func pixel(_ point: MaskPoint) -> CGPoint {
            let clamped = point.clamped
            // سياق CG أصله أسفل-يسار، ونقاط القناع y من الأعلى
            return CGPoint(x: CGFloat(clamped.x) * CGFloat(width),
                           y: CGFloat(1 - clamped.y) * CGFloat(height))
        }
        for stroke in strokes {
            if stroke.count == 1, let only = stroke.first {
                let center = pixel(only)
                let radius = max(0.5, lineWidth / 2)
                context.fillEllipse(in: CGRect(
                    x: center.x - radius, y: center.y - radius,
                    width: radius * 2, height: radius * 2))
                continue
            }
            context.beginPath()
            for (index, point) in stroke.enumerated() {
                let location = pixel(point)
                if index == 0 {
                    context.move(to: location)
                } else {
                    context.addLine(to: location)
                }
            }
            context.strokePath()
        }
        guard let cgImage = context.makeImage() else { return nil }
        var image = CIImage(cgImage: cgImage)
        // النعومة تمويه غاوسي بنسبة من نصف قطر الفرشاة نفسه،
        // فتبقى الحافة متناسبة عند أي دقة عرض أو تصدير.
        let feather = MaskClamp.unit(mask.brushFeather, fallback: 0.5)
        if feather > 0 {
            let blur = CIFilter.gaussianBlur()
            blur.inputImage = image
            blur.radius = Float(feather * lineWidth / 2 * 0.9)
            if let blurred = blur.outputImage {
                image = blurred.cropped(
                    to: CGRect(x: 0, y: 0, width: width, height: height))
            }
        }
        return image
    }

    /// بصمة محتوى الفرشاة (FNV-1a على النقاط والحجم والنعومة
    /// ومقاس الخريطة) — تغيير أي منها يرسم من جديد، وسحب
    /// منزلق تعديل لا يعيد الرسم.
    private static func brushCacheKey(_ mask: AdjustmentMask,
                                      strokes: [[MaskPoint]],
                                      width: Int, height: Int) -> UInt64 {
        var hash: UInt64 = 1469598103934665603
        func mix(_ value: UInt64) {
            var remaining = value
            for _ in 0..<8 {
                hash ^= remaining & 0xFF
                hash = hash &* 1099511628211
                remaining >>= 8
            }
        }
        mix(UInt64(width))
        mix(UInt64(height))
        mix(mask.brushSize.bitPattern)
        mix(mask.brushFeather.bitPattern)
        for stroke in strokes {
            mix(UInt64(stroke.count))
            for point in stroke {
                mix(point.x.bitPattern)
                mix(point.y.bitPattern)
            }
        }
        return hash
    }
}
