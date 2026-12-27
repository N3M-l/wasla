import Foundation

/// مخزن قوالب التصدير: JSON واحد في Application Support/Wasla/
/// export-templates.json بكتابة ذرية، على نمط PresetStore.
/// الأسماء فريدة دائمًا، والملف التالف لا يُكتب فوقه بصمت،
/// وشعار العلامة المائية محدود الحجم حتى لا ينتفخ المخزن.
enum ExportTemplateStore {

    static var defaultFileURL: URL {
        StorageLayout.root.appendingPathComponent("export-templates.json")
    }

    static let maxNameLength = 80
    /// سقف بيانات شعار واحد داخل قالب (نصف ميغابايت يكفي شعارًا).
    static let maxLogoBytes = 512 * 1024

    private struct Envelope: Codable {
        var version: Int
        var templates: [ExportTemplate]
    }

    private static let formatVersion = 1

    enum StoreError: LocalizedError, Equatable {
        case emptyName
        case nameTooLong
        case notFound
        case duplicateName(String)
        case logoTooLarge
        case corruptStore

        var errorDescription: String? {
            switch self {
            case .emptyName:
                return "اسم القالب فارغ. اكتب اسمًا ثم حاول مجددًا."
            case .nameTooLong:
                return "اسم القالب أطول من \(ExportTemplateStore.maxNameLength) حرفًا. اختصره ثم حاول مجددًا."
            case .notFound:
                return "القالب المطلوب غير موجود. حدّث القائمة ثم حاول مجددًا."
            case .duplicateName(let name):
                return "يوجد قالب آخر باسم «\(name)». اختر اسمًا مختلفًا."
            case .logoTooLarge:
                return "صورة الشعار كبيرة جدًا لحفظها في قالب. اختر شعارًا أصغر."
            case .corruptStore:
                return "ملف قوالب التصدير تالف أو بصيغة غير مفهومة، فلم يُكتب فوقه حتى لا تضيع قوالبك."
            }
        }
    }

    /// قراءة لبدء الواجهة: غائب/تالف يعيد الجاهزة الافتراضية
    /// بدل شاشة فارغة. ابتلاع موثّق هنا فقط؛ التعديل صارم.
    static func load(fileURL: URL = defaultFileURL) -> [ExportTemplate] {
        let stored = (try? loadOrThrow(fileURL: fileURL)) ?? []
        return stored.isEmpty ? ExportTemplate.builtIn : stored
    }

    static func loadOrThrow(
        fileURL: URL = defaultFileURL) throws -> [ExportTemplate] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return []
        }
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch {
            throw WaslaError.fileReadFailed(name: fileURL.lastPathComponent)
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let envelope = try? decoder.decode(Envelope.self, from: data),
           envelope.version == formatVersion {
            return envelope.templates
        }
        throw StoreError.corruptStore
    }

    /// إضافة أو تحديث قالب بمعرّفه، مع اسم فريد وفحص شعار.
    /// يعيد القائمة بعد الحفظ المؤكد على القرص.
    @discardableResult
    static func save(_ template: ExportTemplate,
                     fileURL: URL = defaultFileURL) throws
        -> [ExportTemplate] {
        var clean = template
        clean.name = template.name
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.name.isEmpty else { throw StoreError.emptyName }
        guard clean.name.count <= maxNameLength else {
            throw StoreError.nameTooLong
        }
        if let logo = clean.watermark.logoData,
           logo.count > maxLogoBytes {
            throw StoreError.logoTooLarge
        }
        var templates = try loadOrThrow(fileURL: fileURL)
        if templates.isEmpty {
            templates = ExportTemplate.builtIn
        }
        if let clash = templates.first(where: {
            $0.id != clean.id
                && $0.name.caseInsensitiveCompare(clean.name) == .orderedSame
        }) {
            throw StoreError.duplicateName(clash.name)
        }
        if let index = templates.firstIndex(where: { $0.id == clean.id }) {
            templates[index] = clean
        } else {
            templates.append(clean)
        }
        try write(templates, fileURL: fileURL)
        return templates
    }

    @discardableResult
    static func delete(id: UUID,
                       fileURL: URL = defaultFileURL) throws
        -> [ExportTemplate] {
        var templates = try loadOrThrow(fileURL: fileURL)
        if templates.isEmpty {
            templates = ExportTemplate.builtIn
        }
        guard templates.contains(where: { $0.id == id }) else {
            throw StoreError.notFound
        }
        templates.removeAll { $0.id == id }
        try write(templates, fileURL: fileURL)
        return templates
    }

    private static func write(_ templates: [ExportTemplate],
                              fileURL: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data: Data
        do {
            data = try encoder.encode(
                Envelope(version: formatVersion, templates: templates))
        } catch {
            throw WaslaError.fileWriteFailed(name: fileURL.lastPathComponent)
        }
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true)
            try data.write(to: fileURL, options: [.atomic])
        } catch {
            throw WaslaError.fileWriteFailed(name: fileURL.lastPathComponent)
        }
    }
}
