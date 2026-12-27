import Foundation
import ImageIO

/// بيانات EXIF حقيقية مقروءة من ملف الصورة نفسه (المعاينة المدمجة
/// أو الأصل المنسوخ) عبر ImageIO — لا قيم مخترعة أبدًا: الحقل
/// الغائب من الملف يبقى غائبًا من الواجهة، وإن غابت كلها لا يظهر
/// شريط EXIF إطلاقًا. قراءة الخصائص من رأس الملف فقط، لا فكّ صورة.
struct PhotoExif: Equatable, Sendable {
    var iso: Int?
    var focalLengthMM: Double?
    var aperture: Double?
    var exposureSeconds: Double?
    // المرحلة 05: هوية الالتقاط كما في الملف فعلًا
    var cameraModel: String?
    var lensModel: String?
    var captureDate: Date?
    var pixelWidth: Int?
    var pixelHeight: Int?

    var isEmpty: Bool {
        iso == nil && focalLengthMM == nil
            && aperture == nil && exposureSeconds == nil
            && cameraModel == nil && lensModel == nil
            && captureDate == nil
    }

    /// سطر تفاصيل ثانٍ (كاميرا/عدسة/وقت) — الموجود فقط.
    var detailParts: [String] {
        var parts: [String] = []
        if let cameraModel { parts.append(cameraModel) }
        if let lensModel { parts.append(lensModel) }
        if let captureDate {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy-MM-dd HH:mm"
            parts.append(formatter.string(from: captureDate))
        }
        return parts
    }

    /// أجزاء الشريط بترتيب المرجع: ISO، بعد بؤري، فتحة، غالق.
    /// تظهر فقط القيم الموجودة فعلًا في الملف.
    var stripParts: [String] {
        var parts: [String] = []
        if let iso { parts.append("ISO \(iso)") }
        if let focalLengthMM {
            parts.append("\(Self.trimmed(focalLengthMM))mm")
        }
        if let aperture {
            parts.append("ƒ/\(Self.trimmed(aperture))")
        }
        if let exposureSeconds, exposureSeconds > 0 {
            parts.append(Self.shutterText(exposureSeconds))
        }
        return parts
    }

    /// رقم بلا أصفار زائدة: 400 لا 400.0، و2.8 تبقى 2.8.
    static func trimmed(_ value: Double) -> String {
        if value == value.rounded() {
            return String(Int(value))
        }
        return String(format: "%.1f", value)
    }

    /// غالق بصيغة المرجع: 1/1600s للكسور، و2s للثواني الكاملة.
    static func shutterText(_ seconds: Double) -> String {
        if seconds >= 1 {
            return "\(trimmed(seconds))s"
        }
        let denominator = Int((1 / seconds).rounded())
        return "1/\(max(denominator, 1))s"
    }

    /// يقرأ من المعاينة أولًا ثم يكمل الناقص من الأصل المنسوخ،
    /// وISO السجل المحفوظ آخر ملاذ إن وُجد. يعمل في الخلفية.
    nonisolated static func read(previewData: Data?,
                                 originalURL: URL?,
                                 fallbackISO: Int?) -> PhotoExif? {
        var exif = PhotoExif()
        if let previewData,
           let source = CGImageSourceCreateWithData(previewData as CFData, nil) {
            exif.merge(properties(of: source))
        }
        if exif.isEmpty || exif.iso == nil || exif.focalLengthMM == nil
            || exif.aperture == nil || exif.exposureSeconds == nil
            || exif.lensModel == nil || exif.cameraModel == nil {
            if let originalURL,
               let source = CGImageSourceCreateWithURL(originalURL as CFURL, nil) {
                exif.merge(properties(of: source))
            }
        }
        if exif.iso == nil { exif.iso = fallbackISO }
        return exif.isEmpty ? nil : exif
    }

    private nonisolated static func properties(
        of source: CGImageSource) -> [String: Any] {
        guard CGImageSourceGetCount(source) > 0,
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil)
                as? [String: Any] else { return [:] }
        return props
    }

    /// دمج خصائص ImageIO: قاموس EXIF أولًا، وTIFF احتياطًا للبعد البؤري.
    /// لا يطغى على قيمة موجودة أصلًا.
    mutating func merge(_ properties: [String: Any]) {
        let exifDict = properties[kCGImagePropertyExifDictionary as String]
            as? [String: Any] ?? [:]
        if iso == nil {
            let ratings = exifDict[kCGImagePropertyExifISOSpeedRatings as String]
                as? [NSNumber]
            if let first = ratings?.first, first.intValue > 0 {
                iso = first.intValue
            }
        }
        if focalLengthMM == nil {
            let focal = (exifDict[kCGImagePropertyExifFocalLength as String]
                as? NSNumber)?.doubleValue
            if let focal, focal > 0 { focalLengthMM = focal }
        }
        if aperture == nil {
            let fNumber = (exifDict[kCGImagePropertyExifFNumber as String]
                as? NSNumber)?.doubleValue
            if let fNumber, fNumber > 0 { aperture = fNumber }
        }
        if exposureSeconds == nil {
            let exposure = (exifDict[kCGImagePropertyExifExposureTime as String]
                as? NSNumber)?.doubleValue
            if let exposure, exposure > 0 { exposureSeconds = exposure }
        }
        let tiffDict = properties[kCGImagePropertyTIFFDictionary as String]
            as? [String: Any] ?? [:]
        if cameraModel == nil {
            let model = (tiffDict[kCGImagePropertyTIFFModel as String]
                as? String)?.trimmingCharacters(in: .whitespaces)
            if let model, !model.isEmpty { cameraModel = model }
        }
        if lensModel == nil {
            let lens = (exifDict[kCGImagePropertyExifLensModel as String]
                as? String)?.trimmingCharacters(in: .whitespaces)
            if let lens, !lens.isEmpty { lensModel = lens }
        }
        if captureDate == nil,
           let text = exifDict[kCGImagePropertyExifDateTimeOriginal as String]
               as? String {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
            captureDate = formatter.date(from: text)
        }
        if pixelWidth == nil {
            let width = (properties[kCGImagePropertyPixelWidth as String]
                as? NSNumber)?.intValue
            if let width, width > 0 { pixelWidth = width }
        }
        if pixelHeight == nil {
            let height = (properties[kCGImagePropertyPixelHeight as String]
                as? NSNumber)?.intValue
            if let height, height > 0 { pixelHeight = height }
        }
    }

    /// خصائص EXIF/TIFF لحفظها في الملف المصدّر (كاميرا/عدسة/
    /// إعدادات الالتقاط) دون GPS — موقع التصوير لا يغادر الجهاز
    /// في ملف مشاركة افتراضيًا. الاتجاه يُصفّر لأن البكسلات
    /// المصدّرة موجهة أصلًا.
    nonisolated static func exportProperties(
        fromOriginalAt url: URL?) -> [String: Any]? {
        guard let url,
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              CGImageSourceGetCount(source) > 0,
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil)
                as? [String: Any]
        else { return nil }
        var result: [String: Any] = [:]
        if let exif = props[kCGImagePropertyExifDictionary as String] {
            result[kCGImagePropertyExifDictionary as String] = exif
        }
        if var tiff = props[kCGImagePropertyTIFFDictionary as String]
            as? [String: Any] {
            tiff[kCGImagePropertyTIFFOrientation as String] = 1
            result[kCGImagePropertyTIFFDictionary as String] = tiff
        }
        result[kCGImagePropertyOrientation as String] = 1
        return result.isEmpty ? nil : result
    }
}
