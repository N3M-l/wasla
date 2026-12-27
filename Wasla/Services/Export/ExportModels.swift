import Foundation
import CoreGraphics

/// نماذج التصدير المحلي (المرحلة 08). لا سحابة إطلاقًا بقرار
/// المستخدم (2026-12-27): ألبوم صور أو ملفات أو مشاركة iOS،
/// وهو يرفع بنفسه. كل منطق هنا نقي قابل للاختبار دون جهاز:
/// نسب القص، أبعاد الإخراج، إعادة التسمية، وتطهير الأسماء.

/// صيغة ملف الإخراج. «الأصل» نسخ بلا إعادة ضغط ولا تعديل؛
/// بقية الصيغ تُرمّز عبر ImageIO ويدعمها النظام فعليًا أو
/// يفشل التصدير بخطأ صريح — لا ادعاء دعم غير موجود.
enum ExportFormat: String, Codable, Sendable, CaseIterable {
    case original = "الأصل دون إعادة ضغط"
    case jpeg = "JPEG"
    case heif = "HEIF"
    case tiff = "TIFF"

    var fileExtension: String? {
        switch self {
        case .original: return nil
        case .jpeg: return "jpg"
        case .heif: return "heic"
        case .tiff: return "tiff"
        }
    }

    /// هل تقبل جودة ضغط؟ TIFF والأصل بلا جودة قابلة للضبط.
    var usesQuality: Bool { self == .jpeg || self == .heif }
}

/// نسبة إخراج جاهزة للتسليم الرياضي السريع. القص مركزي فوق
/// وصفة الصورة الحالية، والأصل لا يُمس.
enum ExportAspect: String, Codable, Sendable, CaseIterable {
    case original = "أصلي"
    case instagram45 = "Instagram 4:5"
    case square11 = "مربع 1:1"
    case story916 = "Story / Snapchat 9:16"
    case x169 = "X 16:9"

    /// العرض ÷ الارتفاع، nil للأصلي.
    var ratio: Double? {
        switch self {
        case .original: return nil
        case .instagram45: return 4.0 / 5.0
        case .square11: return 1
        case .story916: return 9.0 / 16.0
        case .x169: return 16.0 / 9.0
        }
    }
}

/// وجهة التسليم المحلية.
enum ExportDestination: String, Codable, Sendable, CaseIterable {
    case share = "مشاركة"
    case files = "الملفات"
    case photos = "ألبوم الصور"

    var icon: String {
        switch self {
        case .share: return "square.and.arrow.up"
        case .files: return "folder"
        case .photos: return "photo.on.rectangle"
        }
    }
}

/// موضع العلامة المائية على الصورة المصدّرة.
enum WatermarkPosition: String, Codable, Sendable, CaseIterable {
    case bottomTrailing = "أسفل الطرف"
    case bottomLeading = "أسفل البداية"
    case bottomCenter = "أسفل الوسط"
    case center = "الوسط"
}

/// علامة مائية/شعار نادٍ: نص و/أو صورة شعار يختارها المستخدم،
/// بحجم نسبي من عرض الصورة وشفافية. الشعار يُحفظ مع القالب
/// كبيانات صورة مصغرة الحجم بحد أقصى يفرضه المخزن.
struct WatermarkSettings: Equatable, Codable, Sendable {
    var enabled = false
    var text = ""
    var logoData: Data?
    var position: WatermarkPosition = .bottomTrailing
    /// عرض العلامة كنسبة من عرض الصورة (4...40٪).
    var sizePercent: Double = 16
    /// شفافية 10...100٪.
    var opacityPercent: Double = 85

    var hasContent: Bool {
        !text.trimmingCharacters(in: .whitespaces).isEmpty
            || logoData != nil
    }
    var isActive: Bool { enabled && hasContent }

    var clampedSizePercent: Double { min(40, max(4, sizePercent)) }
    var clampedOpacity: Double { min(1, max(0.1, opacityPercent / 100)) }
}

/// مصدر وصفة «تعديل وتصدير»: تعديلات الصورة الحالية كما هي،
/// أو بريست يطبق دفعة واحدة، أو أوتو لكل صورة على حدة.
enum ExportEditSource: Equatable, Codable, Sendable {
    case current
    case preset(name: String, edit: EditSettings)
    case auto

    var arabicLabel: String {
        switch self {
        case .current: return "تعديلاتي الحالية"
        case .preset(let name, _): return "بريست «\(name)»"
        case .auto: return "أوتو لكل صورة"
        }
    }
}

/// قالب تصدير محفوظ قابل للتحرير والحذف: كل إعدادات التسليم
/// في مكان واحد حتى يصير التسليم ضغطة واحدة أثناء المباراة.
struct ExportTemplate: Identifiable, Equatable, Codable, Sendable {
    var id = UUID()
    var name: String
    var format: ExportFormat = .jpeg
    /// جودة 40...100 (JPEG/HEIF فقط).
    var qualityPercent: Double = 92
    /// حد أقصى للبعد الأطول بالبكسل، 0 = كامل الدقة.
    var maxLongEdge: Int = 0
    var aspect: ExportAspect = .original
    /// EXIF الالتقاط اختياري؛ GPS لا يُصدّر أبدًا في أي حال.
    var includeEXIF = true
    var watermark = WatermarkSettings()
    /// نمط إعادة تسمية: {name} {seq} {session} {date} {iso}
    var renamePattern = "{name}-edited"
    var destination: ExportDestination = .share
    var createdAt = Date()

    var clampedQuality: Double { min(1, max(0.4, qualityPercent / 100)) }

    /// قوالب جاهزة أول مرة — إعدادات حقيقية قابلة للتحرير والحذف،
    /// ليست بيانات وهمية: تظهر فقط حين لا قوالب محفوظة.
    static let builtIn: [ExportTemplate] = [
        ExportTemplate(name: "تسليم سريع كامل",
                       format: .jpeg, qualityPercent: 92),
        ExportTemplate(name: "Instagram 4:5",
                       format: .jpeg, qualityPercent: 90,
                       maxLongEdge: 2160, aspect: .instagram45),
        ExportTemplate(name: "Story 9:16",
                       format: .jpeg, qualityPercent: 90,
                       maxLongEdge: 1920, aspect: .story916),
        ExportTemplate(name: "الأصل كما هو",
                       format: .original, renamePattern: "{name}"),
    ]
}

/// منطق إخراج نقي: قص النسبة، أبعاد نهائية، أسماء آمنة.
enum ExportGeometry {

    /// مستطيل قص مركزي بنسبة مطلوبة داخل أبعاد مصدر.
    /// نسبة أصلية أو أبعاد صفرية تعيد الإطار كاملًا.
    static func centerCropRect(source: CGSize,
                               aspect: ExportAspect) -> CGRect {
        guard source.width > 0, source.height > 0,
              let ratio = aspect.ratio, ratio > 0 else {
            return CGRect(origin: .zero, size: source)
        }
        let sourceRatio = Double(source.width / source.height)
        if abs(sourceRatio - ratio) < 0.001 {
            return CGRect(origin: .zero, size: source)
        }
        if sourceRatio > ratio {
            // المصدر أعرض: نقص العرض
            let width = source.height * CGFloat(ratio)
            return CGRect(x: (source.width - width) / 2, y: 0,
                          width: width, height: source.height)
        }
        let height = source.width / CGFloat(ratio)
        return CGRect(x: 0, y: (source.height - height) / 2,
                      width: source.width, height: height)
    }

    /// أبعاد الإخراج بعد قص النسبة وحد البعد الأطول، بلا تكبير
    /// أبدًا فوق المصدر، وبأعداد صحيحة زوجية للتوافق الواسع.
    static func outputSize(source: CGSize,
                           aspect: ExportAspect,
                           maxLongEdge: Int) -> CGSize {
        let cropped = centerCropRect(source: source, aspect: aspect).size
        guard cropped.width > 0, cropped.height > 0 else { return .zero }
        var scale = 1.0
        if maxLongEdge > 0 {
            let longest = max(cropped.width, cropped.height)
            if longest > CGFloat(maxLongEdge) {
                scale = Double(CGFloat(maxLongEdge) / longest)
            }
        }
        func even(_ value: CGFloat) -> CGFloat {
            let rounded = (value * CGFloat(scale)).rounded()
            return max(2, rounded - rounded.truncatingRemainder(dividingBy: 2))
        }
        return CGSize(width: even(cropped.width),
                      height: even(cropped.height))
    }
}

/// إعادة تسمية جماعية بنمط، مع تطهير يمنع اجتياز المسارات
/// وأسماء فارغة أو محجوزة، وتسلسل يبدأ من 1 داخل الدفعة.
enum ExportNaming {

    static func baseName(pattern: String,
                         originalFileName: String,
                         sequence: Int,
                         sessionName: String,
                         captureDate: Date?,
                         iso: Int?) -> String {
        let original = (originalFileName as NSString)
            .deletingPathExtension
        let dateText: String = {
            guard let captureDate else { return "" }
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyyMMdd-HHmm"
            return formatter.string(from: captureDate)
        }()
        var result = pattern
            .replacingOccurrences(of: "{name}", with: original)
            .replacingOccurrences(
                of: "{seq}",
                with: String(format: "%03d", max(1, sequence)))
            .replacingOccurrences(of: "{session}", with: sessionName)
            .replacingOccurrences(of: "{date}", with: dateText)
            .replacingOccurrences(
                of: "{iso}", with: iso.map { "ISO\($0)" } ?? "")
        result = sanitized(result)
        return result.isEmpty ? sanitized(original) : result
    }

    /// يزيل فواصل المسارات ونقاط البداية والرموز الخطرة،
    /// ويضغط الفراغات والشرطات المتكررة الناتجة عن رموز فارغة.
    static func sanitized(_ raw: String) -> String {
        let forbidden = CharacterSet(charactersIn: "/\\:*?\"<>|")
            .union(.controlCharacters)
        var cleaned = raw.unicodeScalars
            .map { forbidden.contains($0) ? "-" : String($0) }
            .joined()
        while cleaned.contains("--") {
            cleaned = cleaned.replacingOccurrences(of: "--", with: "-")
        }
        while cleaned.contains("  ") {
            cleaned = cleaned.replacingOccurrences(of: "  ", with: " ")
        }
        cleaned = cleaned.trimmingCharacters(
            in: CharacterSet(charactersIn: " .-_"))
        if cleaned.count > 120 {
            cleaned = String(cleaned.prefix(120))
                .trimmingCharacters(in: CharacterSet(charactersIn: " .-_"))
        }
        return cleaned
    }
}

/// سرعة دفعة التصدير من قياسات حقيقية: صور/دقيقة وميغابايت/ثانية.
struct ExportSpeed: Equatable, Sendable {
    var itemsPerMinute: Double
    var megabytesPerSecond: Double

    static func measure(completedItems: Int,
                        completedBytes: Int64,
                        elapsedSeconds: Double) -> ExportSpeed? {
        guard completedItems > 0, elapsedSeconds > 0.5 else { return nil }
        return ExportSpeed(
            itemsPerMinute: Double(completedItems) / elapsedSeconds * 60,
            megabytesPerSecond: Double(completedBytes)
                / elapsedSeconds / 1_000_000)
    }

    var arabicText: String {
        let items = itemsPerMinute >= 10
            ? String(Int(itemsPerMinute.rounded()))
            : String(format: "%.1f", itemsPerMinute)
        return "\(items) صورة/دقيقة"
    }
}
