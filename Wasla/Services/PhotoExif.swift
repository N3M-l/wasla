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

    var isEmpty: Bool {
        iso == nil && focalLengthMM == nil
            && aperture == nil && exposureSeconds == nil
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
            || exif.aperture == nil || exif.exposureSeconds == nil {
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
    }
}
