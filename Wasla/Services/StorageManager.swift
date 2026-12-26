import Foundation
import CryptoKit

/// بصمة محتوى ملف: الحجم + SHA-256 محسوب على دفعات دون تحميل الملف كله بالذاكرة.
enum FileFingerprint {
    static func fingerprint(fileSize: Int64, sha256Hex: String) -> String {
        "\(fileSize):\(sha256Hex)"
    }

    static func sha256Hex(of data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// تجزئة ملف على دفعات 1MB — تعمل في الخلفية.
    static func fingerprint(ofFileAt url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        var total: Int64 = 0
        while true {
            let chunk = try handle.read(upToCount: 1_048_576) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
            total += Int64(chunk.count)
        }
        let hex = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        return fingerprint(fileSize: total, sha256Hex: hex)
    }
}

/// كشف المكررات بالبصمة — تجميع فقط، لا حذف تلقائي أبدًا.
enum DuplicateDetector {
    /// بصمات موجودة أصلًا ضمن مجموعة معروفة.
    static func duplicates(incoming: [String], existing: Set<String>) -> [String] {
        incoming.filter { existing.contains($0) }
    }

    /// مجموعات مكررة داخل قائمة بصمات (أكثر من ظهور واحد).
    static func groups(_ fingerprints: [String]) -> [String: Int] {
        var counts: [String: Int] = [:]
        for fp in fingerprints { counts[fp, default: 0] += 1 }
        return counts.filter { $0.value > 1 }
    }
}

/// تخزين التطبيق المنظم: أصول منسوخة لكل جلسة، وكاش معاينات/مصغرات على القرص.
enum StorageLayout {
    static var root: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("Wasla", isDirectory: true)
    }

    static func sessionOriginals(sessionID: UUID, root: URL = StorageLayout.root) -> URL {
        root.appendingPathComponent("Sessions/\(sessionID.uuidString)/Originals", isDirectory: true)
    }

    static func previewCache(root: URL = StorageLayout.root) -> URL {
        root.appendingPathComponent("Cache/Previews", isDirectory: true)
    }

    static func thumbnailCache(root: URL = StorageLayout.root) -> URL {
        root.appendingPathComponent("Cache/Thumbnails", isDirectory: true)
    }

    static func relativePath(sessionID: UUID, storedFileName: String) -> String {
        "Sessions/\(sessionID.uuidString)/Originals/\(storedFileName)"
    }

    static func absoluteURL(relativePath: String, root: URL = StorageLayout.root) -> URL {
        root.appendingPathComponent(relativePath)
    }

    static func previewCacheURL(photoID: UUID, root: URL = StorageLayout.root) -> URL {
        previewCache(root: root).appendingPathComponent("\(photoID.uuidString).jpg")
    }

    static func thumbnailCacheURL(photoID: UUID, root: URL = StorageLayout.root) -> URL {
        thumbnailCache(root: root).appendingPathComponent("\(photoID.uuidString).jpg")
    }

    /// حماية ملفات على القرص: تشفير نظام iOS حتى فتح الجهاز.
    static func applyFileProtection(_ url: URL) {
        try? FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: url.path)
    }

    @discardableResult
    static func ensureDirectory(_ url: URL) throws -> URL {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// حجم مجلد على القرص (يُستدعى في الخلفية).
    static func directorySize(_ url: URL) -> Int64 {
        guard let enumerator = FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey]) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in enumerator {
            let values = try? file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            if values?.isRegularFile == true {
                total += Int64(values?.fileSize ?? 0)
            }
        }
        return total
    }

    /// مساحة الجهاز المتاحة للاستخدام المهم.
    static func deviceFreeBytes() -> Int64? {
        let values = try? root.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }
}

/// كاش قرص بحد حجم: عند التجاوز تُحذف الأقدم تعديلًا أولًا.
/// الكاش قابل لإعادة التوليد دائمًا، حذفه لا يمس الأصول.
enum DiskCache {
    static let previewCapBytes: Int64 = 500 * 1024 * 1024
    static let thumbnailCapBytes: Int64 = 100 * 1024 * 1024

    /// يعيد عدد الملفات المحذوفة. يعمل في الخلفية.
    @discardableResult
    static func prune(directory: URL, capBytes: Int64) -> Int {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey]) else {
            return 0
        }
        var entries: [(url: URL, size: Int64, modified: Date)] = []
        var total: Int64 = 0
        for file in files {
            let values = try? file.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            let size = Int64(values?.fileSize ?? 0)
            entries.append((file, size, values?.contentModificationDate ?? .distantPast))
            total += size
        }
        guard total > capBytes else { return 0 }
        var removed = 0
        for entry in entries.sorted(by: { $0.modified < $1.modified }) {
            if total <= capBytes { break }
            if (try? fm.removeItem(at: entry.url)) != nil {
                total -= entry.size
                removed += 1
            }
        }
        return removed
    }
}
