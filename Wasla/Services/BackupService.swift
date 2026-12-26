import Foundation

/// أرشيف نسخة احتياطية لجلسة: مجلد فيه manifest.json وملفات الصور.
/// الاستعادة تتحقق من بصمة كل ملف أولًا، وتنشئ جلسة جديدة دائمًا —
/// لا تستبدل جلسة موجودة ولا تمس أصولها.
enum BackupService {

    struct ManifestPhoto: Codable, Equatable {
        var id: UUID
        var fileName: String
        var format: String
        var fileSize: Int64
        var iso: Int?
        var fingerprint: String
        var storedName: String
        var previewWidth: Double
        var previewHeight: Double
        var hasPreview: Bool
        var edit: EditSettings
        var appliedPresetName: String?
        var verificationRaw: String
        var isStarred: Bool
        var isRejected: Bool
        var rating: Int
        var trashed: Bool
    }

    struct Manifest: Codable, Equatable {
        var version: Int
        var sessionName: String
        var createdAt: Date
        var photos: [ManifestPhoto]
    }

    static let currentVersion = 1

    /// اسم ملف آمن للتخزين: مكوّن أخير فقط، بلا مسارات هاربة.
    static func sanitizedFileName(_ name: String) -> String {
        let last = (name as NSString).lastPathComponent
        let cleaned = last.replacingOccurrences(of: "..", with: "_")
        return cleaned.isEmpty || cleaned == "." ? "photo" : cleaned
    }
    static let manifestName = "manifest.json"
    static let filesFolder = "files"

    static func encodeManifest(_ manifest: Manifest) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(manifest)
    }

    static func decodeManifest(_ data: Data) throws -> Manifest {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let manifest = try decoder.decode(Manifest.self, from: data)
        guard manifest.version == currentVersion else {
            throw WaslaError.importFailed(reason: "إصدار النسخة الاحتياطية غير مدعوم")
        }
        return manifest
    }

    /// كتابة أرشيف في مجلد جديد. `sourceURL` يعيد موقع ملف كل صورة الحالي.
    /// يعيد رابط مجلد الأرشيف بعد التحقق من كتابة كل ملف وبصمته.
    static func writeArchive(manifest: Manifest,
                             destination: URL,
                             sourceURL: (ManifestPhoto) -> URL?) throws -> URL {
        let fm = FileManager.default
        let filesDir = destination.appendingPathComponent(filesFolder, isDirectory: true)
        try fm.createDirectory(at: filesDir, withIntermediateDirectories: true)
        for photo in manifest.photos {
            guard let source = sourceURL(photo) else {
                throw WaslaError.fileReadFailed(name: photo.fileName)
            }
            let target = filesDir.appendingPathComponent(photo.storedName)
            if fm.fileExists(atPath: target.path) {
                try fm.removeItem(at: target)
            }
            try fm.copyItem(at: source, to: target)
            let written = try FileFingerprint.fingerprint(ofFileAt: target)
            guard written == photo.fingerprint else {
                throw WaslaError.importFailed(reason: "بصمة «\(photo.fileName)» لا تطابق بعد النسخ")
            }
        }
        try encodeManifest(manifest).write(
            to: destination.appendingPathComponent(manifestName), options: [.atomic])
        return destination
    }

    /// قراءة أرشيف والتحقق الكامل من سلامته دون تغيير أي شيء (مرحلة معزولة).
    static func readAndVerifyArchive(at folder: URL) throws -> Manifest {
        let manifestData: Data
        do {
            manifestData = try Data(contentsOf: folder.appendingPathComponent(manifestName))
        } catch {
            throw WaslaError.importFailed(reason: "لا يوجد ملف وصف النسخة الاحتياطية في المجلد المختار")
        }
        let manifest = try decodeManifest(manifestData)
        let filesDir = folder.appendingPathComponent(filesFolder, isDirectory: true)
        for photo in manifest.photos {
            // منع مسارات هاربة من مجلد الأرشيف
            guard !photo.storedName.contains("/"), !photo.storedName.contains("..") else {
                throw WaslaError.importFailed(reason: "اسم ملف غير آمن في النسخة الاحتياطية")
            }
            let file = filesDir.appendingPathComponent(photo.storedName)
            guard FileManager.default.fileExists(atPath: file.path) else {
                throw WaslaError.importFailed(reason: "ملف مفقود في النسخة الاحتياطية: «\(photo.fileName)»")
            }
            let actual = try FileFingerprint.fingerprint(ofFileAt: file)
            guard actual == photo.fingerprint else {
                throw WaslaError.importFailed(reason: "ملف تالف في النسخة الاحتياطية: «\(photo.fileName)»")
            }
        }
        return manifest
    }
}
