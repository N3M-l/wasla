import Foundation

/// بريست أنشأه المستخدم أو استورده — وصفة تعديل باسم، تُحفظ محليًا.
struct UserPreset: Identifiable, Equatable, Codable, Sendable {
    var id: UUID
    var name: String
    var edit: EditSettings
    var createdAt: Date

    init(id: UUID = UUID(), name: String, edit: EditSettings,
         createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.edit = edit
        self.createdAt = createdAt
    }

    enum CodingKeys: String, CodingKey {
        case id, name, edit, createdAt
    }
}

extension UserPreset {
    /// فك متسامح في الهوية فقط: ملف مستورد بلا id/createdAt يأخذ
    /// قيمًا جديدة، لكن الاسم والتعديل إلزاميان ويفشل الفك بدونهما.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try container.decode(String.self, forKey: .name)
        edit = try container.decode(EditSettings.self, forKey: .edit)
        createdAt = try container.decodeIfPresent(Date.self,
                                                  forKey: .createdAt)
            ?? Date()
    }
}

/// أخطاء مخزن البريستات التي لا يغطيها WaslaError — كلها عربية للمستخدم.
enum PresetStoreError: LocalizedError, Equatable, Sendable {
    case emptyName
    case nameTooLong
    case presetNotFound
    case duplicateID
    case duplicateName(String)
    case corruptStore(name: String)

    var errorDescription: String? {
        switch self {
        case .emptyName:
            return "اسم البريست فارغ. اكتب اسمًا ثم حاول مجددًا."
        case .nameTooLong:
            return "اسم البريست أطول من \(PresetStore.maxNameLength) حرفًا. اختصره ثم حاول مجددًا."
        case .presetNotFound:
            return "البريست المطلوب غير موجود في قائمتك. حدّث القائمة ثم حاول مجددًا."
        case .duplicateID:
            return "توجد بريستات بمعرّف مكرر، فلم يُحفظ شيء حتى لا تختلط القائمة."
        case .duplicateName(let name):
            return "يوجد بريست آخر باسم «\(name)». اختر اسمًا مختلفًا."
        case .corruptStore(let name):
            return "ملف البريستات «\(name)» تالف أو بصيغة غير مفهومة، فلم يُكتب فوقه حتى لا تضيع بريستاتك."
        }
    }
}

/// مخزن بريستات المستخدم: JSON واحد في Application Support/Wasla/presets.json
/// بكتابة ذرية. الأسماء فريدة دائمًا (لاحقة رقمية عند الإضافة/إعادة التسمية)،
/// والأخطاء تُرمى ولا تُبتلع — الاستثناء الوحيد الموثّق هو load() لبدء الواجهة.
enum PresetStore {

    /// المسار الافتراضي: Application Support/Wasla/presets.json
    /// (نفس جذر StorageLayout حتى لا تتفرق ملفات التطبيق).
    static var defaultFileURL: URL {
        StorageLayout.root.appendingPathComponent("presets.json")
    }

    private struct StoreEnvelope: Codable {
        var version: Int
        var presets: [UserPreset]
    }

    private struct ExportEnvelope: Codable {
        var format: String
        var version: Int
        var preset: UserPreset
    }

    private static let exportFormat = "wasla-preset"
    private static let formatVersion = 1
    /// سقف حجم ملف مستورد — بريست واحد لا يقترب من هذا أبدًا.
    private static let maxImportBytes = 1_048_576
    static let maxNameLength = 80
    static let maxCurvePoints = 64

    // MARK: - القراءة والكتابة

    /// قراءة لبدء الواجهة: ملف غائب أو تالف يعيد قائمة فارغة بدل
    /// إسقاط الشاشة. هذا ابتلاع مقصود وموثّق هنا فقط؛ كل عملية
    /// تعديل (add/delete/rename/save) تقرأ عبر loadOrThrow فلا
    /// تكتب فوق ملف تالف بصمت أبدًا.
    static func load(fileURL: URL = defaultFileURL) -> [UserPreset] {
        (try? loadOrThrow(fileURL: fileURL)) ?? []
    }

    /// قراءة صارمة: الغائب قائمة فارغة، والتالف خطأ يُرمى.
    static func loadOrThrow(fileURL: URL = defaultFileURL) throws -> [UserPreset] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return []
        }
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch {
            throw WaslaError.fileReadFailed(name: fileURL.lastPathComponent)
        }
        let decoder = makeDecoder()
        if let envelope = try? decoder.decode(StoreEnvelope.self, from: data),
           envelope.version == formatVersion {
            return envelope.presets
        }
        // توافق رجعي: مصفوفة عارية بلا غلاف إصدار.
        if let bare = try? decoder.decode([UserPreset].self, from: data) {
            return bare
        }
        throw PresetStoreError.corruptStore(name: fileURL.lastPathComponent)
    }

    /// حفظ القائمة كاملة بكتابة ذرية. التعديلات تُقصّ لمدياتها،
    /// لكن تكرار الاسم أو المعرّف خطأ يُرمى بدل إعادة تسمية صامتة
    /// تجعل ما على القرص مختلفًا عما تعرضه الواجهة.
    static func save(_ presets: [UserPreset],
                     fileURL: URL = defaultFileURL) throws {
        var seenIDs = Set<UUID>()
        var seenNames = Set<String>()
        var cleaned: [UserPreset] = []
        cleaned.reserveCapacity(presets.count)
        for var preset in presets {
            preset.name = preset.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !preset.name.isEmpty else { throw PresetStoreError.emptyName }
            guard preset.name.count <= maxNameLength else {
                throw PresetStoreError.nameTooLong
            }
            guard seenIDs.insert(preset.id).inserted else {
                throw PresetStoreError.duplicateID
            }
            guard seenNames.insert(nameKey(preset.name)).inserted else {
                throw PresetStoreError.duplicateName(preset.name)
            }
            preset.edit = clamp(preset.edit)
            cleaned.append(preset)
        }
        let envelope = StoreEnvelope(version: formatVersion, presets: cleaned)
        let data: Data
        do {
            data = try makeEncoder().encode(envelope)
        } catch {
            throw WaslaError.fileWriteFailed(name: fileURL.lastPathComponent)
        }
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true)
            try data.write(to: fileURL, options: [
                .atomic,
                .completeFileProtectionUntilFirstUserAuthentication,
            ])
        } catch {
            throw WaslaError.fileWriteFailed(name: fileURL.lastPathComponent)
        }
    }

    // MARK: - عمليات القائمة

    /// إضافة بريست جديد باسم فريد: إن كان الاسم مأخوذًا أُلحقت
    /// لاحقة رقمية («ليلي 2»، «ليلي 3»...) بدل رفض الإضافة.
    @discardableResult
    static func add(name: String, edit: EditSettings,
                    fileURL: URL = defaultFileURL) throws -> UserPreset {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw PresetStoreError.emptyName }
        var presets = try loadOrThrow(fileURL: fileURL)
        let preset = UserPreset(
            name: uniqueName(trimmed, among: presets),
            edit: clamp(edit))
        presets.append(preset)
        try save(presets, fileURL: fileURL)
        return preset
    }

    static func delete(id: UUID,
                       fileURL: URL = defaultFileURL) throws {
        var presets = try loadOrThrow(fileURL: fileURL)
        guard let index = presets.firstIndex(where: { $0.id == id }) else {
            throw PresetStoreError.presetNotFound
        }
        presets.remove(at: index)
        try save(presets, fileURL: fileURL)
    }

    /// إعادة تسمية مع الحفاظ على فرادة الاسم بلاحقة رقمية عند التعارض
    /// مع بريست آخر. إعادة التسمية لنفس الاسم الحالي تبقيه كما هو.
    @discardableResult
    static func rename(id: UUID, to newName: String,
                       fileURL: URL = defaultFileURL) throws -> UserPreset {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw PresetStoreError.emptyName }
        var presets = try loadOrThrow(fileURL: fileURL)
        guard let index = presets.firstIndex(where: { $0.id == id }) else {
            throw PresetStoreError.presetNotFound
        }
        let others = presets.filter { $0.id != id }
        presets[index].name = uniqueName(trimmed, among: others)
        try save(presets, fileURL: fileURL)
        return presets[index]
    }

    /// أول اسم متاح: الاسم نفسه، ثم «الاسم 2»، «الاسم 3»...
    /// إن انتهى الاسم برقم أصلًا («ليلي 2» مأخوذ) زاد الرقم نفسه
    /// («ليلي 3») بدل تكديس لاحقة فوق لاحقة.
    static func uniqueName(_ desired: String, among presets: [UserPreset]) -> String {
        let taken = Set(presets.map { nameKey($0.name) })
        let base = String(desired.prefix(maxNameLength))
        if !taken.contains(nameKey(base)) { return base }
        var stem = base
        var counter = 2
        if let split = base.lastIndex(of: " "),
           let number = Int(base[base.index(after: split)...]), number >= 2 {
            stem = String(base[..<split])
            counter = number + 1
        }
        stem = String(stem.prefix(maxNameLength - 4))
        while true {
            let candidate = "\(stem) \(counter)"
            if !taken.contains(nameKey(candidate)) { return candidate }
            counter += 1
        }
    }

    private static func nameKey(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    // MARK: - التصدير والاستيراد

    /// تصدير بريست واحد ملف JSON بغلاف إصدار صريح
    /// {format: "wasla-preset", version: 1, preset: {...}}.
    /// التعديل يُقصّ قبل التصدير حتى يكون الملف قابلًا للاستيراد دائمًا.
    static func exportData(_ preset: UserPreset) throws -> Data {
        var copy = preset
        copy.name = copy.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !copy.name.isEmpty else { throw PresetStoreError.emptyName }
        copy.edit = clamp(copy.edit)
        let envelope = ExportEnvelope(format: exportFormat,
                                      version: formatVersion,
                                      preset: copy)
        do {
            return try makeEncoder().encode(envelope)
        } catch {
            throw WaslaError.exportFailed(name: copy.name)
        }
    }

    /// استيراد بريست من بيانات JSON (غلاف التصدير أو كائن بريست عارٍ)
    /// بتحقق صارم: حقول مجهولة تُرفض، الأنواع الخاطئة تُرفض، والقيم
    /// خارج مدياتها المعروفة تُرفض برسالة تسمّي الحقل والمدى — لا قصّ
    /// صامت هنا حتى لا يتغير معنى بريست مستورد دون علم صاحبه.
    /// الحقول الغائبة من التعديل تأخذ افتراضيات EditSettings (توافق
    /// مع وصفات أقدم). النتيجة لا تُحفظ تلقائيًا؛ مرّرها إلى add أو
    /// استخدم importAndAdd. المعرّف جديد دائمًا حتى لا يصطدم
    /// استيراد الملف نفسه مرتين بمعرّف مكرر.
    static func importPreset(data: Data) throws -> UserPreset {
        guard data.count <= maxImportBytes else {
            throw WaslaError.importFailed(
                reason: "حجم الملف أكبر من حد بريست واحد (\(maxImportBytes / 1024) كيلوبايت).")
        }
        let root: Any
        do {
            root = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw WaslaError.importFailed(reason: "الملف ليس JSON صالحًا.")
        }
        guard let object = root as? [String: Any] else {
            throw WaslaError.importFailed(
                reason: "محتوى الملف ليس كائن بريست واحدًا.")
        }
        let presetObject: [String: Any]
        if object["format"] != nil || object["preset"] != nil {
            try requireKeys(object, allowed: ["format", "version", "preset"],
                            context: "غلاف الملف")
            guard (object["format"] as? String) == exportFormat else {
                throw WaslaError.importFailed(
                    reason: "صيغة الملف ليست صيغة بريست وَصلة.")
            }
            guard let version = number(object["version"]), version == Double(formatVersion) else {
                throw WaslaError.importFailed(
                    reason: "إصدار صيغة البريست غير مدعوم في هذا الإصدار من التطبيق.")
            }
            guard let inner = object["preset"] as? [String: Any] else {
                throw WaslaError.importFailed(reason: "لا يوجد بريست داخل الملف.")
            }
            presetObject = inner
        } else {
            presetObject = object
        }
        try validatePresetObject(presetObject)

        // فك الترميز من الكائن المُتحقق منه نفسه، لا من البيانات الخام،
        // حتى لا يتسلل حقل لم يمر بالتحقق.
        let presetData: Data
        do {
            presetData = try JSONSerialization.data(withJSONObject: presetObject)
        } catch {
            throw WaslaError.importFailed(reason: "تعذّرت إعادة قراءة البريست.")
        }
        var preset: UserPreset
        do {
            preset = try makeDecoder().decode(UserPreset.self, from: presetData)
        } catch {
            throw WaslaError.importFailed(
                reason: "حقول البريست ناقصة أو بأنواع غير متوقعة.")
        }
        preset.name = preset.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !preset.name.isEmpty, preset.name.count <= maxNameLength else {
            throw WaslaError.importFailed(
                reason: "اسم البريست فارغ أو أطول من \(maxNameLength) حرفًا.")
        }
        try validate(preset.edit)
        preset.id = UUID()
        return preset
    }

    /// استيراد ثم إضافة للقائمة باسم فريد، وإرجاع المحفوظ فعلًا.
    @discardableResult
    static func importAndAdd(data: Data,
                             fileURL: URL = defaultFileURL) throws -> UserPreset {
        let imported = try importPreset(data: data)
        return try add(name: imported.name, edit: imported.edit,
                       fileURL: fileURL)
    }

    // MARK: - القصّ والتحقق من المديات

    /// قصّ كل حقل لمداه المعروف من تعليقات EditSettings:
    /// exposure ‏-3...+3، temperature إزاحة -2000...+2000،
    /// straighten ‏-15...+15، الحدة والنويز 0...100، والباقي
    /// -100...+100 (whites/blacks بلا تعليق في النموذج فعوملا
    /// كعائلة contrast). القيمة غير المنتهية (NaN/∞) تعود
    /// لافتراضي الحقل بدل أن تنتشر في الوصفة.
    static func clamp(_ edit: EditSettings) -> EditSettings {
        var result = edit
        result.exposure = clamped(edit.exposure, -3...3, fallback: 0)
        result.contrast = clamped(edit.contrast, -100...100, fallback: 0)
        result.highlights = clamped(edit.highlights, -100...100, fallback: 0)
        result.shadows = clamped(edit.shadows, -100...100, fallback: 0)
        result.whites = clamped(edit.whites, -100...100, fallback: 0)
        result.blacks = clamped(edit.blacks, -100...100, fallback: 0)
        result.temperature = clamped(edit.temperature, -2000...2000, fallback: 0)
        result.tint = clamped(edit.tint, -100...100, fallback: 0)
        result.vibrance = clamped(edit.vibrance, -100...100, fallback: 0)
        result.saturation = clamped(edit.saturation, -100...100, fallback: 0)
        result.clarity = clamped(edit.clarity, -100...100, fallback: 0)
        result.dehaze = clamped(edit.dehaze, -100...100, fallback: 0)
        result.sharpness = clamped(edit.sharpness, 0...100, fallback: 0)
        result.noiseReduction = clamped(edit.noiseReduction, 0...100, fallback: 0)
        result.straighten = clamped(edit.straighten, -15...15, fallback: 0)
        result.colorNoiseReduction = clamped(edit.colorNoiseReduction, 0...100, fallback: 0)
        result.noiseDetail = clamped(edit.noiseDetail, 0...100, fallback: 50)
        result.texture = clamped(edit.texture, -100...100, fallback: 0)
        result.vignette = clamped(edit.vignette, -100...100, fallback: 0)
        result.chromaticAberration = clamped(edit.chromaticAberration, 0...100, fallback: 0)

        for (channelName, _) in HSLAdjustments.channelCenters {
            var channel = result.hsl.channel(named: channelName)
            channel.hue = clamped(channel.hue, -100...100, fallback: 0)
            channel.saturation = clamped(channel.saturation, -100...100, fallback: 0)
            channel.luminance = clamped(channel.luminance, -100...100, fallback: 0)
            result.hsl.setChannel(channel, named: channelName)
        }

        result.grading.shadows = clampedWheel(edit.grading.shadows)
        result.grading.midtones = clampedWheel(edit.grading.midtones)
        result.grading.highlights = clampedWheel(edit.grading.highlights)
        result.grading.balance = clamped(edit.grading.balance, -100...100, fallback: 0)

        result.curvePoints = clampedCurve(edit.curvePoints)
        result.crop = clampedCrop(edit.crop)
        result.masks = AdjustmentMask.sanitizedList(edit.masks)
        return result
    }

    /// تحقق صارم يرمي عند أول قيمة خارج مداها — للاستيراد، حيث
    /// القصّ الصامت يغيّر معنى البريست. نفس مديات clamp تمامًا.
    static func validate(_ edit: EditSettings) throws {
        func check(_ value: Double, _ range: ClosedRange<Double>,
                   _ field: String) throws {
            guard value.isFinite, range.contains(value) else {
                throw WaslaError.importFailed(
                    reason: "قيمة \(field) (\(value)) خارج المدى المسموح \(range.lowerBound)...\(range.upperBound).")
            }
        }
        try check(edit.exposure, -3...3, "exposure")
        try check(edit.contrast, -100...100, "contrast")
        try check(edit.highlights, -100...100, "highlights")
        try check(edit.shadows, -100...100, "shadows")
        try check(edit.whites, -100...100, "whites")
        try check(edit.blacks, -100...100, "blacks")
        try check(edit.temperature, -2000...2000, "temperature")
        try check(edit.tint, -100...100, "tint")
        try check(edit.vibrance, -100...100, "vibrance")
        try check(edit.saturation, -100...100, "saturation")
        try check(edit.clarity, -100...100, "clarity")
        try check(edit.dehaze, -100...100, "dehaze")
        try check(edit.sharpness, 0...100, "sharpness")
        try check(edit.noiseReduction, 0...100, "noiseReduction")
        try check(edit.straighten, -15...15, "straighten")
        try check(edit.colorNoiseReduction, 0...100, "colorNoiseReduction")
        try check(edit.noiseDetail, 0...100, "noiseDetail")
        try check(edit.texture, -100...100, "texture")
        try check(edit.vignette, -100...100, "vignette")
        try check(edit.chromaticAberration, 0...100, "chromaticAberration")
        for (channelName, _) in HSLAdjustments.channelCenters {
            let channel = edit.hsl.channel(named: channelName)
            try check(channel.hue, -100...100, "hsl.\(channelName).hue")
            try check(channel.saturation, -100...100, "hsl.\(channelName).saturation")
            try check(channel.luminance, -100...100, "hsl.\(channelName).luminance")
        }
        for (wheelName, wheel) in [("shadows", edit.grading.shadows),
                                   ("midtones", edit.grading.midtones),
                                   ("highlights", edit.grading.highlights)] {
            try check(wheel.hue, 0...360, "grading.\(wheelName).hue")
            try check(wheel.strength, 0...100, "grading.\(wheelName).strength")
        }
        try check(edit.grading.balance, -100...100, "grading.balance")

        guard edit.curvePoints.count >= 2,
              edit.curvePoints.count <= maxCurvePoints else {
            throw WaslaError.importFailed(
                reason: "منحنى الدرجات يجب أن يحمل بين نقطتين و\(maxCurvePoints) نقطة.")
        }
        var previousX = -Double.infinity
        for point in edit.curvePoints {
            try check(point.x, 0...1, "curvePoints.x")
            try check(point.y, 0...1, "curvePoints.y")
            guard point.x > previousX else {
                throw WaslaError.importFailed(
                    reason: "نقاط منحنى الدرجات غير مرتبة تصاعديًا على محور x أو فيها x مكرر.")
            }
            previousX = point.x
        }

        let crop = edit.crop
        try check(crop.x, 0...1, "crop.x")
        try check(crop.y, 0...1, "crop.y")
        try check(crop.width, 0.01...1, "crop.width")
        try check(crop.height, 0.01...1, "crop.height")
        guard crop.x + crop.width <= 1.000_001,
              crop.y + crop.height <= 1.000_001 else {
            throw WaslaError.importFailed(
                reason: "مستطيل القص يتجاوز حدود الصورة.")
        }
        guard (0...3).contains(crop.quarterTurns) else {
            throw WaslaError.importFailed(
                reason: "قيمة crop.quarterTurns (\(crop.quarterTurns)) خارج المدى 0...3.")
        }
        guard !crop.aspectName.trimmingCharacters(in: .whitespaces).isEmpty,
              crop.aspectName.count <= 40 else {
            throw WaslaError.importFailed(
                reason: "اسم نسبة القص فارغ أو طويل جدًا.")
        }

        guard edit.masks.count <= AdjustmentMask.maxMasksPerPhoto else {
            throw WaslaError.importFailed(
                reason: "عدد الأقنعة يتجاوز الحد \(AdjustmentMask.maxMasksPerPhoto).")
        }
        for mask in edit.masks {
            try check(mask.adjustments.exposure, -2...2,
                      "masks.exposure")
            try check(mask.adjustments.shadows, -100...100,
                      "masks.shadows")
            try check(mask.adjustments.clarity, -100...100,
                      "masks.clarity")
            try check(mask.adjustments.saturation, -100...100,
                      "masks.saturation")
            try check(mask.adjustments.noiseReduction, 0...100,
                      "masks.noiseReduction")
            guard mask.brushPointCount
                    <= AdjustmentMask.maxBrushPointsPerMask else {
                throw WaslaError.importFailed(
                    reason: "نقاط فرشاة قناع تتجاوز الحد المسموح.")
            }
        }
    }

    private static func clamped(_ value: Double,
                                _ range: ClosedRange<Double>,
                                fallback: Double) -> Double {
        guard value.isFinite else { return fallback }
        return min(max(value, range.lowerBound), range.upperBound)
    }

    private static func clampedWheel(_ wheel: GradeWheel) -> GradeWheel {
        GradeWheel(hue: clamped(wheel.hue, 0...360, fallback: 0),
                   strength: clamped(wheel.strength, 0...100, fallback: 0))
    }

    /// منحنى مقصوص: نقاط منتهية فقط، x/y داخل 0...1، مرتبة بـx
    /// بلا تكرار (الأولى تبقى)، وسقف maxCurvePoints بعينة منتظمة
    /// تشمل الطرفين. أقل من نقطتين صالحتين يعني منحنى الهوية.
    private static func clampedCurve(_ points: [CurvePoint]) -> [CurvePoint] {
        var seenX = Set<Double>()
        var cleaned: [CurvePoint] = []
        for point in points.sorted(by: { $0.x < $1.x })
        where point.x.isFinite && point.y.isFinite {
            let x = clamped(point.x, 0...1, fallback: 0)
            guard seenX.insert(x).inserted else { continue }
            cleaned.append(CurvePoint(
                x: x, y: clamped(point.y, 0...1, fallback: x)))
        }
        guard cleaned.count >= 2 else { return CurvePoint.identity }
        guard cleaned.count > maxCurvePoints else { return cleaned }
        var sampled: [CurvePoint] = []
        for index in 0..<maxCurvePoints {
            let source = index * (cleaned.count - 1) / (maxCurvePoints - 1)
            sampled.append(cleaned[source])
        }
        return sampled
    }

    /// قصّ مقصوص داخل الإطار: الحجم 0.01...1 والموضع لا يدفع
    /// المستطيل خارج الصورة. quarterTurns يلفّ modulo 4 بدل القصّ
    /// لأن 4 أرباع هي صفر بعينه.
    private static func clampedCrop(_ crop: CropSettings) -> CropSettings {
        var result = crop
        result.width = clamped(crop.width, 0.01...1, fallback: 1)
        result.height = clamped(crop.height, 0.01...1, fallback: 1)
        result.x = clamped(crop.x, 0...(1 - result.width), fallback: 0)
        result.y = clamped(crop.y, 0...(1 - result.height), fallback: 0)
        result.quarterTurns = ((crop.quarterTurns % 4) + 4) % 4
        let aspect = crop.aspectName.trimmingCharacters(in: .whitespaces)
        result.aspectName = aspect.isEmpty ? "حر" : String(aspect.prefix(40))
        return result
    }

    // MARK: - تحقق بنية JSON المستورد

    private static let editKeys: Set<String> = [
        "exposure", "contrast", "highlights", "shadows", "whites", "blacks",
        "temperature", "tint", "vibrance", "saturation", "clarity", "dehaze",
        "sharpness", "noiseReduction", "straighten",
        "colorNoiseReduction", "noiseDetail", "noiseMode",
        "texture", "vignette", "hsl", "grading", "curvePoints", "crop",
        "lensCorrection", "chromaticAberration",
        "maskEnabled", "maskInverted", "maskExposure", "maskShadows",
        "maskClarity", "maskBackgroundNoise", "masks",
        "aiNoiseEnabled", "aiNoiseStrength",
    ]

    private static func validatePresetObject(_ object: [String: Any]) throws {
        try requireKeys(object, allowed: ["id", "name", "edit", "createdAt"],
                        context: "البريست")
        guard object["name"] is String else {
            throw WaslaError.importFailed(reason: "اسم البريست مفقود أو ليس نصًا.")
        }
        if let id = object["id"] {
            guard let text = id as? String, UUID(uuidString: text) != nil else {
                throw WaslaError.importFailed(reason: "معرّف البريست ليس UUID صالحًا.")
            }
        }
        if let createdAt = object["createdAt"], !(createdAt is String) {
            throw WaslaError.importFailed(
                reason: "تاريخ إنشاء البريست يجب أن يكون نص ISO8601.")
        }
        guard let edit = object["edit"] as? [String: Any] else {
            throw WaslaError.importFailed(
                reason: "إعدادات التعديل مفقودة أو ليست كائنًا.")
        }
        try requireKeys(edit, allowed: editKeys, context: "إعدادات التعديل")
        for (key, value) in edit {
            switch key {
            case "hsl":
                guard let hsl = value as? [String: Any] else {
                    throw WaslaError.importFailed(reason: "حقل hsl ليس كائنًا.")
                }
                let channels = Set(HSLAdjustments.channelCenters.map(\.name))
                try requireKeys(hsl, allowed: channels, context: "hsl")
                for (channel, channelValue) in hsl {
                    guard let dict = channelValue as? [String: Any] else {
                        throw WaslaError.importFailed(
                            reason: "قناة hsl.\(channel) ليست كائنًا.")
                    }
                    try requireKeys(dict,
                                    allowed: ["hue", "saturation", "luminance"],
                                    context: "hsl.\(channel)")
                    try requireNumbers(dict, context: "hsl.\(channel)")
                }
            case "grading":
                guard let grading = value as? [String: Any] else {
                    throw WaslaError.importFailed(reason: "حقل grading ليس كائنًا.")
                }
                try requireKeys(grading,
                                allowed: ["shadows", "midtones", "highlights", "balance"],
                                context: "grading")
                for (wheel, wheelValue) in grading where wheel != "balance" {
                    guard let dict = wheelValue as? [String: Any] else {
                        throw WaslaError.importFailed(
                            reason: "عجلة grading.\(wheel) ليست كائنًا.")
                    }
                    try requireKeys(dict, allowed: ["hue", "strength"],
                                    context: "grading.\(wheel)")
                    try requireNumbers(dict, context: "grading.\(wheel)")
                }
                if let balance = grading["balance"], number(balance) == nil {
                    throw WaslaError.importFailed(
                        reason: "قيمة grading.balance ليست رقمًا.")
                }
            case "curvePoints":
                guard let points = value as? [Any] else {
                    throw WaslaError.importFailed(
                        reason: "حقل curvePoints ليس قائمة نقاط.")
                }
                for point in points {
                    guard let dict = point as? [String: Any] else {
                        throw WaslaError.importFailed(
                            reason: "نقطة منحنى ليست كائن x/y.")
                    }
                    try requireKeys(dict, allowed: ["x", "y"],
                                    context: "نقطة المنحنى")
                    guard number(dict["x"]) != nil, number(dict["y"]) != nil else {
                        throw WaslaError.importFailed(
                            reason: "نقطة منحنى بلا x وy رقميين.")
                    }
                }
            case "crop":
                guard let crop = value as? [String: Any] else {
                    throw WaslaError.importFailed(reason: "حقل crop ليس كائنًا.")
                }
                try requireKeys(crop,
                                allowed: ["x", "y", "width", "height",
                                          "quarterTurns", "flipHorizontal",
                                          "flipVertical", "aspectName"],
                                context: "crop")
                for numeric in ["x", "y", "width", "height", "quarterTurns"] {
                    if let field = crop[numeric], number(field) == nil {
                        throw WaslaError.importFailed(
                            reason: "قيمة crop.\(numeric) ليست رقمًا.")
                    }
                }
                for flag in ["flipHorizontal", "flipVertical"] {
                    if let field = crop[flag], !isBool(field) {
                        throw WaslaError.importFailed(
                            reason: "قيمة crop.\(flag) ليست منطقية.")
                    }
                }
                if let aspect = crop["aspectName"], !(aspect is String) {
                    throw WaslaError.importFailed(
                        reason: "قيمة crop.aspectName ليست نصًا.")
                }
            case "noiseMode":
                guard let mode = value as? String,
                      NoiseMode(rawValue: mode) != nil else {
                    throw WaslaError.importFailed(
                        reason: "قيمة noiseMode غير معروفة.")
                }
            case "masks":
                guard let masks = value as? [Any],
                      masks.allSatisfy({ $0 is [String: Any] }) else {
                    throw WaslaError.importFailed(
                        reason: "حقل masks ليس قائمة أقنعة.")
                }
            case "lensCorrection", "maskEnabled", "maskInverted",
                 "aiNoiseEnabled":
                guard isBool(value) else {
                    throw WaslaError.importFailed(
                        reason: "قيمة \(key) ليست منطقية.")
                }
            default:
                guard number(value) != nil else {
                    throw WaslaError.importFailed(
                        reason: "قيمة \(key) ليست رقمًا.")
                }
            }
        }
    }

    private static func requireKeys(_ object: [String: Any],
                                    allowed: Set<String>,
                                    context: String) throws {
        let unknown = Set(object.keys).subtracting(allowed).sorted()
        guard unknown.isEmpty else {
            throw WaslaError.importFailed(
                reason: "حقول غير معروفة في \(context): \(unknown.joined(separator: "، ")).")
        }
    }

    private static func requireNumbers(_ object: [String: Any],
                                       context: String) throws {
        for (key, value) in object where number(value) == nil {
            throw WaslaError.importFailed(
                reason: "قيمة \(context).\(key) ليست رقمًا.")
        }
    }

    /// رقم JSON حقيقي — Bool في JSONSerialization يصل NSNumber أيضًا
    /// فيُستبعد صراحة حتى لا يمر true كقيمة 1.
    private static func number(_ value: Any?) -> Double? {
        guard let value, !isBool(value),
              let number = value as? NSNumber else { return nil }
        let double = number.doubleValue
        return double.isFinite ? double : nil
    }

    private static func isBool(_ value: Any) -> Bool {
        guard let number = value as? NSNumber else { return false }
        return CFGetTypeID(number) == CFBooleanGetTypeID()
    }

    private static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
