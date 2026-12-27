import Foundation

/// منطق ضغط المرحلة 10 — نقي وقابل للاختبار دون واجهة:
/// مكتبات 100/500/1000، دفعات بريست/أوتو/نويز/تصدير مع فشل
/// جزئي واستئناف، امتلاء تخزين، ملفات تالفة، أسماء مكررة،
/// وسجل استعادة انهيار. لا يلمس صورًا حقيقية؛ السجلات محاكاة
/// معلنة، والملفات الحقيقية تُفحص ترويساتها فقط.
enum StressLogic {

    struct PhotoRecordSim: Equatable, Identifiable {
        let id: Int
        let fileName: String
        let captureTime: Date
        let iso: Int
        let fingerprint: String
        var rating: Int = 0
        var rejected: Bool = false
    }

    /// توليد مكتبة محاكاة حتمية (بذرة ثابتة) بأحجام الضغط.
    static func simulatedLibrary(count: Int, seed: UInt64 = 42) -> [PhotoRecordSim] {
        var state = seed
        func next() -> UInt64 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return state >> 33
        }
        let isos = [100, 250, 400, 800, 1600, 2500, 3200, 6400, 12800]
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        return (0..<count).map { i in
            PhotoRecordSim(
                id: i,
                fileName: String(format: "AW8I%04d.CR2", i % 10000),
                captureTime: base.addingTimeInterval(Double(next() % 86_400)),
                iso: isos[Int(next() % UInt64(isos.count))],
                fingerprint: String(format: "%016llx", next()),
                rating: Int(next() % 6),
                rejected: next() % 17 == 0)
        }
    }

    /// ترتيب بوقت الالتقاط ثم الاسم — ثابت حتى مع أوقات متساوية.
    static func sortedByCapture(_ items: [PhotoRecordSim]) -> [PhotoRecordSim] {
        items.sorted {
            $0.captureTime != $1.captureTime
                ? $0.captureTime < $1.captureTime
                : $0.fileName < $1.fileName
        }
    }

    /// كشف مكررات بالبصمة: يرجع مجموعات التكرار فقط.
    static func duplicateGroups(_ items: [PhotoRecordSim]) -> [[PhotoRecordSim]] {
        Dictionary(grouping: items, by: \.fingerprint)
            .values.filter { $0.count > 1 }
            .map { $0.sorted { $0.id < $1.id } }
            .sorted { ($0.first?.id ?? 0) < ($1.first?.id ?? 0) }
    }

    /// قوة نويز مقترحة من ISO — نفس فكرة محرك المرحلة 05 بحدود آمنة.
    static func suggestedNoiseStrength(iso: Int) -> Double {
        switch iso {
        case ..<400: return 0
        case ..<800: return 0.15
        case ..<1600: return 0.30
        case ..<3200: return 0.45
        case ..<6400: return 0.60
        default: return 0.75
        }
    }

    enum BatchKind: String, CaseIterable {
        case preset, auto, noise, export
    }

    struct BatchResult: Equatable {
        var succeeded: [Int] = []
        var failed: [Int] = []
        var skipped: [Int] = []
        var total: Int { succeeded.count + failed.count + skipped.count }
    }

    /// خطة دفعة: المرفوض يُتخطى في التصدير فقط، والفشل المحقون
    /// (انقطاع/تلف) لا يوقف البقية، والاستئناف يكمل من حيث وقف.
    static func runBatch(kind: BatchKind,
                         items: [PhotoRecordSim],
                         failingIDs: Set<Int> = [],
                         alreadyDone: Set<Int> = []) -> BatchResult {
        var result = BatchResult()
        for item in items {
            if alreadyDone.contains(item.id) {
                result.succeeded.append(item.id)
                continue
            }
            if kind == .export && item.rejected {
                result.skipped.append(item.id)
            } else if failingIDs.contains(item.id) {
                result.failed.append(item.id)
            } else {
                result.succeeded.append(item.id)
            }
        }
        return result
    }

    /// هل تكفي المساحة الحرة لدفعة؟ احتياطي أمان 5%.
    static func storageFits(freeBytes: Int64, neededBytes: Int64) -> Bool {
        guard neededBytes >= 0 else { return false }
        let reserve = neededBytes / 20
        return freeBytes >= neededBytes + reserve
    }

    /// اسم فريد لا يستبدل موجودًا: name, name-2, name-3...
    static func uniqueName(_ desired: String, existing: Set<String>) -> String {
        guard existing.contains(desired) else { return desired }
        let ns = desired as NSString
        let base = ns.deletingPathExtension
        let ext = ns.pathExtension
        var n = 2
        while true {
            let candidate = ext.isEmpty ? "\(base)-\(n)" : "\(base)-\(n).\(ext)"
            if !existing.contains(candidate) { return candidate }
            n += 1
        }
    }

    /// فحص ترويسة ملف بمحتواه لا امتداده: CR2 (TIFF+CR)،
    /// JPEG، PNG، HEIF. التالف/المبتور يرجع nil.
    static func detectedFormat(header: Data) -> String? {
        let b = [UInt8](header.prefix(16))
        guard b.count >= 4 else { return nil }
        if b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF { return "jpeg" }
        if b.count >= 8, Array(b[0..<8]) == [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A] {
            return "png"
        }
        // TIFF little/big endian + علامة CR2 عند الإزاحة 8
        let tiffLE = b[0] == 0x49 && b[1] == 0x49 && b[2] == 0x2A && b[3] == 0x00
        let tiffBE = b[0] == 0x4D && b[1] == 0x4D && b[2] == 0x00 && b[3] == 0x2A
        if tiffLE || tiffBE {
            if b.count >= 10, b[8] == 0x43, b[9] == 0x52 { return "cr2" }
            return "tiff"
        }
        if b.count >= 12, Array(b[4..<8]) == Array("ftyp".utf8) {
            let brand = String(bytes: b[8..<12], encoding: .ascii) ?? ""
            if ["heic", "heix", "mif1", "heim"].contains(brand) { return "heif" }
            if brand.hasPrefix("crx") { return "cr3" }
        }
        return nil
    }

    /// سجل استعادة انهيار: يُكتب قبل العملية ويُمسح بعد نجاحها؛
    /// عند الإقلاع وجوده يعني عملية لم تكتمل فتُستأنف لا تُفقد.
    struct CrashJournal: Codable, Equatable {
        var operation: String
        var pendingIDs: [Int]
        var completedIDs: [Int]
        var startedAt: Date
    }

    static func encodeJournal(_ journal: CrashJournal) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(journal)
    }

    static func decodeJournal(_ data: Data) -> CrashJournal? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(CrashJournal.self, from: data)
    }

    /// استئناف بعد انقطاع كاميرا/شبكة أو إغلاق أثناء معالجة:
    /// المتبقي = المعلّق ناقص المكتمل، دون تكرار.
    static func resumePending(_ journal: CrashJournal) -> [Int] {
        let done = Set(journal.completedIDs)
        var seen = Set<Int>()
        return journal.pendingIDs.filter { !done.contains($0) && seen.insert($0).inserted }
    }
}
