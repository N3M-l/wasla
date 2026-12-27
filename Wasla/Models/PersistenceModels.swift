import Foundation
import SwiftData

/// جلسة تصوير مستقلة محفوظة محليًا بـ SwiftData.
/// الملفات نفسها على القرص في تخزين التطبيق، لا في قاعدة البيانات.
@Model
final class SessionRecord {
    @Attribute(.unique) var id: UUID
    var name: String
    var createdAt: Date
    var updatedAt: Date
    /// إشارة مرجعية أمنية لمجلد خارجي (SSD / قارئ ذاكرة) لإعادة فحصه لاحقًا.
    var externalFolderBookmark: Data?
    var externalFolderName: String?
    /// بيانات المباراة (المرحلة 04) — اختيارية، تُحرَّر من الواجهة.
    var teamA: String?
    var teamB: String?
    var tournament: String?
    var matchDate: Date?

    init(id: UUID = UUID(), name: String, createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
        self.updatedAt = createdAt
    }
}

/// صورة محفوظة داخل جلسة: بيانات وصفية وتعديلات وتقييم وبصمة ومرجع ملف.
/// الأصل المنسوخ يعيش في تخزين التطبيق المنظم بالجلسة ولا يُعدَّل أبدًا؛
/// التعديل وصفة JSON فوقه.
@Model
final class PhotoRecord {
    @Attribute(.unique) var id: UUID
    var sessionID: UUID
    var fileName: String
    var format: String
    var fileSize: Int64
    var iso: Int?
    var importedAt: Date
    /// بصمة محتوى (حجم + SHA-256) لكشف المكررات.
    var fingerprint: String
    /// مسار نسبي داخل تخزين التطبيق: Sessions/<session>/Originals/<file>
    var relativePath: String
    var previewWidth: Double
    var previewHeight: Double
    var hasPreview: Bool
    var editJSON: Data
    var appliedPresetName: String?
    var verificationRaw: String
    var isStarred: Bool
    var isRejected: Bool
    /// تقييم 0...5
    var rating: Int
    /// حذف ناعم: غير فارغ يعني في سلة المحذوفات.
    var trashedAt: Date?
    /// وقت الالتقاط من EXIF إن توفر (المرحلة 04) — الترتيب به.
    var captureDate: Date?
    /// مفتاح ربط زوج RAW+JPEG بنفس الاسم الأساسي.
    var pairKey: String?
    /// مصدر الصورة: ftp-receive / camera / import.
    var sourceRaw: String?
    /// تحليل فرز ذكي محفوظ JSON (المرحلة 07) — نتائج بثقة
    /// ودرجة جودة وبصمة تشابه؛ لا حذف ولا رفض تلقائي منه أبدًا.
    var smartJSON: Data?
    /// آخر تصدير ناجح مؤكد (المرحلة 08) — أساس عدّاد المتبقي.
    var exportedAt: Date?

    init(id: UUID = UUID(), sessionID: UUID, fileName: String, format: String,
         fileSize: Int64, iso: Int? = nil, importedAt: Date = Date(),
         fingerprint: String, relativePath: String,
         previewWidth: Double = 0, previewHeight: Double = 0, hasPreview: Bool = false,
         editJSON: Data, appliedPresetName: String? = nil,
         verificationRaw: String = PhotoItem.Verification.pending.rawValue,
         isStarred: Bool = false, isRejected: Bool = false, rating: Int = 0,
         trashedAt: Date? = nil) {
        self.id = id
        self.sessionID = sessionID
        self.fileName = fileName
        self.format = format
        self.fileSize = fileSize
        self.iso = iso
        self.importedAt = importedAt
        self.fingerprint = fingerprint
        self.relativePath = relativePath
        self.previewWidth = previewWidth
        self.previewHeight = previewHeight
        self.hasPreview = hasPreview
        self.editJSON = editJSON
        self.appliedPresetName = appliedPresetName
        self.verificationRaw = verificationRaw
        self.isStarred = isStarred
        self.isRejected = isRejected
        self.rating = rating
        self.trashedAt = trashedAt
    }

    var edit: EditSettings {
        get { (try? JSONDecoder().decode(EditSettings.self, from: editJSON)) ?? EditSettings() }
        set { editJSON = (try? JSONEncoder().encode(newValue)) ?? Data() }
    }

    var isTrashed: Bool { trashedAt != nil }

    var smartAnalysis: SmartAnalysis? {
        get {
            smartJSON.flatMap {
                try? JSONDecoder().decode(SmartAnalysis.self, from: $0)
            }
        }
        set {
            smartJSON = newValue.flatMap {
                try? JSONEncoder().encode($0)
            }
        }
    }
}

/// منطق نقي للجلسات والسلة — قابل للاختبار دون قاعدة بيانات.
enum SessionLogic {
    /// اسم جلسة فريد: «جلسة» ثم «جلسة 2» ...
    static func uniqueSessionName(base: String, existing: [String]) -> String {
        let clean = base.trimmingCharacters(in: .whitespacesAndNewlines)
        let root = clean.isEmpty ? "جلسة" : clean
        if !existing.contains(root) { return root }
        var counter = 2
        while existing.contains("\(root) \(counter)") { counter += 1 }
        return "\(root) \(counter)"
    }

    /// تقسيم صور جلسة إلى نشطة وسلة.
    static func partition<T>(_ items: [T], trashedAt: (T) -> Date?) -> (active: [T], trashed: [T]) {
        var active: [T] = []
        var trashed: [T] = []
        for item in items {
            if trashedAt(item) == nil { active.append(item) } else { trashed.append(item) }
        }
        return (active, trashed)
    }

    /// عزل الجلسات: سجلات جلسة واحدة فقط، لا تتسرب صور جلسة لأخرى.
    static func records<T>(_ items: [T], inSession sessionID: UUID,
                           sessionIDOf: (T) -> UUID) -> [T] {
        items.filter { sessionIDOf($0) == sessionID }
    }

    static func clampedRating(_ value: Int) -> Int { min(5, max(0, value)) }
}

/// كاميرا محفوظة للاقتران وإعادة الاتصال (المرحلة 03).
/// كلمة المرور ليست هنا أبدًا — في Keychain بمفتاح معرّف هذه الكاميرا.
@Model
final class SavedCameraRecord {
    @Attribute(.unique) var id: UUID
    var name: String
    var brandID: String?
    var modelName: String?
    /// CameraTransportKind.rawValue
    var transportRaw: String
    var host: String
    var port: Int
    var username: String
    var autoReconnect: Bool
    var createdAt: Date
    var lastConnectedAt: Date?
    /// آخر طراز/اسم أعلنته الكاميرا عند اتصال ناجح — للعرض فقط.
    var lastSeenDescription: String?

    init(id: UUID = UUID(), name: String, brandID: String? = nil,
         modelName: String? = nil, transportRaw: String,
         host: String, port: Int, username: String = "",
         autoReconnect: Bool = false, createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.brandID = brandID
        self.modelName = modelName
        self.transportRaw = transportRaw
        self.host = host
        self.port = port
        self.username = username
        self.autoReconnect = autoReconnect
        self.createdAt = createdAt
    }

    var transport: CameraTransportKind {
        CameraTransportKind(rawValue: transportRaw) ?? .ptpIP
    }
}
