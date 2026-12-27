import XCTest
import SwiftData
import UIKit
@testable import Wasla

/// اختبارات ما قبل التسليم (طلب المستخدم 2026-12-27): شاشة
/// التشخيص وسجلها وتطهير الأسرار، استقبال FTP بحلقة محلية
/// حقيقية خادم/عميل، تصدير جماعي، واستعادة جلسة من قرص
/// بعد إغلاق الحاوية وإعادة فتحها — كل ما يمكن برمجيًا،
/// ويبقى على المستخدم اتصال كاميراته الأربع فقط.
final class DiagnosticsIntegrationTests: XCTestCase {

    private func tempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("wasla-diag-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    // MARK: - تطهير الأسرار

    func testSanitizerRedactsEverySecretShape() {
        let cases = [
            "password=hunter2secret",
            "Password: hunter2secret",
            "كلمة المرور: hunter2secret",
            "ftp://wasla:hunter2secret@192.168.1.5:2121/",
            "PASS hunter2secret",
            "Authorization: Bearer hunter2secret",
            "token=hunter2secret",
        ]
        for text in cases {
            let clean = DiagnosticSanitizer.sanitize(text)
            XCTAssertFalse(clean.contains("hunter2secret"),
                           "سر مكشوف في: \(text) ← \(clean)")
            XCTAssertTrue(clean.contains("•••"), clean)
        }
        // نص عادي بلا سر يبقى كما هو
        XCTAssertEqual(
            DiagnosticSanitizer.sanitize("فشل الاتصال بـ EOS R3 على 192.168.1.5"),
            "فشل الاتصال بـ EOS R3 على 192.168.1.5")
    }

    // MARK: - سجل دائم وتدوير وتصفية وتقرير

    func testLogPersistsAcrossInstancesAndNeverStoresSecret() throws {
        let dir = try tempDir()
        let log = DiagnosticLog(directory: dir)
        log.log(.connection, level: .error, source: "EOS R3",
                message: "فشل الاتصال password=hunter2secret",
                detail: "ftp://wasla:hunter2secret@10.0.0.2/")
        log.log(.export, level: .info, source: "تصدير",
                message: "اكتمل تصدير 10 صور")
        XCTAssertEqual(log.count, 2)

        let reopened = DiagnosticLog(directory: dir)
        XCTAssertEqual(reopened.count, 2, "السجل يجب أن يبقى بعد إعادة الفتح")
        let report = reopened.reportText()
        XCTAssertFalse(report.contains("hunter2secret"))
        XCTAssertTrue(report.contains("EOS R3"))
        XCTAssertTrue(report.contains("اكتمل تصدير 10 صور"))

        let json = try reopened.reportJSONData()
        XCTAssertFalse(String(decoding: json, as: UTF8.self)
            .contains("hunter2secret"))
        let parsed = try JSONSerialization.jsonObject(with: json)
            as? [String: Any]
        XCTAssertEqual(parsed?["entryCount"] as? Int, 2)
    }

    func testLogRotationCapsEntriesKeepingNewest() throws {
        let dir = try tempDir()
        let log = DiagnosticLog(directory: dir, maxEntries: 5)
        for index in 0..<12 {
            log.log(.app, level: .info, source: "اختبار",
                    message: "حدث \(index)")
        }
        XCTAssertEqual(log.count, 5)
        let report = log.reportText()
        XCTAssertTrue(report.contains("حدث 11"))
        XCTAssertFalse(report.contains("حدث 0\n"))
    }

    func testLogFilterByCategoryLevelAndQuery() throws {
        let dir = try tempDir()
        let log = DiagnosticLog(directory: dir)
        log.log(.connection, level: .error, source: "R6",
                message: "انقطع الاتصال")
        log.log(.receive, level: .error, source: "FTP",
                message: "رُفض ملف كبير")
        log.log(.receive, level: .info, source: "FTP",
                message: "وصلت صورة")
        // entries تُنشر على الرئيسي؛ نصفّي من التقرير عبر إعادة فتح
        let reopened = DiagnosticLog(directory: dir)
        let all = reopened.entries
        XCTAssertEqual(all.count, 3)
        XCTAssertEqual(DiagnosticLog.filtered(
            all, category: .receive, level: nil, query: "").count, 2)
        XCTAssertEqual(DiagnosticLog.filtered(
            all, category: nil, level: .error, query: "").count, 2)
        XCTAssertEqual(DiagnosticLog.filtered(
            all, category: nil, level: nil, query: "انقطع").count, 1)
        XCTAssertEqual(DiagnosticLog.filtered(
            all, category: .export, level: nil, query: "").count, 0)
    }

    func testLogClearAndReportFile() throws {
        let dir = try tempDir()
        let log = DiagnosticLog(directory: dir)
        log.log(.transfer, level: .error, source: "USB",
                message: "توقف النقل")
        let file = try log.writeReportFile()
        addTeardownBlock { try? FileManager.default.removeItem(at: file) }
        let text = try String(contentsOf: file, encoding: .utf8)
        XCTAssertTrue(text.contains("توقف النقل"))
        XCTAssertTrue(file.lastPathComponent.hasPrefix("wasla-diagnostics-"))
        log.clear()
        XCTAssertEqual(log.count, 0)
        XCTAssertEqual(DiagnosticLog(directory: dir).count, 0,
                       "المسح يجب أن يزيل الملف لا الذاكرة فقط")
        XCTAssertTrue(log.reportText().contains("لا أخطاء"))
    }

    // MARK: - استقبال FTP بحلقة محلية حقيقية

    private func jpegData() -> Data {
        let size = CGSize(width: 640, height: 480)
        let image = UIGraphicsImageRenderer(size: size).image { context in
            UIColor.systemGreen.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
        return image.jpegData(compressionQuality: 0.9)!
    }

    /// خادم الاستقبال نفسه يستقبل ملفًا من عميل TCP خام على
    /// 127.0.0.1: دخول، EPSV، STOR، وصول كامل بالحجم نفسه.
    /// هذا يثبت مسار الاستقبال برمجيًا؛ إرسال الكاميرا الفعلي
    /// يبقى اختبار المستخدم على أجسامه.
    func testFTPReceiveLoopbackEndToEnd() async throws {
        let received = expectation(description: "fileReceived")
        let started = expectation(description: "started")
        let box = EventBox()
        let server = FTPServer(
            configuration: FTPServerConfiguration(
                username: "wasla", password: "loopback-pass-1",
                port: 23212, dataTimeoutSeconds: 10)
        ) { event in
            switch event {
            case .started: started.fulfill()
            case .fileReceived(let file):
                box.file = file
                received.fulfill()
            case .failed(let message): box.failure = message
            default: break
            }
        }
        try server.start()
        defer { server.stop() }
        let startResult = await fulfillment(of: [started], timeout: 10)
        guard startResult == .completed else {
            XCTFail(box.failure ?? "لم يبدأ خادم FTP")
            return
        }

        let control = TCPConnection(host: "127.0.0.1", port: 23212)
        try await control.connect(timeout: 5)
        defer { control.close() }
        let greeting = try await control.receiveLine()
        XCTAssertTrue(greeting.hasPrefix("220"), greeting)
        try await control.send(Data("USER wasla\r\n".utf8))
        XCTAssertTrue(try await control.receiveLine().hasPrefix("331"))
        try await control.send(Data("PASS loopback-pass-1\r\n".utf8))
        XCTAssertTrue(try await control.receiveLine().hasPrefix("230"))
        try await control.send(Data("TYPE I\r\n".utf8))
        _ = try await control.receiveLine()
        try await control.send(Data("EPSV\r\n".utf8))
        let epsv = try await control.receiveLine()
        XCTAssertTrue(epsv.hasPrefix("229"), epsv)
        let dataPort = try XCTUnwrap(
            epsv.split(separator: "|").compactMap { Int($0) }.first)
        try await control.send(Data("STOR LOOP0001.jpg\r\n".utf8))
        let payload = jpegData()
        let data = TCPConnection(host: "127.0.0.1", port: dataPort)
        try await data.connect(timeout: 5)
        let opening = try await control.receiveLine()
        XCTAssertTrue(opening.hasPrefix("150"), opening)
        try await data.send(payload)
        data.closeGracefully()
        let done = try await control.receiveLine()
        XCTAssertTrue(done.hasPrefix("226"), done)
        let receiveResult = await fulfillment(of: [received], timeout: 10)
        guard receiveResult == .completed else {
            XCTFail(box.failure ?? "لم يصل حدث استقبال الملف")
            return
        }
        let file = try XCTUnwrap(box.file, box.failure ?? "لا ملف")
        XCTAssertEqual(file.fileName, "LOOP0001.jpg")
        XCTAssertEqual(file.fileSize, Int64(payload.count))
        let stored = try Data(contentsOf: file.temporaryURL)
        XCTAssertEqual(stored, payload, "الملف المستقبل يجب أن يطابق المرسل بايتًا ببايت")
        try? FileManager.default.removeItem(at: file.temporaryURL)
    }

    func testFTPReceiveLoopbackRejectsWrongPassword() async throws {
        let started = expectation(description: "started")
        let server = FTPServer(
            configuration: FTPServerConfiguration(
                username: "wasla", password: "right-pass-123",
                port: 23213, dataTimeoutSeconds: 10)
        ) { event in
            if case .started = event { started.fulfill() }
        }
        try server.start()
        defer { server.stop() }
        let startResult = await fulfillment(of: [started], timeout: 10)
        guard startResult == .completed else {
            XCTFail("لم يبدأ خادم FTP")
            return
        }
        let control = TCPConnection(host: "127.0.0.1", port: 23213)
        try await control.connect(timeout: 5)
        defer { control.close() }
        _ = try await control.receiveLine()
        try await control.send(Data("USER wasla\r\n".utf8))
        _ = try await control.receiveLine()
        try await control.send(Data("PASS wrong-pass-999\r\n".utf8))
        let reply = try await control.receiveLine()
        XCTAssertTrue(reply.hasPrefix("530"), reply)
    }

    // MARK: - تصدير جماعي واستعادة جلسة من قرص

    func testBatchExportTenPhotosAllVerified() throws {
        let dir = try tempDir()
        var template = ExportTemplate(name: "اختبار جماعي")
        template.format = .jpeg
        template.aspect = .instagram45
        template.maxLongEdge = 800
        let job = ExportEngine.Job(template: template, sessionName: "اختبار")
        for index in 0..<10 {
            var item = PhotoItem(
                fileName: String(format: "BATCH%04d.jpg", index),
                format: "JPG", fileSize: 0, iso: 250 * (index + 1))
            item.previewData = jpegData()
            item.edit.exposure = Double(index) * 0.1 - 0.5
            let outcome = try ExportEngine.exportOne(
                photo: item, sequence: index + 1, job: job, directory: dir)
            XCTAssertEqual(outcome.dimensions?.width, 384)
            XCTAssertEqual(outcome.dimensions?.height, 480)
            XCTAssertGreaterThan(outcome.byteCount, 0)
            XCTAssertTrue(FileManager.default.fileExists(
                atPath: outcome.url.path))
        }
        let files = try FileManager.default.contentsOfDirectory(
            atPath: dir.path)
        XCTAssertEqual(files.count, 10, "لا ملف مفقود ولا مستبدَل")
    }

    @MainActor
    func testSessionRestoresFromDiskAfterContainerReopen() throws {
        let dir = try tempDir()
        let storeURL = dir.appendingPathComponent("wasla.store")
        let schema = Schema([SessionRecord.self, PhotoRecord.self,
                             SavedCameraRecord.self])
        do {
            let config = ModelConfiguration(schema: schema, url: storeURL)
            let container = try ModelContainer(
                for: schema, configurations: [config])
            let context = container.mainContext
            let session = SessionRecord(name: "مباراة الاستعادة")
            session.teamA = "الأنوار"
            context.insert(session)
            var edit = EditSettings()
            edit.exposure = 0.7
            edit.noiseReduction = 42
            let photo = PhotoRecord(
                sessionID: session.id, fileName: "AW8I9413.CR2",
                format: "CR2", fileSize: 30_000_000, iso: 6400,
                fingerprint: "30000000:abc",
                relativePath: "Sessions/x/Originals/AW8I9413.CR2",
                editJSON: try JSONEncoder().encode(edit),
                isStarred: true, rating: 5)
            context.insert(photo)
            try context.save()
        }
        // حاوية جديدة على الملف نفسه = إغلاق التطبيق وإعادة فتحه
        let config = ModelConfiguration(schema: schema, url: storeURL)
        let container = try ModelContainer(
            for: schema, configurations: [config])
        let context = container.mainContext
        let sessions = try context.fetch(FetchDescriptor<SessionRecord>())
        XCTAssertEqual(sessions.count, 1)
        XCTAssertEqual(sessions.first?.name, "مباراة الاستعادة")
        XCTAssertEqual(sessions.first?.teamA, "الأنوار")
        let photos = try context.fetch(FetchDescriptor<PhotoRecord>())
        XCTAssertEqual(photos.count, 1)
        XCTAssertEqual(photos.first?.iso, 6400)
        XCTAssertEqual(photos.first?.rating, 5)
        XCTAssertEqual(photos.first?.edit.exposure ?? 0, 0.7,
                       accuracy: 0.001)
        XCTAssertEqual(photos.first?.edit.noiseReduction ?? 0, 42,
                       accuracy: 0.001)
    }
}

/// صندوق أحداث آمن للخيوط لاختبار حلقة FTP.
private final class EventBox: @unchecked Sendable {
    private let lock = NSLock()
    private var _file: FTPReceivedFile?
    private var _failure: String?
    var file: FTPReceivedFile? {
        get { lock.lock(); defer { lock.unlock() }; return _file }
        set { lock.lock(); _file = newValue; lock.unlock() }
    }
    var failure: String? {
        get { lock.lock(); defer { lock.unlock() }; return _failure }
        set { lock.lock(); _failure = newValue; lock.unlock() }
    }
}
