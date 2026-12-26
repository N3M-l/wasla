import Foundation
import CoreGraphics

/// إعدادات تعديل غير مدمّرة: تُحفظ كوصفة فوق الملف الأصلي دون تغييره.
struct EditSettings: Equatable, Codable, Sendable {
    var exposure: Double = 0        // EV ‏-3...+3
    var contrast: Double = 0        // -100...+100
    var highlights: Double = 0      // -100...+100
    var shadows: Double = 0         // -100...+100
    var whites: Double = 0
    var blacks: Double = 0
    var temperature: Double = 0     // إزاحة كلفن تقريبية -2000...+2000
    var tint: Double = 0            // -100...+100
    var vibrance: Double = 0        // -100...+100
    var saturation: Double = 0      // -100...+100
    var clarity: Double = 0         // -100...+100
    var dehaze: Double = 0          // -100...+100
    var sharpness: Double = 0       // 0...100
    var noiseReduction: Double = 0  // 0...100 — لأيزو عالٍ
    var straighten: Double = 0      // درجات -15...+15

    var isNeutral: Bool { self == EditSettings() }
}

struct PhotoItem: Identifiable, Equatable, Sendable {
    var id = UUID()
    var fileName: String
    var format: String              // CR2 / NEF / ARW / RAF / RW2 / ORF / DNG / JPEG ...
    var fileSize: Int64
    var iso: Int?
    /// رابط الملف الأصلي كما هو (RAW لا يُمسّ أبدًا).
    var originalURL: URL?
    /// معاينة JPEG المدمجة المستخرجة من RAW، كاملة الدقة.
    var previewData: Data?
    var previewSize: CGSize = .zero
    /// مصغرة تعكس التعديل الحالي، مولدة في الخلفية (JPEG صغير).
    var thumbnailData: Data?
    var isStarred = false
    var isRejected = false
    var rating = 0
    /// بصمة محتوى لكشف المكررات، ومسار الأصل المنسوخ داخل تخزين التطبيق.
    var fingerprint = ""
    var relativePath = ""
    var hasPreview = false
    var edit = EditSettings()
    var appliedPresetName: String?
    /// نتيجة التحقق بعد تطبيق بريست جماعي.
    var verification: Verification = .pending

    enum Verification: String, Sendable {
        case pending = "بانتظار التحقق"
        case ok = "تم التحقق"
        case needsReview = "يحتاج مراجعة"
    }

    static func == (lhs: PhotoItem, rhs: PhotoItem) -> Bool { lhs.id == rhs.id }
}
