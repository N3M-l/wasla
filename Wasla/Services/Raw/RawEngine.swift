import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// مسار معالجة صورة واحدة — يُوسم في الواجهة والتصدير بصدق:
/// لا نقول «RAW» ونحن نعالج معاينة JPEG مدمجة.
enum RenderPath: Equatable, Sendable {
    /// فكّ RAW الأصلي كامل الدقة بـ CIRAWFilter
    case rawOriginal
    /// معاينة JPEG المدمجة داخل ملف RAW (النظام لا يفك هذا RAW،
    /// أو الأصل غير متاح) — جودتها حدّها المعاينة نفسها
    case embeddedPreview
    /// ملف JPEG/HEIF/TIFF الأصلي نفسه كامل الدقة
    case standardOriginal
    /// بيانات معاينة محفوظة فقط دون أصل
    case previewOnly

    var arabicLabel: String {
        switch self {
        case .rawOriginal: return "RAW أصلي كامل الدقة"
        case .embeddedPreview: return "معاينة JPEG مدمجة فقط"
        case .standardOriginal: return "الملف الأصلي كامل الدقة"
        case .previewOnly: return "معاينة محفوظة فقط"
        }
    }

    var isRaw: Bool { self == .rawOriginal }
}

/// قرار اختيار المسار — منطق نقي قابل للاختبار: الصيغة، توفر
/// الأصل، دعم النظام الفعلي لفك هذا RAW، وتوفر معاينة مدمجة.
enum RawPathDecision: Equatable, Sendable {
    case rawOriginal
    case embeddedPreviewOnly
    case standardOriginal
    case previewOnly
    case unsupported

    /// صيغ قياسية يفكها ImageIO مباشرة بلا محرك RAW.
    static let standardExtensions: Set<String> = [
        "JPG", "JPEG", "HEIC", "HEIF", "PNG", "TIFF", "TIF",
    ]

    static func decide(format: String, hasOriginal: Bool,
                       systemSupportsRaw: Bool,
                       hasPreview: Bool) -> RawPathDecision {
        let ext = format.uppercased()
        if RawFormat.isRaw(extension: ext) {
            if hasOriginal && systemSupportsRaw { return .rawOriginal }
            if hasPreview { return .embeddedPreviewOnly }
            return .unsupported
        }
        if standardExtensions.contains(ext) {
            if hasOriginal { return .standardOriginal }
            if hasPreview { return .previewOnly }
            return .unsupported
        }
        // صيغة مجهولة: معاينة مستخرجة قابلة للعرض تُستخدم موسومة،
        // وبلا معاينة رسالة صريحة بدل محاولة فك عمياء.
        return hasPreview ? .previewOnly : .unsupported
    }

    static func isKnownFormat(_ format: String) -> Bool {
        let ext = format.uppercased()
        return RawFormat.isRaw(extension: ext)
            || standardExtensions.contains(ext)
    }
}

/// دعم النظام الفعلي لصيغ RAW — يُتحقق برمجيًا من ImageIO نفسه
/// (قائمة الأنواع التي يعلن فكها) لا من قائمة ادعاءات ثابتة.
/// الدعم يختلف بإصدار iOS وبالموديل داخل الصيغة نفسها؛ الفحص
/// الحاسم لملف بعينه هو نجاح CIRAWFilter عليه (RawEngine.probe).
enum RawSupport {

    /// معرّفات الأنواع التي يعلن ImageIO على هذا الجهاز فكها.
    static func systemTypeIdentifiers() -> Set<String> {
        guard let identifiers = CGImageSourceCopyTypeIdentifiers()
            as? [String] else { return [] }
        return Set(identifiers)
    }

    /// مرشحات UTI معروفة لكل امتداد RAW — تُقاطع مع قائمة النظام
    /// الفعلية، فلا تُعد الصيغة مدعومة لمجرد وجودها هنا.
    private static let candidateIdentifiers: [String: [String]] = [
        "CR2": ["com.canon.cr2-raw-image"],
        "CR3": ["com.canon.cr3-raw-image"],
        "NEF": ["com.nikon.raw-image", "com.nikon.nef-raw-image"],
        "NRW": ["com.nikon.nrw-raw-image"],
        "ARW": ["com.sony.arw-raw-image"],
        "RAF": ["com.fujifilm.raf-raw-image"],
        "RW2": ["com.panasonic.rw2-raw-image"],
        "ORF": ["com.olympus.or-raw-image", "com.olympus.orf-raw-image"],
        "PEF": ["com.pentax.raw-image", "com.pentax.pef-raw-image"],
        "DNG": ["com.adobe.raw-image"],
    ]

    static func isSystemSupported(extension ext: String,
                                  systemIdentifiers: Set<String>? = nil) -> Bool {
        let upper = ext.uppercased()
        guard RawFormat.isRaw(extension: upper) else { return false }
        let identifiers = systemIdentifiers ?? systemTypeIdentifiers()
        if let type = UTType(filenameExtension: upper.lowercased()),
           identifiers.contains(type.identifier) {
            return true
        }
        let candidates = candidateIdentifiers[upper] ?? []
        return candidates.contains { identifiers.contains($0) }
    }
}

/// فضاء لون الإخراج: sRGB افتراضيًا للتوافق، وDisplay P3 لمن
/// يريده — يُضمّن ملف ICC في JPEG المصدّر عبر ImageIO.
enum OutputColorSpace: String, Codable, Sendable, CaseIterable {
    case sRGB
    case displayP3

    var arabicLabel: String {
        switch self {
        case .sRGB: return "sRGB"
        case .displayP3: return "Display P3"
        }
    }

    var cgColorSpace: CGColorSpace {
        switch self {
        case .sRGB:
            return CGColorSpace(name: CGColorSpace.sRGB)
                ?? CGColorSpaceCreateDeviceRGB()
        case .displayP3:
            return CGColorSpace(name: CGColorSpace.displayP3)
                ?? CGColorSpaceCreateDeviceRGB()
        }
    }
}

/// تحقق أبعاد ما بعد التصدير — منطق نقي + قراءة رأس الملف.
enum ExportVerification {

    /// تطابق الأبعاد مع السماح بتبديل العرض/الارتفاع (اتجاه
    /// عمودي EXIF يجعل الأصل المخزن أفقيًا والمعروض عموديًا).
    static func dimensionsMatch(expected: CGSize, actual: CGSize) -> Bool {
        guard expected.width > 0, expected.height > 0,
              actual.width > 0, actual.height > 0 else { return false }
        let direct = Int(expected.width.rounded()) == Int(actual.width.rounded())
            && Int(expected.height.rounded()) == Int(actual.height.rounded())
        let swapped = Int(expected.width.rounded()) == Int(actual.height.rounded())
            && Int(expected.height.rounded()) == Int(actual.width.rounded())
        return direct || swapped
    }

    /// أبعاد ملف صورة من رأسه عبر ImageIO دون فك البكسلات.
    static func dimensions(ofFileAt url: URL) -> CGSize? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              CGImageSourceGetCount(source) > 0,
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil)
                as? [String: Any],
              let width = (props[kCGImagePropertyPixelWidth as String]
                as? NSNumber)?.doubleValue,
              let height = (props[kCGImagePropertyPixelHeight as String]
                as? NSNumber)?.doubleValue,
              width > 0, height > 0
        else { return nil }
        return CGSize(width: width, height: height)
    }
}

/// محرك RAW الأصلي (المرحلة 05): فكّ الملف الخام نفسه كامل
/// الدقة بـ CIRAWFilter (Core Image/Metal على GPU)، لا المعاينة
/// المدمجة. المعاينة المدمجة تبقى للعرض السريع في الشبكة
/// والمحرر وموسومة كذلك؛ التصدير والمعاينة 100% من الأصل.
///
/// قيم نويز/حدة مرحلة RAW: إن عرّض النظام مفاتيحها في خصائص
/// المرشح (RAW 8 فأحدث) تُضبط منها مباشرة أثناء فك الترميز
/// وتُتخطى طبقة Core Image المقابلة حتى لا تتضاعف المعالجة؛
/// وإن غابت تولّت NoiseEngine وحدة Core Image العمل بعد الفك.
/// الفحص بالمفاتيح الفعلية لا بافتراض إصدار.
enum RawEngine {

    struct Probe: Equatable, Sendable {
        var nativeSize: CGSize
        var exposesRawStageNoise: Bool
    }

    struct Rendered {
        var cgImage: CGImage
        var nativeSize: CGSize
        var usedRawStageNoise: Bool
    }

    /// فحص ملف بعينه: هل يفكه النظام فعلًا وما أبعاده الأصلية؟
    /// يعمل في الخلفية — إنشاء المرشح يقرأ رأس الملف وبياناته.
    static func probe(url: URL) -> Probe? {
        guard let filter = CIRAWFilter(imageURL: url),
              filter.outputImage != nil,
              filter.nativeSize.width > 0, filter.nativeSize.height > 0
        else { return nil }
        return Probe(nativeSize: filter.nativeSize,
                     exposesRawStageNoise: rawStageKeys(in: filter) != nil)
    }

    private struct RawStageKeys {
        var luminanceNoise: String
        var colorNoise: String
        var detail: String?
        var sharpness: String?
    }

    /// مفاتيح مرحلة RAW كما يعرضها المرشح فعليًا في attributes،
    /// بمطابقة لاحقة الاسم حتى لا نرتبط بصياغة مفتاح واحدة.
    private static func rawStageKeys(in filter: CIRAWFilter) -> RawStageKeys? {
        let keys = Array(filter.attributes.keys)
        func find(_ suffix: String) -> String? {
            keys.first { $0.lowercased().hasSuffix(suffix.lowercased()) }
        }
        guard let luminance = find("luminanceNoiseReductionAmount"),
              let color = find("colorNoiseReductionAmount")
        else { return nil }
        return RawStageKeys(luminanceNoise: luminance,
                            colorNoise: color,
                            detail: find("detailAmount"),
                            sharpness: find("sharpnessAmount"))
    }

    /// نتيجة فك RAW وتطبيق الوصفة قبل أي إخراج بكسلات —
    /// مسار واحد للمعاينة والتصدير وTIFF حتى لا تتباعد الوصفة.
    private struct EditedImage {
        var image: CIImage
        var nativeSize: CGSize
        var usedRawStageNoise: Bool
    }

    /// رسم RAW الأصلي: كامل الدقة افتراضيًا، أو مصغرًا بحد أقصى
    /// للبعد الأطول (معاينة مولدة)، أو قصّة مركزية بأبعاد بكسل
    /// (معاينة 100% لفحص النويز). التحرير غير مدمر: الأصل لا يُمس.
    /// الإخراج RGBA8 افتراضيًا لJPEG؛ .RGBAh لمسار 16-bit.
    /// الرسم كامل الدقة بسياق التصدير (RGBAh خطي، بلا كاش
    /// وسيطات)، والمصغّر بسياق المعاينة — فضاء العمل واحد.
    static func render(url: URL, edit: EditSettings,
                       colorSpace: OutputColorSpace = .sRGB,
                       maxDimension: CGFloat? = nil,
                       centerCropSize: CGSize? = nil,
                       outputFormat: CIFormat = .RGBA8) throws -> Rendered {
        // نويز AI محلي بعد فك RAW والوصفة: تُصفَّر قيم
        // التقليدي ومرحلة RAW حتى لا تتضاعف المعالجة، وفشل
        // النموذج يعيد الرسم كاملًا بالتقليدي كما كان.
        if AIDenoiseEngine.isActive(edit), outputFormat == .RGBA8 {
            let cleanEdit = AIDenoiseEngine
                .editWithoutTraditionalNoise(edit)
            let edited = try editedImage(
                url: url, edit: cleanEdit,
                maxDimension: maxDimension,
                centerCropSize: centerCropSize)
            let context = maxDimension == nil && centerCropSize == nil
                ? ImageEditor.exportContext : ImageEditor.previewContext
            if let cgImage = context.createCGImage(
                edited.image, from: edited.image.extent,
                format: .RGBA8, colorSpace: colorSpace.cgColorSpace),
               let denoised = AIDenoiseEngine.denoise(
                   cgImage, strength: edit.aiNoiseStrength) {
                return Rendered(cgImage: denoised,
                                nativeSize: edited.nativeSize,
                                usedRawStageNoise: false)
            }
        }
        let edited = try editedImage(url: url, edit: edit,
                                     maxDimension: maxDimension,
                                     centerCropSize: centerCropSize)
        let context = maxDimension == nil && centerCropSize == nil
            ? ImageEditor.exportContext : ImageEditor.previewContext
        guard let cgImage = context.createCGImage(
            edited.image, from: edited.image.extent,
            format: outputFormat, colorSpace: colorSpace.cgColorSpace)
        else {
            throw WaslaError.renderFailed(name: url.lastPathComponent)
        }
        return Rendered(cgImage: cgImage, nativeSize: edited.nativeSize,
                        usedRawStageNoise: edited.usedRawStageNoise)
    }

    struct RenderedTIFF16 {
        var data: Data
        var nativeSize: CGSize
        var usedRawStageNoise: Bool
    }

    /// تصدير TIFF 16-bit من RAW الأصلي كامل الدقة: فك
    /// CIRAWFilter نفسه ووصفة apply نفسها، وإخراج موثّق
    /// العمق عبر ImageEditor.encodeTIFF16. لا ادعاء لصيغة
    /// لا يفكها النظام على هذا الملف — الخطأ نفسه يُرمى.
    static func renderTIFF16(url: URL, edit: EditSettings,
                             colorSpace: OutputColorSpace = .sRGB)
        throws -> RenderedTIFF16 {
        // مع نويز AI: النموذج يعمل sRGB ‏8-bit، فيُرمَّز
        // TIFF بعمق 16-bit موثّق من ناتجه؛ بدونه مسار RAW
        // الأصلي 16-bit كامل. فشل النموذج يرجع للأصلي.
        if AIDenoiseEngine.isActive(edit),
           AIDenoiseEngine.isAvailable,
           let rendered = try? render(url: url, edit: edit,
                                      colorSpace: colorSpace),
           let data = ImageEditor.encodeTIFF16(
               CIImage(cgImage: rendered.cgImage),
               colorSpace: colorSpace) {
            return RenderedTIFF16(data: data,
                                  nativeSize: rendered.nativeSize,
                                  usedRawStageNoise: false)
        }
        let edited = try editedImage(url: url, edit: edit,
                                     maxDimension: nil,
                                     centerCropSize: nil)
        guard let data = ImageEditor.encodeTIFF16(
            edited.image, colorSpace: colorSpace)
        else {
            throw WaslaError.renderFailed(name: url.lastPathComponent)
        }
        return RenderedTIFF16(
            data: data, nativeSize: edited.nativeSize,
            usedRawStageNoise: edited.usedRawStageNoise)
    }

    /// فك RAW الأصلي وتطبيق الوصفة — قلب المسار المشترك.
    /// وضع المسودة للمعاينة المصغرة فقط؛ الكامل بلا مسودة.
    private static func editedImage(
        url: URL, edit: EditSettings,
        maxDimension: CGFloat?,
        centerCropSize: CGSize?) throws -> EditedImage {
        guard let filter = CIRAWFilter(imageURL: url),
              filter.nativeSize.width > 0, filter.nativeSize.height > 0
        else {
            throw WaslaError.unsupportedRaw(
                name: url.lastPathComponent,
                format: url.pathExtension.uppercased())
        }
        let native = filter.nativeSize
        if let maxDimension, maxDimension > 0 {
            let longest = max(native.width, native.height)
            filter.scaleFactor = Float(min(1, maxDimension / longest))
        } else {
            filter.scaleFactor = 1
        }
        // وضع مسودة للمعاينة المصغرة السريعة فقط إن عرّضه النظام؛
        // التصدير الكامل والقصّة 100% بلا مسودة أبدًا.
        if maxDimension != nil,
           filter.attributes.keys.contains(where: {
               $0.lowercased().hasSuffix("draftmodeenabled")
           }),
           let key = filter.attributes.keys.first(where: {
               $0.lowercased().hasSuffix("draftmodeenabled")
           }) {
            filter.setValue(true, forKey: key)
        }

        // تصحيح بصري مرحلة 06: يُضبط فقط إن عرض النظام مفاتيحه
        // فعليًا في attributes، وإلا يبقى بلا أثر ويُذكر في الواجهة
        let attributeKeys = Array(filter.attributes.keys)
        func opticsKey(_ fragments: [String]) -> String? {
            attributeKeys.first { key in
                let lower = key.lowercased()
                return fragments.allSatisfy { lower.contains($0) }
            }
        }
        if let key = opticsKey(["lens", "correction"]) {
            filter.setValue(edit.lensCorrection, forKey: key)
        }
        if let key = opticsKey(["chromatic", "aberration"]) {
            // قد يكون المفتاح مفتاح تشغيل أو مقدارًا؛ نمرر مقدارًا
            // إن احتوى الاسم amount وإلا قيمة منطقية
            if key.lowercased().contains("amount") {
                filter.setValue(edit.chromaticAberration / 100, forKey: key)
            } else {
                filter.setValue(edit.chromaticAberration > 0, forKey: key)
            }
        }

        var usedRawStageNoise = false
        if let keys = rawStageKeys(in: filter) {
            // قيم مرحلة RAW مضبوطة 0...1 في واجهة Apple؛ نحوّل
            // منزلقاتنا 0...100 إليها بتحفظ يحفظ التفاصيل.
            filter.setValue(edit.noiseReduction / 100 * 0.9,
                            forKey: keys.luminanceNoise)
            filter.setValue(edit.colorNoiseReduction / 100 * 0.9,
                            forKey: keys.colorNoise)
            if let detailKey = keys.detail {
                filter.setValue(edit.noiseDetail / 100, forKey: detailKey)
            }
            if let sharpnessKey = keys.sharpness {
                filter.setValue(edit.sharpness / 100 * 0.8,
                                forKey: sharpnessKey)
            }
            usedRawStageNoise = true
        }

        guard let decoded = filter.outputImage else {
            throw WaslaError.unsupportedRaw(
                name: url.lastPathComponent,
                format: url.pathExtension.uppercased())
        }
        var image = ImageEditor.apply(
            edit, to: decoded,
            options: ImageEditor.ApplyOptions(
                includeNoise: !usedRawStageNoise,
                includeSharpness: !usedRawStageNoise))

        if let centerCropSize {
            let extent = image.extent
            let width = min(centerCropSize.width, extent.width)
            let height = min(centerCropSize.height, extent.height)
            let crop = CGRect(x: extent.midX - width / 2,
                              y: extent.midY - height / 2,
                              width: width, height: height)
            image = image.cropped(to: crop)
        }

        return EditedImage(image: image, nativeSize: native,
                           usedRawStageNoise: usedRawStageNoise)
    }

    /// معاينة JPEG مولدة من RAW نفسه حين لا معاينة مدمجة قابلة
    /// للاستخراج — مصغرة للعرض فقط وموسومة في الواجهة كمعاينة.
    static func generatedPreview(url: URL,
                                 maxDimension: CGFloat = 2048) -> (data: Data, size: CGSize)? {
        guard let rendered = try? render(url: url, edit: EditSettings(),
                                         maxDimension: maxDimension)
        else { return nil }
        let size = CGSize(width: rendered.cgImage.width,
                          height: rendered.cgImage.height)
        guard let data = ExportService.encodeJPEG(
            rendered.cgImage, quality: 0.9, colorSpace: .sRGB,
            properties: nil)
        else { return nil }
        return (data, size)
    }
}
