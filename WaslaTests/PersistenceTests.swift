import XCTest
import SwiftData
@testable import Wasla

final class PersistenceTests: XCTestCase {

    // MARK: - البصمة والمكررات

    func testFingerprintKnownSHA256() {
        // SHA-256 للنص "abc" قيمة معروفة مستقلة
        let hex = FileFingerprint.sha256Hex(of: Data("abc".utf8))
        XCTAssertEqual(hex, "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        XCTAssertEqual(FileFingerprint.fingerprint(fileSize: 3, sha256Hex: hex), "3:\(hex)")
    }

    func testFileFingerprintMatchesDataHash() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("wasla-fp-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("a.CR3")
        let payload = Data(repeating: 0xAB, count: 2_500_000) // أكثر من دفعة قراءة
        try payload.write(to: file)
        let fingerprint = try FileFingerprint.fingerprint(ofFileAt: file)
        XCTAssertEqual(fingerprint,
                       FileFingerprint.fingerprint(fileSize: Int64(payload.count),
                                                   sha256Hex: FileFingerprint.sha256Hex(of: payload)))
    }

    func testDuplicateDetection() {
        let existing: Set<String> = ["10:aaa", "20:bbb"]
        XCTAssertEqual(DuplicateDetector.duplicates(
            incoming: ["10:aaa", "30:ccc", "20:bbb"], existing: existing),
            ["10:aaa", "20:bbb"])
        XCTAssertEqual(DuplicateDetector.groups(["a", "b", "a", "a", "c"]), ["a": 3])
        XCTAssertTrue(DuplicateDetector.groups(["a", "b"]).isEmpty)
    }

    // MARK: - الجلسات والسلة

    func testUniqueSessionName() {
        XCTAssertEqual(SessionLogic.uniqueSessionName(base: "مباراة", existing: []), "مباراة")
        XCTAssertEqual(SessionLogic.uniqueSessionName(base: "مباراة", existing: ["مباراة"]), "مباراة 2")
        XCTAssertEqual(SessionLogic.uniqueSessionName(base: "  ", existing: ["جلسة"]), "جلسة 2")
        XCTAssertEqual(SessionLogic.uniqueSessionName(
            base: "مباراة", existing: ["مباراة", "مباراة 2"]), "مباراة 3")
    }

    func testTrashPartition() {
        let items: [(String, Date?)] = [("a", nil), ("b", Date()), ("c", nil)]
        let parts = SessionLogic.partition(items) { $0.1 }
        XCTAssertEqual(parts.active.map(\.0), ["a", "c"])
        XCTAssertEqual(parts.trashed.map(\.0), ["b"])
        XCTAssertEqual(SessionLogic.clampedRating(9), 5)
        XCTAssertEqual(SessionLogic.clampedRating(-2), 0)
    }

    // MARK: - SwiftData حفظ واستعادة

    @MainActor
    func testSwiftDataSaveAndRestore() throws {
        let schema = Schema([SessionRecord.self, PhotoRecord.self])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        let context = container.mainContext

        let session = SessionRecord(name: "مباراة الاختبار")
        context.insert(session)
        var edit = EditSettings()
        edit.exposure = 0.5
        let photo = PhotoRecord(
            sessionID: session.id, fileName: "IMG_1.CR3", format: "CR3",
            fileSize: 123, fingerprint: "123:abc",
            relativePath: "Sessions/x/Originals/IMG_1.CR3",
            editJSON: try JSONEncoder().encode(edit),
            isStarred: true, rating: 4, trashedAt: Date())
        context.insert(photo)
        try context.save()

        let sessions = try context.fetch(FetchDescriptor<SessionRecord>())
        XCTAssertEqual(sessions.count, 1)
        XCTAssertEqual(sessions.first?.name, "مباراة الاختبار")
        let photos = try context.fetch(FetchDescriptor<PhotoRecord>())
        XCTAssertEqual(photos.count, 1)
        XCTAssertEqual(photos.first?.edit.exposure, 0.5)
        XCTAssertEqual(photos.first?.isStarred, true)
        XCTAssertEqual(photos.first?.rating, 4)
        XCTAssertEqual(photos.first?.isTrashed, true)

        // استعادة من السلة
        photos.first?.trashedAt = nil
        try context.save()
        XCTAssertEqual(try context.fetch(FetchDescriptor<PhotoRecord>()).first?.isTrashed, false)
    }

    // MARK: - كاش القرص

    func testDiskCachePruneRemovesOldestFirst() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("wasla-cache-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        for (name, age) in [("old.jpg", -300.0), ("mid.jpg", -200.0), ("new.jpg", -100.0)] {
            let file = dir.appendingPathComponent(name)
            try Data(repeating: 1, count: 1000).write(to: file)
            try FileManager.default.setAttributes(
                [.modificationDate: Date().addingTimeInterval(age)], ofItemAtPath: file.path)
        }
        let removed = DiskCache.prune(directory: dir, capBytes: 1500)
        XCTAssertEqual(removed, 2)
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent("new.jpg").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent("old.jpg").path))
        // تحت الحد: لا حذف
        XCTAssertEqual(DiskCache.prune(directory: dir, capBytes: 10_000), 0)
    }

    // MARK: - النسخ الاحتياطي

    private func makeManifest(photoID: UUID, fingerprint: String) -> BackupService.Manifest {
        var edit = EditSettings()
        edit.contrast = 20
        return BackupService.Manifest(
            version: BackupService.currentVersion, sessionName: "جلسة النسخ",
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            photos: [BackupService.ManifestPhoto(
                id: photoID, fileName: "IMG_9.CR3", format: "CR3", fileSize: 4,
                iso: 800, fingerprint: fingerprint, storedName: "\(photoID.uuidString)-IMG_9.CR3",
                previewWidth: 6000, previewHeight: 4000, hasPreview: true,
                edit: edit, appliedPresetName: "ملعب ليلي",
                verificationRaw: PhotoItem.Verification.ok.rawValue,
                isStarred: true, isRejected: false, rating: 5, trashed: false)])
    }

    func testBackupManifestRoundtrip() throws {
        let manifest = makeManifest(photoID: UUID(), fingerprint: "4:abcd")
        let decoded = try BackupService.decodeManifest(BackupService.encodeManifest(manifest))
        XCTAssertEqual(decoded, manifest)
    }

    func testBackupArchiveWriteVerifyAndTamperDetection() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("wasla-backup-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let source = root.appendingPathComponent("IMG_9.CR3")
        try Data([1, 2, 3, 4]).write(to: source)
        let fingerprint = try FileFingerprint.fingerprint(ofFileAt: source)
        let photoID = UUID()
        let manifest = makeManifest(photoID: photoID, fingerprint: fingerprint)
        let archive = root.appendingPathComponent("archive", isDirectory: true)
        _ = try BackupService.writeArchive(manifest: manifest, destination: archive) { _ in source }

        let verified = try BackupService.readAndVerifyArchive(at: archive)
        XCTAssertEqual(verified, manifest)

        // عبث بالملف: يجب أن يُرفض التحقق
        let stored = archive.appendingPathComponent("files")
            .appendingPathComponent(manifest.photos[0].storedName)
        try Data([9, 9, 9, 9]).write(to: stored)
        XCTAssertThrowsError(try BackupService.readAndVerifyArchive(at: archive))
    }

    func testBackupRejectsMissingManifest() {
        let empty = FileManager.default.temporaryDirectory
            .appendingPathComponent("wasla-empty-\(UUID().uuidString)")
        XCTAssertThrowsError(try BackupService.readAndVerifyArchive(at: empty))
    }

    // MARK: - فحص أمني: مسارات وعزل جلسات

    func testSanitizedFileNameBlocksTraversal() {
        XCTAssertEqual(BackupService.sanitizedFileName("../../etc/passwd"), "passwd")
        XCTAssertEqual(BackupService.sanitizedFileName("a/b/IMG_1.CR3"), "IMG_1.CR3")
        XCTAssertEqual(BackupService.sanitizedFileName(".."), "_")
        XCTAssertEqual(BackupService.sanitizedFileName(""), "photo")
        XCTAssertEqual(BackupService.sanitizedFileName("IMG_2.CR3"), "IMG_2.CR3")
    }

    func testBackupRejectsTraversalStoredName() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("wasla-trav-\(UUID().uuidString)")
        let archive = root.appendingPathComponent("archive", isDirectory: true)
        try FileManager.default.createDirectory(
            at: archive.appendingPathComponent("files"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        var manifest = makeManifest(photoID: UUID(), fingerprint: "4:abcd")
        manifest.photos[0].storedName = "../escape.CR3"
        try BackupService.encodeManifest(manifest).write(
            to: archive.appendingPathComponent(BackupService.manifestName))
        XCTAssertThrowsError(try BackupService.readAndVerifyArchive(at: archive))
    }

    func testSessionIsolationFilter() {
        let a = UUID(), b = UUID()
        let items: [(String, UUID)] = [("a1", a), ("b1", b), ("a2", a)]
        XCTAssertEqual(SessionLogic.records(items, inSession: a) { $0.1 }.map(\.0), ["a1", "a2"])
        XCTAssertEqual(SessionLogic.records(items, inSession: b) { $0.1 }.map(\.0), ["b1"])
        XCTAssertTrue(SessionLogic.records(items, inSession: UUID()) { $0.1 }.isEmpty)
    }
}
