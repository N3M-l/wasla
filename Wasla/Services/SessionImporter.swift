import Foundation
import UIKit

/// استيراد ملف واحد إلى جلسة المرحلة 02 — مسار واحد مشترك بين
/// منتقي الملفات والمجلد الخارجي ونقل الكاميرا (المرحلة 03)،
/// فتنطبق نفس قواعد البصمة والمكررات والمعاينة والحماية على الكل.
/// الأصل الخارجي يُقرأ فقط ولا يُعدَّل ولا يُحذف.
enum SessionImporter {
    struct ImportedFile: Sendable {
        var id: UUID
        var fileName: String
        var format: String
        var fileSize: Int64
        var fingerprint: String
        var relativePath: String
        var previewWidth: Double
        var previewHeight: Double
        var hasPreview: Bool
        var thumbnail: Data?
        /// ISO من EXIF الملف نفسه عند الاستيراد (المرحلة 05) —
        /// أساس اقتراح النويز الجماعي؛ nil إن غاب من الملف.
        var iso: Int?
    }

    enum Outcome: Sendable {
        case imported(ImportedFile)
        case duplicate(URL)
        case failed
    }

    /// يعمل في الخلفية: بصمة على دفعات، نسخ، استخراج معاينة، مصغرة.
    static func importOne(url: URL, sessionID: UUID,
                          existing: Set<String>,
                          allowDuplicates: Bool) -> Outcome {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let fingerprint: String
        do {
            fingerprint = try FileFingerprint.fingerprint(ofFileAt: url)
        } catch {
            return .failed
        }
        if !allowDuplicates, existing.contains(fingerprint) {
            return .duplicate(url)
        }
        let photoID = UUID()
        let storedName = "\(photoID.uuidString)-\(BackupService.sanitizedFileName(url.lastPathComponent))"
        do {
            let dir = try StorageLayout.ensureDirectory(
                StorageLayout.sessionOriginals(sessionID: sessionID))
            let destination = dir.appendingPathComponent(storedName)
            try FileManager.default.copyItem(at: url, to: destination)
            StorageLayout.applyFileProtection(destination)
            // المعاينة من النسخة المنسوخة بذاكرة مماباة لا تحميل كامل
            let data = try Data(contentsOf: destination, options: [.mappedIfSafe])
            let ext = url.pathExtension.uppercased()
            var preview: Data?
            var previewSize = CGSize.zero
            if RawFormat.isRaw(extension: ext) {
                if let extracted = EmbeddedPreviewExtractor.extract(from: data) {
                    preview = extracted.data
                    previewSize = extracted.size
                } else if let generated = RawEngine.generatedPreview(
                    url: destination) {
                    // لا معاينة مدمجة: معاينة مولدة من RAW نفسه
                    // مصغرة للعرض، والتصدير يبقى من الأصل كاملًا.
                    preview = generated.data
                    previewSize = generated.size
                }
            } else if let ui = UIImage(data: data) {
                preview = data
                previewSize = ui.size
            }
            var thumbnail: Data?
            if let preview {
                try StorageLayout.ensureDirectory(StorageLayout.previewCache())
                try preview.write(to: StorageLayout.previewCacheURL(photoID: photoID),
                                  options: [.atomic])
                thumbnail = ImageEditor.thumbnailData(data: preview, edit: EditSettings())
                if let thumbnail {
                    try StorageLayout.ensureDirectory(StorageLayout.thumbnailCache())
                    try thumbnail.write(to: StorageLayout.thumbnailCacheURL(photoID: photoID),
                                        options: [.atomic])
                }
            }
            let size = Int64(fingerprint.split(separator: ":").first.flatMap { Int64($0) } ?? 0)
            let iso = PhotoExif.read(previewData: preview,
                                     originalURL: destination,
                                     fallbackISO: nil)?.iso
            return .imported(ImportedFile(
                id: photoID, fileName: url.lastPathComponent, format: ext,
                fileSize: size, fingerprint: fingerprint,
                relativePath: StorageLayout.relativePath(sessionID: sessionID, storedFileName: storedName),
                previewWidth: Double(previewSize.width), previewHeight: Double(previewSize.height),
                hasPreview: preview != nil, thumbnail: thumbnail, iso: iso))
        } catch {
            return .failed
        }
    }
}
