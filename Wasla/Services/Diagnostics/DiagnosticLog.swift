import Foundation

/// سجل تشخيص دائم داخل التطبيق: أخطاء وأحداث الاتصال والنقل
/// والاستقبال والتصدير والجلسات، حتى يرسل المصور تقريرًا واحدًا
/// بدل وصف المشكلة من الذاكرة. لا تُحفظ كلمات مرور أبدًا:
/// كل نص يمر بمطهّر يحجب بيانات الاعتماد قبل الكتابة على القرص.
enum DiagnosticCategory: String, Codable, CaseIterable, Identifiable, Sendable {
    case connection, transfer, receive, export, session, app
    var id: String { rawValue }
    var arabicName: String {
        switch self {
        case .connection: return "اتصال"
        case .transfer: return "نقل"
        case .receive: return "استقبال"
        case .export: return "تصدير"
        case .session: return "جلسات"
        case .app: return "تطبيق"
        }
    }
}

enum DiagnosticLevel: String, Codable, CaseIterable, Identifiable, Sendable {
    case info, warning, error
    var id: String { rawValue }
    var arabicName: String {
        switch self {
        case .info: return "حدث"
        case .warning: return "تنبيه"
        case .error: return "خطأ"
        }
    }
}

struct DiagnosticEntry: Codable, Identifiable, Equatable, Sendable {
    var id: UUID
    var date: Date
    var category: DiagnosticCategory
    var level: DiagnosticLevel
    /// كاميرا/مصدر بلا أي سر: اسم أو بروتوكول أو عنوان فقط.
    var source: String
    var message: String
    var detail: String
}

/// حجب الأسرار من أي نص قبل حفظه أو تصديره.
enum DiagnosticSanitizer {
    static func sanitize(_ text: String) -> String {
        var result = text
        let patterns: [(String, String)] = [
            // ftp://user:pass@host وكل مخطط مشابه
            (#"([a-zA-Z][a-zA-Z0-9+.-]*://)[^/@\s:]+:[^/@\s]+@"#, "$1•••:•••@"),
            // Authorization: Bearer xxx كاملة قبل النمط العام،
            // وإلا حُجبت كلمة Bearer وبقي التوكن مكشوفًا
            (#"(?i)(authorization)(\s*[:=]\s*)(?:bearer\s+)?\S+"#, "$1$2•••"),
            // password=... / كلمة المرور: ... / token: ...
            (#"(?i)(password|passwd|pwd|pass|token|secret|api[_-]?key|authorization|كلمة المرور|كلمة السر)(\s*[:=]\s*|\s+)\S+"#,
             "$1$2•••"),
            // Bearer xxx
            (#"(?i)bearer\s+\S+"#, "Bearer •••"),
            // PASS أمر FTP خام
            (#"(?im)^PASS\s+\S+"#, "PASS •••"),
        ]
        for (pattern, template) in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern) {
                result = regex.stringByReplacingMatches(
                    in: result,
                    range: NSRange(result.startIndex..., in: result),
                    withTemplate: template)
            }
        }
        // سقف طول لكل حقل حتى لا يتضخم السجل برسالة شاذة
        if result.count > 2000 { result = String(result.prefix(2000)) + "…" }
        return result
    }
}

final class DiagnosticLog: ObservableObject {
    static let shared = DiagnosticLog()

    @Published private(set) var entries: [DiagnosticEntry] = []

    private let directory: URL
    private let maxEntries: Int
    private let maxBytes: Int
    private let lock = NSLock()
    private var storage: [DiagnosticEntry] = []

    private var fileURL: URL {
        directory.appendingPathComponent("diagnostics.json")
    }

    init(directory: URL? = nil, maxEntries: Int = 1000,
         maxBytes: Int = 1_000_000) {
        if let directory {
            self.directory = directory
        } else {
            let base = FileManager.default.urls(
                for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.directory = base.appendingPathComponent(
                "Diagnostics", isDirectory: true)
        }
        self.maxEntries = max(1, maxEntries)
        self.maxBytes = max(1024, maxBytes)
        load()
    }

    // MARK: - تسجيل

    func log(_ category: DiagnosticCategory,
             level: DiagnosticLevel = .error,
             source: String,
             message: String,
             detail: String = "") {
        let entry = DiagnosticEntry(
            id: UUID(), date: Date(), category: category, level: level,
            source: DiagnosticSanitizer.sanitize(source),
            message: DiagnosticSanitizer.sanitize(message),
            detail: DiagnosticSanitizer.sanitize(detail))
        lock.lock()
        storage.append(entry)
        trimLocked()
        persistLocked()
        let snapshot = storage
        lock.unlock()
        DispatchQueue.main.async { [weak self] in
            self?.entries = snapshot
        }
    }

    /// اختصار أخطاء: رسالة عربية + وصف تقني آمن من الخطأ نفسه.
    func logError(_ category: DiagnosticCategory, source: String,
                  message: String, error: Error? = nil) {
        var detail = ""
        if let error {
            detail = "\(type(of: error)): \(error.localizedDescription)"
        }
        log(category, level: .error, source: source,
            message: message, detail: detail)
    }

    func clear() {
        lock.lock()
        storage = []
        try? FileManager.default.removeItem(at: fileURL)
        lock.unlock()
        DispatchQueue.main.async { [weak self] in self?.entries = [] }
    }

    var count: Int {
        lock.lock(); defer { lock.unlock() }
        return storage.count
    }

    // MARK: - تصفية وتقرير

    static func filtered(_ entries: [DiagnosticEntry],
                         category: DiagnosticCategory?,
                         level: DiagnosticLevel?,
                         query: String) -> [DiagnosticEntry] {
        let needle = query.trimmingCharacters(in: .whitespaces)
        return entries.filter { entry in
            if let category, entry.category != category { return false }
            if let level, entry.level != level { return false }
            if !needle.isEmpty,
               !entry.message.localizedCaseInsensitiveContains(needle),
               !entry.source.localizedCaseInsensitiveContains(needle),
               !entry.detail.localizedCaseInsensitiveContains(needle) {
                return false
            }
            return true
        }
    }

    private func appVersionLine() -> String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "وَصلة \(version) (\(build))"
    }

    /// تقرير نصي كامل قابل للإرسال كما هو.
    func reportText(now: Date = Date()) -> String {
        lock.lock(); let snapshot = storage; lock.unlock()
        let formatter = ISO8601DateFormatter()
        var lines: [String] = [
            "تقرير أخطاء وَصلة",
            appVersionLine(),
            "أُنشئ: \(formatter.string(from: now))",
            "عدد السجلات: \(snapshot.count)",
            "ملاحظة: لا كلمات مرور في هذا التقرير — محجوبة قبل الحفظ.",
            String(repeating: "-", count: 48),
        ]
        if snapshot.isEmpty {
            lines.append("لا أخطاء أو أحداث مسجلة.")
        }
        for entry in snapshot {
            lines.append("[\(formatter.string(from: entry.date))] "
                + "\(entry.level.arabicName) · \(entry.category.arabicName) · \(entry.source)")
            lines.append(entry.message)
            if !entry.detail.isEmpty { lines.append("تفاصيل: \(entry.detail)") }
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    func reportJSONData(now: Date = Date()) throws -> Data {
        lock.lock(); let snapshot = storage; lock.unlock()
        struct Report: Codable {
            var app: String
            var generatedAt: Date
            var entryCount: Int
            var entries: [DiagnosticEntry]
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(Report(
            app: appVersionLine(), generatedAt: now,
            entryCount: snapshot.count, entries: snapshot))
    }

    /// ملف تقرير جاهز لمشاركة iOS الأصلية. اسم فريد لا يستبدل.
    func writeReportFile(now: Date = Date()) throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("WaslaDiagnostics", isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true)
        let stamp = ISO8601DateFormatter().string(from: now)
            .replacingOccurrences(of: ":", with: "-")
        let url = UniqueFileName.uniqueURL(
            in: directory, baseName: "wasla-diagnostics-\(stamp)",
            pathExtension: "txt")
        try reportText(now: now).write(
            to: url, atomically: true, encoding: .utf8)
        return url
    }

    // MARK: - حفظ وتدوير

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode(
                [DiagnosticEntry].self, from: data) else { return }
        storage = decoded
        trimLocked()
        entries = storage
    }

    private func trimLocked() {
        if storage.count > maxEntries {
            storage.removeFirst(storage.count - maxEntries)
        }
        // سقف حجم تقريبي: احذف الأقدم حتى يدخل تحت السقف
        while storage.count > 1,
              let data = try? JSONEncoder().encode(storage),
              data.count > maxBytes {
            storage.removeFirst(max(1, storage.count / 10))
        }
    }

    private func persistLocked() {
        do {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(storage)
            try data.write(to: fileURL, options: [.atomic])
            try? FileManager.default.setAttributes(
                [.protectionKey:
                    FileProtectionType.completeUntilFirstUserAuthentication],
                ofItemAtPath: fileURL.path)
        } catch {
            // فشل حفظ السجل لا يكسر التطبيق ولا يُسجَّل بنفسه
            // حتى لا ندخل حلقة؛ يبقى السجل في الذاكرة للجلسة.
        }
    }
}
