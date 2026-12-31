import CoreGraphics
import CoreML
import Foundation
import Darwin

/// إزالة نويز بالذكاء الاصطناعي على الجهاز بالكامل:
/// NAFNet-SIDD-width32 (ECCV 2022) بأوزان Megvii الرسمية،
/// ترخيص MIT (النص الكامل في `NAFNet-LICENSE.txt` داخل
/// التطبيق)، محوّلة Core ML fp16 ومدمجة في حزمة التطبيق —
/// لا شبكة ولا تنزيل لاحق ولا خدمة خارجية بأي شكل.
///
/// حدود صادقة:
/// - النموذج متدرب على صور جوالات معالجة (SIDD، مجال sRGB
///   بعد فك الترميز)، فيعمل هنا على الصورة المرسومة sRGB
///   لا على بيانات RAW الخطية؛ جودته على ISO كاميرات
///   احترافية تُحكم بتجربة المصور وقبل/بعد ومعاينة 100%.
/// - المعالجة بالبلاطات مع سياق حول كل بلاطة، وتأخذ ثواني
///   للصورة الكاملة — لا تُشغَّل أثناء سحب المنزلقات.
/// - أي فشل (نموذج مفقود/خطأ استدلال) يرجع nil فيتراجع
///   المستدعي للنويز التقليدي Core Image دون كسر التصدير.
enum AIDenoiseEngine {

    /// اسم النموذج المدمج في حزمة التطبيق.
    static let modelName = "NAFNetDenoise"
    /// مقاس إدخال النموذج الثابت (بلاطة + سياق حولها).
    static let tileInput = 640
    /// قلب البلاطة الذي يُكتب في الناتج؛ الباقي سياق يمنع
    /// حدود الحواف مع مزج 32 بكسل بين الجيران.
    static let tileCore = 512
    static var tileContext: Int { (tileInput - tileCore) / 2 }

    // MARK: - منطق نقي قابل للاختبار

    // Keep the last core aligned to the same 32px network grid, even at edges.
    static let feather = 16
    static func tileOrigins(length: Int, core: Int = tileCore) -> [Int] {
        guard length > 0, core > 0 else { return [] }
        return Array(stride(from: 0, to: length, by: core))
    }

    static func seamWeight(_ offset: Int) -> Double {
        let u = max(0, min(1, (Double(offset) + 0.5) / Double(2 * feather)))
        return u * u * (3 - 2 * u)
    }

    static func mix(_ previous: UInt8, _ next: UInt8, offset: Int) -> UInt8 {
        let a = seamWeight(offset)
        return UInt8(clamping: Int((Double(previous) * (1 - a) + Double(next) * a).rounded()))
    }

    /// مزج نتيجة النموذج مع الأصل بقوة 0...100:
    /// 0 = الأصل كما هو، 100 = نتيجة النموذج كاملة.
    static func blended(original: UInt8, denoised: Double,
                        strength: Double) -> UInt8 {
        let alpha = min(100, max(0, strength)) / 100
        let value = Double(original) * (1 - alpha)
            + min(255, max(0, denoised)) * alpha
        return UInt8(min(255, max(0, value.rounded())))
    }

    /// قوة مقترحة من اقتراح النويز التلقائي (ISO/تحليل):
    /// إضاءة الاقتراح نفسها بسقف يحفظ التفاصيل.
    static func suggestedStrength(
        from suggestion: NoiseCurve.Suggestion) -> Double {
        min(85, max(25, suggestion.luminance + 20))
    }

    /// هل الوصفة تطلب نويز AI فعليًا؟
    static func isActive(_ edit: EditSettings) -> Bool {
        edit.aiNoiseEnabled && edit.aiNoiseStrength > 0
    }

    /// وصفة الرسم عند تفعيل AI: تُصفَّر قيم النويز التقليدي
    /// حتى لا تتضاعف المعالجة، وتبقى محفوظة في الوصفة
    /// الأصلية للتراجع الفوري عند فشل النموذج.
    static func editWithoutTraditionalNoise(
        _ edit: EditSettings) -> EditSettings {
        var result = edit
        result.noiseReduction = 0
        result.colorNoiseReduction = 0
        return result
    }

    // MARK: - تحميل النموذج المدمج

    private static let lock = NSLock()
    private static var cachedModel: MLModel?
    private static var loadFailed = false

    /// النموذج المدمج متاح للاستدلال؟ (للواجهة والاختبارات)
    static var isAvailable: Bool { model() != nil }

    private static func model() -> MLModel? {
        lock.lock()
        defer { lock.unlock() }
        if let cachedModel { return cachedModel }
        if loadFailed { return nil }
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .all
        var loaded: MLModel?
        if let url = Bundle.main.url(
            forResource: modelName, withExtension: "mlmodelc") {
            loaded = try? MLModel(contentsOf: url,
                                  configuration: configuration)
        }
        if loaded == nil,
           let package = Bundle.main.url(
               forResource: modelName, withExtension: "mlpackage"),
           let compiled = try? MLModel.compileModel(at: package) {
            loaded = try? MLModel(contentsOf: compiled,
                                  configuration: configuration)
        }
        if let loaded {
            cachedModel = loaded
        } else {
            loadFailed = true
        }
        return loaded
    }

    // MARK: - الاستدلال بالبلاطات

    /// إزالة نويز AI لصورة مرسومة كاملة: بلاطات قلب 512
    /// بسياق 64 حولها، ومزج بالقوة المطلوبة مع الأصل.
    /// nil عند أي فشل — المستدعي يتراجع للتقليدي.
    /// يعمل خارج الخيط الرئيسي عند الاستدعاء (ثوانٍ للصورة).
    static func denoise(_ image: CGImage, strength: Double) -> CGImage? {
        guard strength > 0, let model = model() else { return nil }
        let width = image.width
        let height = image.height
        guard width > 0, height > 0 else { return nil }
        guard var pixels = rgbaPixels(image) else { return nil }
        let original = pixels
        let alpha = min(100, max(0, strength)) / 100

        #if DEBUG
        let start = ProcessInfo.processInfo.systemUptime
        let thermal = ProcessInfo.processInfo.thermalState.rawValue
        var peak = 0
        #endif
        for originY in tileOrigins(length: height) {
            let top = max(0, originY - feather)
            let bottom = min(height, originY + tileCore + feather)
            let stop = originY == 0 ? top : min(bottom, originY + feather)
            // Save only the overlap band, never a full floating-point accumulator.
            let prior = Array(pixels[(top * width * 4)..<(stop * width * 4)])
            for originX in tileOrigins(length: width) {
                guard !Task.isCancelled else { return nil }
                let result = autoreleasepool {
                    predictTile(model: model, pixels: original, width: width, height: height,
                                originX: originX, originY: originY)
                }
                guard let tile = result else { return nil }
                let left = max(0, originX - feather)
                let right = min(width, originX + tileCore + feather)
                for y in top..<bottom {
                    let inputRow = (tileContext + y - originY) * tileInput
                    for x in left..<right {
                        let source = (inputRow + tileContext + x - originX) * 3
                        let destination = (y * width + x) * 4
                        for channel in 0..<3 {
                            let index = destination + channel
                            let value = blended(original: original[index],
                                denoised: Double(tile[source + channel]) * 255,
                                strength: alpha * 100)
                            pixels[index] = originX > 0 && x < originX + feather
                                ? mix(pixels[index], value, offset: x - left) : value
                        }
                    }
                }
                #if DEBUG
                var usage = rusage()
                if getrusage(RUSAGE_SELF, &usage) == 0 { peak = max(peak, Int(usage.ru_maxrss)) }
                #endif
            }
            for y in top..<stop {
                for i in 0..<(width * 4) {
                    let k = y * width * 4 + i
                    pixels[k] = mix(prior[(y - top) * width * 4 + i], pixels[k], offset: y - top)
                }
            }
        }
        #if DEBUG
        print("NAF_QA \(width)x\(height) seconds=\(ProcessInfo.processInfo.systemUptime - start) process_peak_rss=\(peak) thermal=\(thermal)->\(ProcessInfo.processInfo.thermalState.rawValue)")
        #endif
        return makeImage(pixels: pixels, width: width, height: height)
    }

    /// بلاطة واحدة: إدخال 640×640 RGB ‏0...1 بملء الحواف
    /// بتكرار أقرب بكسل خارج الصورة، وإخراج بنفس المقاس.
    private static func predictTile(
        model: MLModel, pixels: [UInt8], width: Int, height: Int,
        originX: Int, originY: Int) -> [Float]? {
        let size = tileInput
        guard let input = try? MLMultiArray(
            shape: [1, 3, NSNumber(value: size), NSNumber(value: size)],
            dataType: .float32) else { return nil }
        let pointer = input.dataPointer.bindMemory(
            to: Float.self, capacity: 3 * size * size)
        for y in 0..<size {
            let sourceY = min(height - 1,
                              max(0, originY - tileContext + y))
            for x in 0..<size {
                let sourceX = min(width - 1,
                                  max(0, originX - tileContext + x))
                let index = (sourceY * width + sourceX) * 4
                let position = y * size + x
                pointer[position] = Float(pixels[index]) / 255
                pointer[size * size + position] =
                    Float(pixels[index + 1]) / 255
                pointer[2 * size * size + position] =
                    Float(pixels[index + 2]) / 255
            }
        }
        guard let provider = try? MLDictionaryFeatureProvider(
            dictionary: ["input": MLFeatureValue(multiArray: input)]),
              let output = try? model.prediction(from: provider),
              let array = output.featureValue(for: "output")?
                  .multiArrayValue,
              array.count == 3 * size * size
        else { return nil }
        // إخراج NCHW إلى RGB متداخل لسهولة الكتابة؛ إن لم
        // تكن الخطوات متصلة نقرأ بالفهارس بدل افتراض التخطيط
        var tile = [Float](repeating: 0, count: size * size * 3)
        let contiguous = array.strides.map(\.intValue)
            == [3 * size * size, size * size, size, 1]
            && array.dataType == .float32
        if contiguous {
            let outPointer = array.dataPointer.bindMemory(
                to: Float.self, capacity: 3 * size * size)
            for position in 0..<(size * size) {
                tile[position * 3] = outPointer[position]
                tile[position * 3 + 1] =
                    outPointer[size * size + position]
                tile[position * 3 + 2] =
                    outPointer[2 * size * size + position]
            }
        } else {
            for y in 0..<size {
                for x in 0..<size {
                    for channel in 0..<3 {
                        tile[(y * size + x) * 3 + channel] =
                            array[[0, NSNumber(value: channel),
                                   NSNumber(value: y),
                                   NSNumber(value: x)]].floatValue
                    }
                }
            }
        }
        // حماية من مخرجات فاسدة (NaN/انفجار fp16): فشل صريح
        // يتراجع للتقليدي بدل تسليم صورة مشوهة بصمت
        for value in tile where !value.isFinite || value < -0.5
            || value > 1.5 {
            return nil
        }
        return tile
    }

    // MARK: - بكسلات

    private static func rgbaPixels(_ image: CGImage) -> [UInt8]? {
        let width = image.width
        let height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(
            data: &pixels, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.interpolationQuality = .none
        context.draw(image, in: CGRect(x: 0, y: 0,
                                       width: width, height: height))
        return pixels
    }

    private static func makeImage(pixels: [UInt8], width: Int,
                                  height: Int) -> CGImage? {
        var pixels = pixels
        guard let context = CGContext(
            data: &pixels, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        return context.makeImage()
    }
}
