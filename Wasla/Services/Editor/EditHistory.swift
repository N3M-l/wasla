import Foundation

/// لقطة تعديل واحدة في مكدس التراجع/الإعادة.
struct EditSnapshot: Equatable, Codable, Sendable {
    var edit: EditSettings
    var presetName: String?
}

/// مكدس تاريخ حقيقي لقيم التعديل: كل تغيير مكتمل (انتهاء سحب
/// منزلق، بريست، أوتو، لصق، تصفير، ضربة فرشاة) يدفع الحالة
/// السابقة، والتراجع/الإعادة يبدّلان بينها. فارغ يعني زرًا
/// معطّلًا بصدق. يُحفظ مع الصورة عبر EditHistoryStore فيبقى
/// التراجع متاحًا بعد إغلاق المحرر وإعادة فتحه.
struct EditHistory: Equatable, Codable, Sendable {
    /// حد الذاكرة أثناء الجلسة.
    static let maxEntries = 60
    /// حد ما يُكتب على القرص لكل صورة — أحدث الخطوات فقط.
    static let maxPersistedEntries = 40

    private(set) var past: [EditSnapshot] = []
    private(set) var future: [EditSnapshot] = []
    var canUndo: Bool { !past.isEmpty }
    var canRedo: Bool { !future.isEmpty }
    var isEmpty: Bool { past.isEmpty && future.isEmpty }
    /// عدد خطوات التراجع المتاحة — لعرضه في الواجهة بصدق.
    var undoCount: Int { past.count }

    mutating func record(before: EditSnapshot, current: EditSnapshot) {
        guard before != current else { return }
        past.append(before)
        trimPast(to: Self.maxEntries)
        future = []
    }

    mutating func undo(current: EditSnapshot) -> EditSnapshot? {
        guard let previous = past.popLast() else { return nil }
        future.append(current)
        if future.count > Self.maxEntries {
            future.removeFirst(future.count - Self.maxEntries)
        }
        return previous
    }

    mutating func redo(current: EditSnapshot) -> EditSnapshot? {
        guard let next = future.popLast() else { return nil }
        past.append(current)
        trimPast(to: Self.maxEntries)
        return next
    }

    mutating func reset() {
        past = []
        future = []
    }

    /// نسخة مقصوصة لحد معين من أحدث الخطوات (للحفظ الدائم).
    func trimmed(to limit: Int) -> EditHistory {
        var result = EditHistory()
        result.past = Array(past.suffix(max(0, limit)))
        result.future = Array(future.suffix(max(0, limit)))
        return result
    }

    /// دمج تاريخ محفوظ مع خطوات جلسة بدأت قبل اكتمال تحميله:
    /// المحفوظ أولًا ثم خطوات الجلسة، والإعادة من الجلسة فقط.
    func mergingSession(_ session: EditHistory) -> EditHistory {
        if session.isEmpty { return self }
        var result = EditHistory()
        result.past = Array((past + session.past)
            .suffix(Self.maxEntries))
        result.future = session.future
        return result
    }

    private mutating func trimPast(to limit: Int) {
        if past.count > limit {
            past.removeFirst(past.count - limit)
        }
    }

    // فك متسامح ومقصوص: ملف تاريخ تالف أو متضخم لا يفجر
    // الذاكرة ولا يمنع فتح المحرر.
    init() {}

    init(past: [EditSnapshot], future: [EditSnapshot]) {
        self.past = Array(past.suffix(Self.maxEntries))
        self.future = Array(future.suffix(Self.maxEntries))
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedPast = try container.decodeIfPresent(
            [EditSnapshot].self, forKey: .past) ?? []
        let decodedFuture = try container.decodeIfPresent(
            [EditSnapshot].self, forKey: .future) ?? []
        past = Array(decodedPast.suffix(Self.maxEntries))
        future = Array(decodedFuture.suffix(Self.maxEntries))
    }

    enum CodingKeys: String, CodingKey {
        case past, future
    }
}

/// حفظ تاريخ التحرير دائمًا بجانب الصورة: ملف JSON جانبي
/// بمعرف الصورة داخل Application Support — لا تغيير في مخطط
/// SwiftData، ولا مساس بملف الصورة الأصلي. كتابة ذرية، وحد
/// حجم صريح (تُحذف أقدم الخطوات حتى يدخل الملف في الحد)،
/// ومسح كامل عند طلب المستخدم. ملف تالف أو لصورة أخرى
/// يُتجاهل ويبدأ التاريخ فارغًا بدل خطأ يمنع التحرير.
enum EditHistoryStore {

    /// حد حجم ملف التاريخ الواحد على القرص.
    static let maxFileBytes = 4 * 1024 * 1024

    private struct Envelope: Codable {
        var version: Int
        var photoID: UUID
        var savedAt: Date
        var history: EditHistory
    }

    /// مجلد التخزين الافتراضي داخل Application Support.
    static var defaultDirectory: URL {
        let base = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("Wasla/EditHistory",
                                           isDirectory: true)
    }

    static func fileURL(photoID: UUID,
                        directory: URL = defaultDirectory) -> URL {
        directory.appendingPathComponent(
            "\(photoID.uuidString).json", isDirectory: false)
    }

    /// تحميل تاريخ صورة — nil إن لا ملف أو تالف أو لغيرها.
    static func load(photoID: UUID,
                     directory: URL = defaultDirectory) -> EditHistory? {
        let url = fileURL(photoID: photoID, directory: directory)
        guard let data = try? Data(contentsOf: url),
              data.count <= maxFileBytes * 2,
              let envelope = try? JSONDecoder().decode(
                Envelope.self, from: data),
              envelope.photoID == photoID
        else { return nil }
        return envelope.history.trimmed(to: EditHistory.maxEntries)
    }

    /// حفظ تاريخ صورة ذريًا. تاريخ فارغ يعني حذف الملف —
    /// لا ملفات يتيمة بعد مسح أو تصفير كامل.
    @discardableResult
    static func save(_ history: EditHistory, photoID: UUID,
                     directory: URL = defaultDirectory) -> Bool {
        let url = fileURL(photoID: photoID, directory: directory)
        if history.isEmpty {
            try? FileManager.default.removeItem(at: url)
            return true
        }
        var trimmed = history.trimmed(
            to: EditHistory.maxPersistedEntries)
        // حد حجم فعلي: ضربات فرشاة كبيرة في لقطات كثيرة قد
        // تتجاوزه، فنحذف أقدم خطوة ونعيد الترميز حتى يدخل.
        while true {
            let envelope = Envelope(version: 1, photoID: photoID,
                                    savedAt: Date(), history: trimmed)
            guard let data = try? JSONEncoder().encode(envelope)
            else { return false }
            if data.count <= maxFileBytes {
                do {
                    try FileManager.default.createDirectory(
                        at: directory, withIntermediateDirectories: true)
                    try data.write(to: url, options: [.atomic])
                    return true
                } catch {
                    return false
                }
            }
            if trimmed.past.count > 1 {
                // أقدم خطوة تراجع تخرج أولًا
                trimmed = EditHistory(
                    past: Array(trimmed.past.dropFirst()),
                    future: trimmed.future)
            } else if !trimmed.future.isEmpty {
                // ثم تُسقط الإعادة قبل آخر خطوة تراجع
                trimmed = EditHistory(past: trimmed.past, future: [])
            } else {
                // لقطة واحدة وحدها فوق الحد: لا ملف ناقص بصمت
                try? FileManager.default.removeItem(at: url)
                return false
            }
        }
    }

    /// طابور تسلسلي واحد لكل عمليات التاريخ من الواجهة حتى
    /// لا يسبق حفظ قديم حفظًا أحدث أو يقرأ تحميل قبل كتابة.
    private static let ioQueue = DispatchQueue(
        label: "wasla.edit-history", qos: .utility)

    static func saveAsync(_ history: EditHistory, photoID: UUID) {
        ioQueue.async { save(history, photoID: photoID) }
    }

    // Serialize the whole read/modify/write with editor saves and loads.
    static func appendAsync(before: EditSnapshot, current: EditSnapshot, photoID: UUID) {
        ioQueue.async {
            var history = load(photoID: photoID) ?? EditHistory()
            history.record(before: before, current: current)
            save(history, photoID: photoID)
        }
    }

    static func mergeAsync(_ session: EditHistory, photoID: UUID) {
        ioQueue.async {
            let saved = load(photoID: photoID) ?? EditHistory()
            save(saved.mergingSession(session), photoID: photoID)
        }
    }

    static func clearAsync(photoID: UUID) {
        ioQueue.async { clear(photoID: photoID) }
    }

    static func loadAsync(photoID: UUID) async -> EditHistory? {
        await withCheckedContinuation { continuation in
            ioQueue.async {
                continuation.resume(returning: load(photoID: photoID))
            }
        }
    }

    /// مسح تاريخ صورة بطلب المستخدم — حذف الملف نفسه.
    @discardableResult
    static func clear(photoID: UUID,
                      directory: URL = defaultDirectory) -> Bool {
        let url = fileURL(photoID: photoID, directory: directory)
        guard FileManager.default.fileExists(atPath: url.path)
        else { return true }
        do {
            try FileManager.default.removeItem(at: url)
            return true
        } catch {
            return false
        }
    }
}
