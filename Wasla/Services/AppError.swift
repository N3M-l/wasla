import Foundation

/// خطأ موحد يعرض للمستخدم بالعربية — لا ابتلاع صامت للأخطاء المهمة.
enum WaslaError: LocalizedError, Equatable, Sendable {
    case fileReadFailed(name: String)
    case fileWriteFailed(name: String)
    case noPreview(name: String)
    case renderFailed(name: String)
    case unsupportedFormat(extension: String)
    /// RAW معروف الصيغة لكن نظام هذا الجهاز لا يفكّه (ولا معاينة
    /// مدمجة قابلة للعرض) — رسالة صريحة بدل ادعاء معالجة RAW.
    case unsupportedRaw(name: String, format: String)
    case exportFailed(name: String)
    case importFailed(reason: String)

    var errorDescription: String? {
        switch self {
        case .fileReadFailed(let name):
            return "تعذّرت قراءة الملف «\(name)». تأكد أن الملف ما زال متاحًا ثم حاول مجددًا."
        case .fileWriteFailed(let name):
            return "تعذّرت كتابة الملف «\(name)». تحقق من المساحة المتاحة ثم حاول مجددًا."
        case .noPreview(let name):
            return "لا توجد معاينة قابلة للعرض للملف «\(name)»."
        case .renderFailed(let name):
            return "فشلت معالجة الصورة «\(name)»."
        case .unsupportedFormat(let ext):
            return "الصيغة «\(ext)» غير مدعومة في هذا الإصدار."
        case .unsupportedRaw(let name, let format):
            return "نظام هذا الجهاز لا يستطيع فكّ ملف \(format) «\(name)» ولا توجد فيه معاينة مدمجة قابلة للعرض. الأصل محفوظ كما هو؛ جرّب التصدير من جهاز أو إصدار نظام أحدث، أو أرسل نسخة JPEG من الكاميرا."
        case .exportFailed(let name):
            return "فشل تصدير الصورة «\(name)»."
        case .importFailed(let reason):
            return "فشل الاستيراد: \(reason)"
        }
    }
}

/// عدّاد عمليات حقيقي: ناجح / فاشل / متخطى، لا أرقام مفترضة.
struct OperationTally: Equatable, Sendable {
    var succeeded = 0
    var failed = 0
    var skipped = 0

    var total: Int { succeeded + failed + skipped }

    mutating func recordSuccess() { succeeded += 1 }
    mutating func recordFailure() { failed += 1 }
    mutating func recordSkipped() { skipped += 1 }

    /// ملخص عربي، مثال: «استيراد: نجح 8، فشل 1، تُخطي 2»
    func summary(action: String) -> String {
        "\(action): نجح \(succeeded)، فشل \(failed)، تُخطي \(skipped)"
    }
}

/// تسمية ملفات فريدة لا تطغى على ملف موجود أبدًا.
enum UniqueFileName {
    /// أول اسم متاح: base.ext ثم base-2.ext ثم base-3.ext ...
    static func uniqueURL(in directory: URL,
                          baseName: String,
                          pathExtension: String,
                          fileExists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }) -> URL {
        let cleanBase = baseName.isEmpty ? "wasla" : baseName
        func candidate(_ suffix: String) -> URL {
            let name = pathExtension.isEmpty
                ? cleanBase + suffix
                : "\(cleanBase)\(suffix).\(pathExtension)"
            return directory.appendingPathComponent(name)
        }
        let first = candidate("")
        if !fileExists(first) { return first }
        var counter = 2
        while true {
            let next = candidate("-\(counter)")
            if !fileExists(next) { return next }
            counter += 1
        }
    }
}
