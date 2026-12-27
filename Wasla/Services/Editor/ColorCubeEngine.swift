import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation

/// محرك ألوان HSL + تدرّج لوني (Color Grading) عبر مكعب لون
/// CIColorCubeWithColorSpace بحجم 32³. المنطق الرياضي نقي في
/// `transform` وقابل للاختبار دون Core Image، والمكعب يُبنى مرة
/// ويُخزّن مؤقتًا بمفتاح من القيم المكمّاة (خطوة 0.1) فلا يُعاد
/// بناؤه مع كل رسم بنفس الإعدادات.
enum ColorCubeEngine {

    /// بُعد المكعب لكل محور (32³ = 32768 لونًا).
    static let cubeDimension = 32

    // MARK: - التطبيق على صورة

    /// يطبّق تعديلات HSL ثم التدرّج اللوني على الصورة.
    /// عند الحياد الكامل تُعاد الصورة كما هي دون أي فلتر.
    static func apply(hsl: HSLAdjustments,
                      grading: ColorGrading,
                      to image: CIImage) -> CIImage {
        if hsl.isNeutral && grading.isNeutral { return image }

        let quantized = quantizedValues(hsl: hsl, grading: grading)
        if quantized.hsl.isNeutral && quantized.grading.isNeutral {
            return image
        }

        let filter = CIFilter.colorCubeWithColorSpace()
        filter.inputImage = image
        filter.cubeDimension = Float(cubeDimension)
        filter.cubeData = cubeData(for: quantized)
        filter.colorSpace = CGColorSpace(name: CGColorSpace.sRGB)
            ?? CGColorSpaceCreateDeviceRGB()
        return filter.outputImage ?? image
    }

    // MARK: - المنطق النقي

    /// يحوّل لونًا واحدًا (كل مكوّن 0...1): أولًا HSL لكل قناة
    /// لون بأوزان قرب من مركز القناة في فضاء الـ hue، ثم تدرّج
    /// الظلال/الوسط/الإضاءات حسب الإضاءة و`balance`.
    /// الناتج مضغوط دائمًا داخل 0...1.
    static func transform(red: Double, green: Double, blue: Double,
                          hsl: HSLAdjustments,
                          grading: ColorGrading)
        -> (red: Double, green: Double, blue: Double) {
        var r = clamp01(red)
        var g = clamp01(green)
        var b = clamp01(blue)

        if !hsl.isNeutral {
            (r, g, b) = applyingHSL(red: r, green: g, blue: b, hsl: hsl)
        }
        if !grading.isNeutral {
            (r, g, b) = applyingGrading(red: r, green: g, blue: b,
                                        grading: grading)
        }
        return (clamp01(r), clamp01(g), clamp01(b))
    }

    // MARK: - HSL لكل قناة

    /// مراكز القنوات الثماني على دائرة الـ hue (درجات)، بترتيب دائري.
    private static func channels(of hsl: HSLAdjustments)
        -> [(center: Double, adjustment: HSLChannelAdjustment)] {
        [
            (0, hsl.red),
            (30, hsl.orange),
            (60, hsl.yellow),
            (120, hsl.green),
            (180, hsl.aqua),
            (240, hsl.blue),
            (275, hsl.purple),
            (320, hsl.magenta)
        ]
    }

    private static func applyingHSL(red: Double, green: Double, blue: Double,
                                    hsl: HSLAdjustments)
        -> (Double, Double, Double) {
        var (hue, saturation, lightness) = rgbToHSL(red: red, green: green,
                                                    blue: blue)
        // الرمادي الصافي بلا hue؛ لا يمسّه HSL (خصوصًا الإضاءة
        // لا تتسرّب إليه من قناة الأحمر عند hue = 0).
        guard saturation > 0 else { return (red, green, blue) }

        // أوزان القرب: استيفاء سلس بين مركزي القناتين المجاورتين
        // على الدائرة، ومجموع الوزنين 1 دائمًا — فتعديل موحّد على
        // كل القنوات يعطي أثره الكامل دون مضاعفة أو فجوات.
        let list = channels(of: hsl)
        var hueShift = 0.0
        var saturationShift = 0.0
        var luminanceShift = 0.0
        for index in list.indices {
            let current = list[index]
            let next = list[(index + 1) % list.count]
            let span = angularSpan(from: current.center, to: next.center)
            let offset = angularSpan(from: current.center, to: hue)
            guard offset <= span else { continue }
            let t = span > 0 ? offset / span : 0
            // تنعيم smoothstep حتى لا تظهر حدود حادة بين القنوات.
            let nextWeight = t * t * (3 - 2 * t)
            let currentWeight = 1 - nextWeight
            hueShift += currentWeight * clamped(current.adjustment.hue)
                + nextWeight * clamped(next.adjustment.hue)
            saturationShift += currentWeight
                * clamped(current.adjustment.saturation)
                + nextWeight * clamped(next.adjustment.saturation)
            luminanceShift += currentWeight
                * clamped(current.adjustment.luminance)
                + nextWeight * clamped(next.adjustment.luminance)
            break
        }

        // ألوان شبه رمادية: يُخفَّف الأثر تدريجيًا حتى لا تتضخّم
        // صبغة خفيفة أو يقفز الـ hue غير المستقر.
        let chromaWeight = smoothstep(0, 0.12, saturation)

        // Hue: ‏±100 تعني إزاحة ±30 درجة كحد أقصى.
        hue = wrappedHue(hue + hueShift / 100 * 30 * chromaWeight)

        // Saturation: ‏-100 يصفّر التشبع، و+100 يضاعفه (مضغوطًا عند 1).
        let saturationFactor = 1 + saturationShift / 100 * chromaWeight
        saturation = clamp01(saturation * max(0, saturationFactor))

        // Luminance: تحريك نحو الأبيض/الأسود بنسبة من المسافة
        // المتبقية، فلا ينقصّ اللون فجأة عند الطرفين.
        let luminanceAmount = luminanceShift / 100 * chromaWeight
        if luminanceAmount > 0 {
            lightness += (1 - lightness) * luminanceAmount * 0.5
        } else {
            lightness += lightness * luminanceAmount * 0.5
        }
        lightness = clamp01(lightness)

        return hslToRGB(hue: hue, saturation: saturation,
                        lightness: lightness)
    }

    // MARK: - التدرّج اللوني

    private static func applyingGrading(red: Double, green: Double,
                                        blue: Double,
                                        grading: ColorGrading)
        -> (Double, Double, Double) {
        // إضاءة Rec. 709 لتحديد منطقة اللون.
        let luminance = 0.2126 * red + 0.7152 * green + 0.0722 * blue
        // balance موجب يوسّع منطقة الإضاءات نحو الوسط، وسالب
        // يوسّع منطقة الظلال.
        let balance = clamped(grading.balance) / 100
        let t = clamp01(luminance + balance * 0.2)

        // أوزان برنشتاين: مجموعها 1، والوسط ذروته عند المنتصف.
        let shadowWeight = (1 - t) * (1 - t)
        let midtoneWeight = 2 * t * (1 - t)
        let highlightWeight = t * t

        var r = red
        var g = green
        var b = blue
        for (wheel, weight) in [(grading.shadows, shadowWeight),
                                (grading.midtones, midtoneWeight),
                                (grading.highlights, highlightWeight)] {
            let strength = min(100, max(0, finite(wheel.strength))) / 100
            guard strength > 0, weight > 0 else { continue }
            // صبغة العجلة: لون نقي عند إضاءة متوسطة، يُضاف مركّزه
            // حول الرمادي حتى تكون الصبغة انحرافًا لونيًا لا رفعًا
            // عامًا للإضاءة. ‏0.35 سقف أثر القوة الكاملة.
            let tint = hslToRGB(hue: wrappedHue(finite(wheel.hue)),
                                saturation: 1, lightness: 0.5)
            let amount = strength * weight * 0.35
            r += (tint.0 - 0.5) * amount
            g += (tint.1 - 0.5) * amount
            b += (tint.2 - 0.5) * amount
        }
        return (clamp01(r), clamp01(g), clamp01(b))
    }

    // MARK: - تحويلات HSL

    /// RGB (0...1) إلى HSL: ‏hue بالدرجات 0..<360، والباقي 0...1.
    private static func rgbToHSL(red: Double, green: Double, blue: Double)
        -> (hue: Double, saturation: Double, lightness: Double) {
        let maxValue = max(red, green, blue)
        let minValue = min(red, green, blue)
        let lightness = (maxValue + minValue) / 2
        let delta = maxValue - minValue
        guard delta > 0 else { return (0, 0, lightness) }

        let saturation: Double
        if lightness > 0.5 {
            saturation = delta / (2 - maxValue - minValue)
        } else {
            saturation = delta / (maxValue + minValue)
        }

        var hue: Double
        if maxValue == red {
            hue = (green - blue) / delta
            if green < blue { hue += 6 }
        } else if maxValue == green {
            hue = (blue - red) / delta + 2
        } else {
            hue = (red - green) / delta + 4
        }
        hue *= 60
        return (wrappedHue(hue), clamp01(saturation), clamp01(lightness))
    }

    /// HSL إلى RGB (كل مكوّن 0...1).
    private static func hslToRGB(hue: Double, saturation: Double,
                                 lightness: Double)
        -> (Double, Double, Double) {
        let h = wrappedHue(hue)
        let s = clamp01(saturation)
        let l = clamp01(lightness)
        guard s > 0 else { return (l, l, l) }

        let chroma = (1 - abs(2 * l - 1)) * s
        let x = chroma * (1 - abs((h / 60).truncatingRemainder(dividingBy: 2) - 1))
        let m = l - chroma / 2

        let components: (Double, Double, Double)
        switch h {
        case ..<60: components = (chroma, x, 0)
        case ..<120: components = (x, chroma, 0)
        case ..<180: components = (0, chroma, x)
        case ..<240: components = (0, x, chroma)
        case ..<300: components = (x, 0, chroma)
        default: components = (chroma, 0, x)
        }
        return (clamp01(components.0 + m),
                clamp01(components.1 + m),
                clamp01(components.2 + m))
    }

    // MARK: - بناء المكعب والتخزين المؤقت

    /// مفتاح التخزين: كل القيم مكمّاة لخطوة 0.1 كأعداد صحيحة.
    private struct CacheKey: Hashable {
        var values: [Int]
    }

    private struct Quantized {
        var hsl: HSLAdjustments
        var grading: ColorGrading
        var key: CacheKey
    }

    /// مخزن مؤقت آمن للخيوط، بسقف صغير حتى لا تتراكم مكعبات
    /// أثناء سحب المنزلقات.
    private final class CubeCache: @unchecked Sendable {
        private let lock = NSLock()
        private var storage: [CacheKey: Data] = [:]
        private let capacity = 8

        func data(for key: CacheKey) -> Data? {
            lock.lock()
            defer { lock.unlock() }
            return storage[key]
        }

        func store(_ data: Data, for key: CacheKey) {
            lock.lock()
            defer { lock.unlock() }
            if storage.count >= capacity, storage[key] == nil {
                storage.removeAll()
            }
            storage[key] = data
        }
    }

    private static let cache = CubeCache()

    private static func cubeData(for quantized: Quantized) -> Data {
        if let cached = cache.data(for: quantized.key) {
            return cached
        }
        let data = buildCubeData(hsl: quantized.hsl,
                                 grading: quantized.grading)
        cache.store(data, for: quantized.key)
        return data
    }

    /// ترتيب المكعب كما يتوقعه CIColorCube: الأحمر أسرع محور،
    /// ثم الأخضر، والأزرق أبطؤها؛ RGBA بصيغة Float وألفا 1.
    private static func buildCubeData(hsl: HSLAdjustments,
                                      grading: ColorGrading) -> Data {
        let dimension = cubeDimension
        let divisor = Double(dimension - 1)
        var cube = [Float]()
        cube.reserveCapacity(dimension * dimension * dimension * 4)
        for blueIndex in 0..<dimension {
            let blue = Double(blueIndex) / divisor
            for greenIndex in 0..<dimension {
                let green = Double(greenIndex) / divisor
                for redIndex in 0..<dimension {
                    let red = Double(redIndex) / divisor
                    let result = transform(red: red, green: green,
                                           blue: blue,
                                           hsl: hsl, grading: grading)
                    cube.append(Float(result.red))
                    cube.append(Float(result.green))
                    cube.append(Float(result.blue))
                    cube.append(1)
                }
            }
        }
        return cube.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    /// تكمية كل القيم لخطوة 0.1 وبناء المفتاح منها، حتى يطابق
    /// المكعب المخزّن مفتاحه تمامًا ولا يُبنى لكل قيمة عشرية عابرة.
    private static func quantizedValues(hsl: HSLAdjustments,
                                        grading: ColorGrading) -> Quantized {
        var keyValues: [Int] = []
        keyValues.reserveCapacity(8 * 3 + 3 * 2 + 1)

        func quantize(_ value: Double, range: ClosedRange<Double>) -> Double {
            let clampedValue = min(range.upperBound,
                                   max(range.lowerBound, finite(value)))
            let steps = Int((clampedValue * 10).rounded())
            keyValues.append(steps)
            return Double(steps) / 10
        }

        func quantizeChannel(_ channel: HSLChannelAdjustment)
            -> HSLChannelAdjustment {
            var result = channel
            result.hue = quantize(channel.hue, range: -100...100)
            result.saturation = quantize(channel.saturation,
                                         range: -100...100)
            result.luminance = quantize(channel.luminance,
                                        range: -100...100)
            return result
        }

        func quantizeWheel(_ wheel: GradeWheel) -> GradeWheel {
            var result = wheel
            let strength = quantize(wheel.strength, range: 0...100)
            result.strength = strength
            if strength == 0 {
                // اتجاه عجلة بلا قوة لا أثر له؛ يُصفَّر حتى لا
                // تتعدد المكعبات بلا معنى.
                keyValues.append(0)
                result.hue = 0
            } else {
                var steps = Int((wrappedHue(finite(wheel.hue)) * 10).rounded())
                if steps >= 3600 { steps = 0 }
                keyValues.append(steps)
                result.hue = Double(steps) / 10
            }
            return result
        }

        var quantizedHSL = hsl
        quantizedHSL.red = quantizeChannel(hsl.red)
        quantizedHSL.orange = quantizeChannel(hsl.orange)
        quantizedHSL.yellow = quantizeChannel(hsl.yellow)
        quantizedHSL.green = quantizeChannel(hsl.green)
        quantizedHSL.aqua = quantizeChannel(hsl.aqua)
        quantizedHSL.blue = quantizeChannel(hsl.blue)
        quantizedHSL.purple = quantizeChannel(hsl.purple)
        quantizedHSL.magenta = quantizeChannel(hsl.magenta)

        var quantizedGrading = grading
        quantizedGrading.shadows = quantizeWheel(grading.shadows)
        quantizedGrading.midtones = quantizeWheel(grading.midtones)
        quantizedGrading.highlights = quantizeWheel(grading.highlights)
        quantizedGrading.balance = quantize(grading.balance,
                                            range: -100...100)

        return Quantized(hsl: quantizedHSL, grading: quantizedGrading,
                         key: CacheKey(values: keyValues))
    }

    // MARK: - أدوات عددية

    private static func finite(_ value: Double) -> Double {
        value.isFinite ? value : 0
    }

    /// ضغط قيمة منزلق إلى -100...100 مع حماية من NaN/اللانهاية.
    private static func clamped(_ value: Double) -> Double {
        min(100, max(-100, finite(value)))
    }

    private static func clamp01(_ value: Double) -> Double {
        min(1, max(0, finite(value)))
    }

    /// لفّ درجة hue إلى 0..<360.
    private static func wrappedHue(_ hue: Double) -> Double {
        var result = finite(hue).truncatingRemainder(dividingBy: 360)
        if result < 0 { result += 360 }
        return result
    }

    /// المسافة الزاوية باتجاه عقارب الساعة من درجة إلى أخرى (0..<360).
    private static func angularSpan(from start: Double, to end: Double)
        -> Double {
        wrappedHue(end - start)
    }

    private static func smoothstep(_ edge0: Double, _ edge1: Double,
                                   _ value: Double) -> Double {
        guard edge1 > edge0 else { return value >= edge1 ? 1 : 0 }
        let t = clamp01((value - edge0) / (edge1 - edge0))
        return t * t * (3 - 2 * t)
    }
}
