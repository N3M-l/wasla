import Combine
import Foundation
import Photos
#if canImport(UIKit)
import UIKit
#endif

/// «وضع التسليم الفوري»: خط آلي بعد الاستقبال.
/// صورة تُحفظ في الجلسة ← تُدرج هنا فقط (الاستقبال لا ينتظر
/// التصدير أبدًا) ← طابور تسلسلي بأولوية منخفضة يطبق مصدر
/// التعديل المختار (أوتو/بريست/الحالي) + نويز تكيفي + قالب
/// تصدير محفوظ ← وجهة محلية: ألبوم صور باسم مضبوط أو مجلد
/// ملفات داخل التطبيق، ومشاركة بضغطة من قائمة المنجزات.
///
/// حدود صدق: يعمل والتطبيق في المقدمة فقط (iOS يعلّق الخلفية)،
/// لا سحابة ولا رفع — المستخدم يشارك/يرفع بنفسه. الأصول لا
/// تُحذف ولا تُعدَّل أبدًا؛ التخطي والإلغاء يمسان مهمة التسليم
/// ونسختها المصدّرة فقط.

// MARK: - إعدادات محفوظة (UserDefaults JSON)

enum DeliveryApprovalMode: String, Codable, Sendable, CaseIterable, Identifiable {
    case automatic
    case manual
    var id: String { rawValue }
    var arabicLabel: String {
        switch self {
        case .automatic: return "تلقائي"
        case .manual: return "اعتماد يدوي"
        }
    }
}

enum DeliveryEditSource: String, Codable, Sendable, CaseIterable, Identifiable {
    case auto
    case preset
    case current
    var id: String { rawValue }
    var arabicLabel: String {
        switch self {
        case .auto: return "أوتو لكل صورة"
        case .preset: return "بريست محفوظ"
        case .current: return "تعديلات الصورة الحالية"
        }
    }
}

enum DeliveryNoiseMode: String, Codable, Sendable, CaseIterable, Identifiable {
    case off
    case byISO
    case adaptive
    var id: String { rawValue }
    var arabicLabel: String {
        switch self {
        case .off: return "بدون نويز إضافي"
        case .byISO: return "حسب ISO فقط"
        case .adaptive: return "تكيفي (ISO أو تحليل الصورة)"
        }
    }
}

enum DeliveryDestination: String, Codable, Sendable, CaseIterable, Identifiable {
    case album
    case files
    var id: String { rawValue }
    var arabicLabel: String {
        switch self {
        case .album: return "ألبوم صور باسم"
        case .files: return "مجلد ملفات داخل التطبيق"
        }
    }
}

struct InstantDeliverySettings: Equatable, Codable, Sendable {
    var isEnabled = false
    var approvalMode: DeliveryApprovalMode = .automatic
    var editSource: DeliveryEditSource = .auto
    /// اسم البريست حين المصدر «بريست محفوظ» (مستخدم أو جاهز).
    var presetName = ""
    var noiseMode: DeliveryNoiseMode = .adaptive
    /// قالب التصدير بالاسم من ExportTemplateStore — بالاسم لا
    /// بالمعرّف لأن معرّفات القوالب الجاهزة تتجدد كل تشغيل.
    var templateName = ExportTemplate.builtIn.first?.name ?? "تسليم سريع كامل"
    var destination: DeliveryDestination = .album
    var albumName = "وصلة — تسليم فوري"
    var folderName = "تسليم فوري"
    /// مهلة انتظار زوج RAW+JPEG بالثواني قبل تسليم RAW وحده.
    var pairWaitSeconds = 10

    var clampedPairWaitSeconds: Int { min(120, max(0, pairWaitSeconds)) }

    init() {}

    /// فك متسامح: إعدادات أقدم ناقصة الحقول تأخذ الافتراضيات
    /// بدل فقدان كل الإعدادات.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = InstantDeliverySettings()
        isEnabled = try container.decodeIfPresent(
            Bool.self, forKey: .isEnabled) ?? fallback.isEnabled
        approvalMode = try container.decodeIfPresent(
            DeliveryApprovalMode.self, forKey: .approvalMode)
            ?? fallback.approvalMode
        editSource = try container.decodeIfPresent(
            DeliveryEditSource.self, forKey: .editSource)
            ?? fallback.editSource
        presetName = try container.decodeIfPresent(
            String.self, forKey: .presetName) ?? fallback.presetName
        noiseMode = try container.decodeIfPresent(
            DeliveryNoiseMode.self, forKey: .noiseMode)
            ?? fallback.noiseMode
        templateName = try container.decodeIfPresent(
            String.self, forKey: .templateName) ?? fallback.templateName
        destination = try container.decodeIfPresent(
            DeliveryDestination.self, forKey: .destination)
            ?? fallback.destination
        albumName = try container.decodeIfPresent(
            String.self, forKey: .albumName) ?? fallback.albumName
        folderName = try container.decodeIfPresent(
            String.self, forKey: .folderName) ?? fallback.folderName
        pairWaitSeconds = try container.decodeIfPresent(
            Int.self, forKey: .pairWaitSeconds) ?? fallback.pairWaitSeconds
    }
}

enum InstantDeliverySettingsStore {
    static let defaultsKey = "wasla.instantDelivery.settings.v1"

    static func load(defaults: UserDefaults = .standard)
        -> InstantDeliverySettings {
        guard let data = defaults.data(forKey: defaultsKey),
              let settings = try? JSONDecoder().decode(
                InstantDeliverySettings.self, from: data)
        else { return InstantDeliverySettings() }
        return settings
    }

    static func save(_ settings: InstantDeliverySettings,
                     defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(settings) else { return }
        defaults.set(data, forKey: defaultsKey)
    }
}

// MARK: - مهمة تسليم ودفترها

enum DeliveryFileKind: String, Codable, Sendable {
    case raw
    case jpeg
    case otherImage

    init(fileName: String) {
        switch ReceiveLogic.classify(fileName: fileName) {
        case .raw: self = .raw
        case .jpeg: self = .jpeg
        case .otherImage, .unsupported: self = .otherImage
        }
    }

    var arabicName: String {
        switch self {
        case .raw: return "RAW"
        case .jpeg: return "JPEG"
        case .otherImage: return "صورة"
        }
    }
}

enum DeliveryTaskState: String, Codable, Sendable {
    /// RAW ينتظر زوجه JPEG مهلة قصيرة قبل التسليم وحده.
    case pairHold
    case awaitingApproval
    case queued
    case processing
    case done
    case failed
    case skipped
    case cancelled

    var arabicName: String {
        switch self {
        case .pairHold: return "ينتظر زوج JPEG"
        case .awaitingApproval: return "بانتظار الاعتماد"
        case .queued: return "في طابور التسليم"
        case .processing: return "يُسلَّم الآن"
        case .done: return "سُلّمت"
        case .failed: return "فشلت"
        case .skipped: return "تُخطيت"
        case .cancelled: return "أُلغيت"
        }
    }

    /// حالة «نشطة» تمنع إدراج مكرر وتغطي زوجها.
    var isActive: Bool {
        switch self {
        case .pairHold, .awaitingApproval, .queued, .processing:
            return true
        case .done, .failed, .skipped, .cancelled:
            return false
        }
    }

    var isFinished: Bool {
        switch self {
        case .done, .skipped, .cancelled: return true
        case .pairHold, .awaitingApproval, .queued, .processing, .failed:
            return false
        }
    }
}

enum DeliverySkipReason: String, Codable, Sendable {
    case manual
    case pairCovered
    case duplicate

    var arabicMessage: String {
        switch self {
        case .manual: return "تخطيتها أنت — الصورة باقية في الجلسة كما هي."
        case .pairCovered:
            return "سُلّم زوجها (نفس اللقطة) فلم تُسلَّم ثانية."
        case .duplicate:
            return "نفس الصورة سُلّمت أو تُسلَّم بنفس القالب من قبل."
        }
    }
}

/// صورة مستلمة مرشحة للتسليم — لقطة بيانات فقط، بلا مرجع
/// لقاعدة البيانات، حتى يعيش الدفتر بعد إغلاق التطبيق.
struct DeliveryCandidate: Equatable, Sendable {
    var photoID: UUID
    var sessionID: UUID
    var sessionName: String
    var fileName: String
    var format: String
    var fingerprint: String
    var pairKey: String?
    var relativePath: String
    var iso: Int?
    var fileSize: Int64
    var previewWidth: Double
    var previewHeight: Double
    var hasPreview: Bool
}

struct DeliveryTask: Identifiable, Equatable, Codable, Sendable {
    var id = UUID()
    var photoID: UUID
    var sessionID: UUID
    var sessionName: String
    var fileName: String
    var format: String
    var kind: DeliveryFileKind
    var fingerprint: String
    var pairKey: String?
    var relativePath: String
    var iso: Int?
    var fileSize: Int64
    var previewWidth: Double
    var previewHeight: Double
    var hasPreview: Bool
    /// تسلسل {seq} في نمط إعادة التسمية — يثبت عند الإدراج.
    var sequence: Int
    // لقطة الإعدادات وقت الإدراج: تغيير الإعدادات لاحقًا لا
    // يبدّل مصير مهام منتظرة بصمت.
    var approvalMode: DeliveryApprovalMode
    var editSource: DeliveryEditSource
    var presetName: String
    var noiseMode: DeliveryNoiseMode
    var templateName: String
    var destination: DeliveryDestination
    var albumName: String
    var folderName: String

    var state: DeliveryTaskState
    var skipReason: DeliverySkipReason?
    var enqueuedAt: Date
    var pairDeadline: Date?
    var attempts = 0
    var failureMessage: String?
    /// مسار النسخة المسلّمة نسبيًا لجذر تخزين التطبيق —
    /// أساس مشاركة المنجزات بضغطة.
    var outputRelativePath: String?
    var outputByteCount: Int64?
    var finishedAt: Date?

    /// بصمة منع التكرار: نفس الصورة + نفس القالب.
    var dedupKey: String {
        InstantDeliveryLogic.dedupKey(fingerprint: fingerprint,
                                      templateName: templateName)
    }
}

enum InstantDeliveryLogic {
    static func dedupKey(fingerprint: String, templateName: String)
        -> String {
        fingerprint + "|" + templateName
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
    }
}

/// دفتر التسليم المحفوظ على القرص: المهام المعلقة والمنجزة
/// وبصمات المسلّم، لمنع تصدير مكرر وللاسترداد بعد الإغلاق.
/// كل انتقالاته منطق نقي مختبر دون جهاز.
///
/// قاعدة الزوج RAW+JPEG (موثقة ومختبرة): JPEG/HEIC تُسلَّم
/// فورًا لأنها الأسرع جاهزية للعميل، وتغطي RAW المنتظر من
/// نفس اللقطة (نفس pairKey ونفس الجلسة) فيُتخطى موسومًا.
/// RAW وحده ينتظر مهلة قصيرة (قابلة للضبط، 0 = فورًا)؛ إن
/// وصل زوجه خلالها غطّاه، وإلا سُلّم RAW نفسه. إن سُلّم RAW
/// أو التزم بالطابور ثم وصل JPEG متأخرًا تُخطي JPEG حتى لا
/// يصل العميل نسختان من لقطة واحدة — وإعادة التسليم اليدوية
/// من القائمة تتجاوز ذلك بقرار المستخدم الصريح.
struct DeliveryLedger: Equatable, Codable, Sendable {
    var version = 1
    var tasks: [DeliveryTask] = []
    /// بصمات (صورة+قالب) سُلّمت فعلًا — تبقى بعد تقليم
    /// قائمة المنجزات حتى لا يتكرر التسليم بصمت.
    var deliveredKeys: Set<String> = []
    var nextSequence = 1

    enum EnqueueOutcome: Equatable, Sendable {
        case inserted(taskID: UUID, supersededTaskIDs: [UUID])
        case skipped(taskID: UUID, reason: DeliverySkipReason)
    }

    struct Summary: Equatable, Sendable {
        var awaitingApproval = 0
        var pairHold = 0
        var queued = 0
        var processing = 0
        var done = 0
        var failed = 0
        var skipped = 0
        var cancelled = 0
        var remaining: Int {
            awaitingApproval + pairHold + queued + processing
        }
        var total: Int { remaining + done + failed + skipped + cancelled }
        var progressFraction: Double {
            let settled = done + failed + skipped + cancelled
            return total == 0 ? 0 : Double(settled) / Double(total)
        }
    }

    var summary: Summary {
        var result = Summary()
        for task in tasks {
            switch task.state {
            case .awaitingApproval: result.awaitingApproval += 1
            case .pairHold: result.pairHold += 1
            case .queued: result.queued += 1
            case .processing: result.processing += 1
            case .done: result.done += 1
            case .failed: result.failed += 1
            case .skipped: result.skipped += 1
            case .cancelled: result.cancelled += 1
            }
        }
        return result
    }

    func task(id: UUID) -> DeliveryTask? {
        tasks.first { $0.id == id }
    }

    // MARK: إدراج بقواعد التكرار والزوج

    @discardableResult
    mutating func enqueue(candidate: DeliveryCandidate,
                          settings: InstantDeliverySettings,
                          now: Date = Date()) -> EnqueueOutcome {
        let kind = DeliveryFileKind(fileName: candidate.fileName)
        var task = DeliveryTask(
            photoID: candidate.photoID,
            sessionID: candidate.sessionID,
            sessionName: candidate.sessionName,
            fileName: candidate.fileName,
            format: candidate.format,
            kind: kind,
            fingerprint: candidate.fingerprint,
            pairKey: candidate.pairKey,
            relativePath: candidate.relativePath,
            iso: candidate.iso,
            fileSize: candidate.fileSize,
            previewWidth: candidate.previewWidth,
            previewHeight: candidate.previewHeight,
            hasPreview: candidate.hasPreview,
            sequence: nextSequence,
            approvalMode: settings.approvalMode,
            editSource: settings.editSource,
            presetName: settings.presetName,
            noiseMode: settings.noiseMode,
            templateName: settings.templateName,
            destination: settings.destination,
            albumName: settings.albumName,
            folderName: settings.folderName,
            state: .queued,
            enqueuedAt: now)
        nextSequence += 1

        // 1) منع تكرار نفس الصورة+القالب: مسلّمة من قبل أو
        //    مهمة نشطة/منجزة بنفس البصمة.
        let key = task.dedupKey
        let duplicateExists = deliveredKeys.contains(key)
            || tasks.contains {
                $0.dedupKey == key && ($0.state.isActive || $0.state == .done)
            }
        if duplicateExists {
            task.state = .skipped
            task.skipReason = .duplicate
            task.finishedAt = now
            tasks.append(task)
            return .skipped(taskID: task.id, reason: .duplicate)
        }

        // 2) قاعدة الزوج داخل نفس الجلسة فقط — نفس الاسم في
        //    جلسة أخرى لقطة أخرى.
        var superseded: [UUID] = []
        if let pairKey = candidate.pairKey {
            // الزوج يغطي داخل نفس القالب فقط: قالب مختلف
            // تسليم مختلف مشروع لا تحجبه قاعدة الزوج.
            let pairTasks = tasks.filter {
                $0.sessionID == candidate.sessionID
                    && $0.pairKey == pairKey
                    && InstantDeliveryLogic.dedupKey(
                        fingerprint: "", templateName: $0.templateName)
                        == InstantDeliveryLogic.dedupKey(
                            fingerprint: "",
                            templateName: settings.templateName)
                    && ($0.state.isActive || $0.state == .done)
            }
            if kind == .raw {
                // أي زوج نشط/مسلّم يغطي RAW الوارد.
                if !pairTasks.isEmpty {
                    task.state = .skipped
                    task.skipReason = .pairCovered
                    task.finishedAt = now
                    tasks.append(task)
                    return .skipped(taskID: task.id, reason: .pairCovered)
                }
                let wait = settings.clampedPairWaitSeconds
                if wait > 0 {
                    task.state = .pairHold
                    task.pairDeadline = now.addingTimeInterval(
                        TimeInterval(wait))
                } else {
                    task.state = initialState(settings: settings)
                }
            } else {
                // JPEG/HEIC: تغطي RAW المنتظر/بانتظار الاعتماد،
                // لكن إن التزم الزوج بالطابور أو سُلّم فالوارد
                // هو المغطى حتى لا تتكرر اللقطة عند العميل.
                let committed = pairTasks.contains {
                    $0.state == .queued || $0.state == .processing
                        || $0.state == .done
                }
                if committed {
                    task.state = .skipped
                    task.skipReason = .pairCovered
                    task.finishedAt = now
                    tasks.append(task)
                    return .skipped(taskID: task.id, reason: .pairCovered)
                }
                for index in tasks.indices
                where pairTasks.contains(where: { $0.id == tasks[index].id })
                    && (tasks[index].state == .pairHold
                        || tasks[index].state == .awaitingApproval) {
                    tasks[index].state = .skipped
                    tasks[index].skipReason = .pairCovered
                    tasks[index].pairDeadline = nil
                    tasks[index].finishedAt = now
                    superseded.append(tasks[index].id)
                }
                task.state = initialState(settings: settings)
            }
        } else {
            task.state = initialState(settings: settings)
        }

        tasks.append(task)
        return .inserted(taskID: task.id, supersededTaskIDs: superseded)
    }

    private func initialState(settings: InstantDeliverySettings)
        -> DeliveryTaskState {
        settings.approvalMode == .manual ? .awaitingApproval : .queued
    }

    // MARK: انتقالات الاعتماد والتحكم

    /// اعتماد يدوي: بانتظار الاعتماد ← طابور. اعتماد مهمة في
    /// انتظار الزوج يعني «سلّم RAW الآن ولا تنتظر JPEG».
    @discardableResult
    mutating func approve(id: UUID) -> Bool {
        guard let index = tasks.firstIndex(where: { $0.id == id }),
              tasks[index].state == .awaitingApproval
                || tasks[index].state == .pairHold
        else { return false }
        tasks[index].state = .queued
        tasks[index].pairDeadline = nil
        return true
    }

    /// تخطي يدوي — لا يحذف الصورة من الجلسة أبدًا.
    @discardableResult
    mutating func skip(id: UUID, now: Date = Date()) -> Bool {
        guard let index = tasks.firstIndex(where: { $0.id == id }),
              tasks[index].state == .awaitingApproval
                || tasks[index].state == .pairHold
                || tasks[index].state == .queued
        else { return false }
        tasks[index].state = .skipped
        tasks[index].skipReason = .manual
        tasks[index].pairDeadline = nil
        tasks[index].finishedAt = now
        return true
    }

    /// إلغاء مهمة لم تبدأ بعد. الجارية يلغيها المدير بعلم
    /// إلغاء يُفحص قبل الحفظ في الألبوم/إنهاء النسخة.
    @discardableResult
    mutating func cancel(id: UUID, now: Date = Date()) -> Bool {
        guard let index = tasks.firstIndex(where: { $0.id == id }),
              tasks[index].state == .awaitingApproval
                || tasks[index].state == .pairHold
                || tasks[index].state == .queued
        else { return false }
        tasks[index].state = .cancelled
        tasks[index].pairDeadline = nil
        tasks[index].finishedAt = now
        return true
    }

    /// إعادة محاولة/تسليم بقرار صريح: فاشلة أو ملغاة أو
    /// متخطاة تعود للطابور مباشرة (القرار نفسه اعتماد).
    @discardableResult
    mutating func retry(id: UUID) -> Bool {
        guard let index = tasks.firstIndex(where: { $0.id == id }),
              tasks[index].state == .failed
                || tasks[index].state == .cancelled
                || tasks[index].state == .skipped
        else { return false }
        tasks[index].state = .queued
        tasks[index].skipReason = nil
        tasks[index].failureMessage = nil
        tasks[index].finishedAt = nil
        tasks[index].pairDeadline = nil
        return true
    }

    @discardableResult
    mutating func retryAllFailed() -> Int {
        var count = 0
        for index in tasks.indices where tasks[index].state == .failed {
            tasks[index].state = .queued
            tasks[index].failureMessage = nil
            tasks[index].finishedAt = nil
            count += 1
        }
        return count
    }

    // MARK: تنفيذ الطابور

    func nextQueued() -> DeliveryTask? {
        tasks.filter { $0.state == .queued }
            .min { $0.enqueuedAt < $1.enqueuedAt }
    }

    @discardableResult
    mutating func beginProcessing(id: UUID) -> Bool {
        guard let index = tasks.firstIndex(where: { $0.id == id }),
              tasks[index].state == .queued else { return false }
        tasks[index].state = .processing
        tasks[index].attempts += 1
        tasks[index].failureMessage = nil
        return true
    }

    @discardableResult
    mutating func complete(id: UUID, outputRelativePath: String?,
                           outputByteCount: Int64?,
                           now: Date = Date()) -> Bool {
        guard let index = tasks.firstIndex(where: { $0.id == id }),
              tasks[index].state == .processing else { return false }
        tasks[index].state = .done
        tasks[index].outputRelativePath = outputRelativePath
        tasks[index].outputByteCount = outputByteCount
        tasks[index].finishedAt = now
        deliveredKeys.insert(tasks[index].dedupKey)
        return true
    }

    @discardableResult
    mutating func fail(id: UUID, message: String,
                       now: Date = Date()) -> Bool {
        guard let index = tasks.firstIndex(where: { $0.id == id }),
              tasks[index].state == .processing else { return false }
        tasks[index].state = .failed
        tasks[index].failureMessage = message
        tasks[index].finishedAt = now
        return true
    }

    @discardableResult
    mutating func cancelProcessing(id: UUID, now: Date = Date()) -> Bool {
        guard let index = tasks.firstIndex(where: { $0.id == id }),
              tasks[index].state == .processing else { return false }
        tasks[index].state = .cancelled
        tasks[index].finishedAt = now
        return true
    }

    /// انتهاء مهلة انتظار الزوج: RAW ينتقل لاعتماد يدوي أو
    /// للطابور حسب لقطة إعداداته.
    @discardableResult
    mutating func expirePairHolds(now: Date = Date()) -> [UUID] {
        var expired: [UUID] = []
        for index in tasks.indices
        where tasks[index].state == .pairHold {
            guard let deadline = tasks[index].pairDeadline,
                  deadline <= now else { continue }
            tasks[index].state = tasks[index].approvalMode == .manual
                ? .awaitingApproval : .queued
            tasks[index].pairDeadline = nil
            expired.append(tasks[index].id)
        }
        return expired
    }

    var earliestPairDeadline: Date? {
        tasks.filter { $0.state == .pairHold }
            .compactMap(\.pairDeadline).min()
    }

    /// استرداد بعد إغلاق التطبيق: الجارية عند الإغلاق تعود
    /// للطابور (كانت ملتزمة أصلًا)، ومهلات زوج منقضية تنتهي،
    /// وبانتظار الاعتماد يبقى بانتظاره — لا اعتماد ضمني.
    mutating func recoverOnLaunch(now: Date = Date()) {
        for index in tasks.indices where tasks[index].state == .processing {
            tasks[index].state = .queued
        }
        expirePairHolds(now: now)
    }

    // MARK: تقليم ومسح سجل

    /// تقليم المنجزات القديمة فوق سقف — بصمات المسلّم تبقى،
    /// والفاشلة لا تُقلَّم لأنها تنتظر إعادة محاولة.
    mutating func pruneFinished(keep: Int = 200) {
        let finished = tasks.filter { $0.state.isFinished }
            .sorted { ($0.finishedAt ?? $0.enqueuedAt)
                < ($1.finishedAt ?? $1.enqueuedAt) }
        guard finished.count > keep else { return }
        let removeIDs = Set(finished.prefix(finished.count - keep).map(\.id))
        tasks.removeAll { removeIDs.contains($0.id) }
    }

    /// مسح سجل المنجزات/المتخطاة/الملغاة. يعيد مسارات نسخها
    /// المصدّرة لحذفها إن اختار المستخدم؛ بصمات منع التكرار
    /// تبقى ما لم يطلب نسيانها صراحة.
    @discardableResult
    mutating func clearFinished() -> [String] {
        let outputs = tasks.filter { $0.state.isFinished }
            .compactMap(\.outputRelativePath)
        tasks.removeAll { $0.state.isFinished }
        return outputs
    }

    mutating func forgetDeliveredKeys() {
        deliveredKeys.removeAll()
    }
}

// MARK: - حفظ الدفتر على القرص

enum DeliveryLedgerStore {
    static func defaultFileURL(root: URL = StorageLayout.root) -> URL {
        root.appendingPathComponent("instant-delivery-ledger.json")
    }

    enum StoreError: LocalizedError, Equatable {
        case corrupt
        var errorDescription: String? {
            "ملف دفتر التسليم الفوري تالف أو بصيغة غير مفهومة."
        }
    }

    static func load(fileURL: URL) throws -> DeliveryLedger {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return DeliveryLedger()
        }
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch {
            throw WaslaError.fileReadFailed(name: fileURL.lastPathComponent)
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let ledger = try? decoder.decode(DeliveryLedger.self,
                                               from: data),
              ledger.version == 1
        else { throw StoreError.corrupt }
        return ledger
    }

    static func save(_ ledger: DeliveryLedger, fileURL: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data: Data
        do {
            data = try encoder.encode(ledger)
        } catch {
            throw WaslaError.fileWriteFailed(name: fileURL.lastPathComponent)
        }
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true)
            try data.write(to: fileURL, options: [.atomic])
            StorageLayout.applyFileProtection(fileURL)
        } catch {
            throw WaslaError.fileWriteFailed(name: fileURL.lastPathComponent)
        }
    }
}

enum InstantDeliveryError: LocalizedError, Sendable {
    case templateNotFound(String)
    case presetNotFound(String)
    case presetNotChosen
    case noPreviewForAuto(String)
    case albumPermissionDenied
    case albumSaveFailed(String)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .templateNotFound(let name):
            return "قالب التصدير «\(name)» غير موجود. اختر قالبًا من إعدادات التسليم الفوري ثم أعد المحاولة."
        case .presetNotFound(let name):
            return "البريست «\(name)» غير موجود. اختر بريستًا آخر ثم أعد المحاولة."
        case .presetNotChosen:
            return "مصدر التعديل «بريست محفوظ» بلا بريست مختار. اختر بريستًا من إعدادات التسليم الفوري."
        case .noPreviewForAuto(let name):
            return "لا معاينة لصورة «\(name)» لتحليل الأوتو. اختر مصدر تعديل آخر أو أعد المحاولة بعد فتح الصورة."
        case .albumPermissionDenied:
            return "لا إذن للوصول إلى ألبومات الصور. فعّله من إعدادات iOS ثم أعد المحاولة، أو اختر وجهة مجلد الملفات."
        case .albumSaveFailed(let detail):
            return "تعذّر الحفظ في ألبوم الصور: \(detail) النسخة المصدّرة باقية داخل التطبيق للمشاركة."
        case .cancelled:
            return "أُلغي التسليم قبل إتمامه."
        }
    }
}

// MARK: - مدير التسليم (طابور تسلسلي منخفض الأولوية)

/// علم إلغاء آمن بين الخيوط للمهمة الجارية: التصدير متزامن
/// في الخلفية، فيُفحص العلم قبل التصدير وقبل الحفظ في
/// الألبوم/إنهاء النسخة — إلغاء بعد الحفظ في الألبوم لا
/// يستطيع التراجع ويُسجَّل منجزًا بصراحة.
final class DeliveryCancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return value
    }
    func cancel() {
        lock.lock(); value = true; lock.unlock()
    }
}

/// يدير إعدادات التسليم الفوري وطابوره ودفتره.
/// الإدراج من مسار الاستقبال فوري بلا انتظار: تعديل ذاكرة
/// وحفظ دفتر متسلسل في الخلفية بأولوية منخفضة، والتصدير
/// نفسه مهمة منفصلة بأولوية utility — الاستقبال (userInitiated)
/// لا ينتظر التصدير أبدًا. إيقاف التفعيل يوقف الإدراج الجديد
/// ويعلّق الطابور؛ إعادة التفعيل تستأنفه.
@MainActor
final class InstantDeliveryManager: ObservableObject {
    @Published private(set) var settings: InstantDeliverySettings
    @Published private(set) var tasks: [DeliveryTask] = []
    @Published private(set) var summary = DeliveryLedger.Summary()
    @Published private(set) var statusMessage: String?
    @Published private(set) var errorMessage: String?
    @Published private(set) var currentFileName: String?

    /// تعديلات الصورة الحالية من سجل الجلسة وقت التنفيذ
    /// (مصدر «الحالي») — يربطه ReceiveCoordinator.
    var currentEditProvider: ((UUID) -> EditSettings?)?
    /// تعليم السجل «صُدّرت» بعد تسليم مؤكد فقط.
    var markExportedProvider: ((UUID) -> Void)?

    private var ledger: DeliveryLedger
    private let defaults: UserDefaults
    private let ledgerFileURL: URL
    private let rootURL: URL
    private var loopTask: Task<Void, Never>?
    private var pairTimerTask: Task<Void, Never>?
    private var persistChain: Task<Void, Never>?
    private var currentTaskID: UUID?
    private var currentCancelFlag: DeliveryCancelFlag?

    init(defaults: UserDefaults = .standard,
         ledgerFileURL: URL? = nil,
         rootURL: URL = StorageLayout.root) {
        self.defaults = defaults
        self.rootURL = rootURL
        self.ledgerFileURL = ledgerFileURL
            ?? DeliveryLedgerStore.defaultFileURL(root: rootURL)
        self.settings = InstantDeliverySettingsStore.load(defaults: defaults)
        var loaded = DeliveryLedger()
        var loadError: String?
        do {
            loaded = try DeliveryLedgerStore.load(
                fileURL: self.ledgerFileURL)
        } catch {
            // دفتر تالف لا يُكتب فوقه بصمت: يُنقل جانبًا
            // باسمه وتاريخه ويبدأ دفتر جديد مع إعلان صريح.
            let stamp = Int(Date().timeIntervalSince1970)
            let aside = self.ledgerFileURL.deletingLastPathComponent()
                .appendingPathComponent(
                    "instant-delivery-ledger-corrupt-\(stamp).json")
            try? FileManager.default.moveItem(
                at: self.ledgerFileURL, to: aside)
            loadError = "دفتر التسليم السابق تالف، فنُقل إلى «\(aside.lastPathComponent)» وبدأ دفتر جديد. الصور الأصلية لم تُمس."
        }
        loaded.recoverOnLaunch()
        self.ledger = loaded
        self.errorMessage = loadError
        publish()
        if !loaded.tasks.isEmpty {
            statusMessage = "استُرد دفتر التسليم: \(loaded.summary.remaining) مهمة متبقية، \(loaded.summary.done) منجزة."
        }
        schedulePairTimer()
        kick()
    }

    // MARK: إعدادات وإدراج

    func updateSettings(_ newSettings: InstantDeliverySettings) {
        settings = newSettings
        InstantDeliverySettingsStore.save(newSettings, defaults: defaults)
        if newSettings.isEnabled {
            kick()
        }
    }

    /// إدراج فقط — يُستدعى من معالج الاستقبال بعد حفظ الصورة
    /// في الجلسة. لا تصدير ولا انتظار هنا.
    func enqueue(candidate: DeliveryCandidate) {
        guard settings.isEnabled else { return }
        let outcome = ledger.enqueue(candidate: candidate,
                                     settings: settings)
        switch outcome {
        case .inserted:
            statusMessage = "أُدرجت «\(candidate.fileName)» للتسليم الفوري."
        case .skipped(_, let reason):
            statusMessage = "«\(candidate.fileName)»: \(reason.arabicMessage)"
        }
        publish()
        persist()
        schedulePairTimer()
        kick()
    }

    // MARK: تحكم المستخدم

    func approve(id: UUID) {
        if ledger.approve(id: id) {
            publish(); persist(); schedulePairTimer(); kick()
        }
    }

    func approveAllAwaiting() {
        var changed = false
        for task in ledger.tasks
        where task.state == .awaitingApproval {
            changed = ledger.approve(id: task.id) || changed
        }
        if changed { publish(); persist(); kick() }
    }

    func skip(id: UUID) {
        if ledger.skip(id: id) {
            statusMessage = "تُخطيت مهمة تسليم — الصورة باقية في الجلسة."
            publish(); persist(); schedulePairTimer()
        }
    }

    func cancel(id: UUID) {
        if id == currentTaskID {
            currentCancelFlag?.cancel()
            statusMessage = "طلبت إلغاء التسليم الجاري — يتوقف قبل الحفظ في الوجهة إن لم يكن حفظ بعد."
            return
        }
        if ledger.cancel(id: id) {
            publish(); persist(); schedulePairTimer()
        }
    }

    func cancelCurrent() {
        guard let currentTaskID else { return }
        cancel(id: currentTaskID)
    }

    func retry(id: UUID) {
        if ledger.retry(id: id) {
            errorMessage = nil
            publish(); persist(); kick()
        }
    }

    func retryAllFailed() {
        if ledger.retryAllFailed() > 0 {
            errorMessage = nil
            publish(); persist(); kick()
        }
    }

    /// مسح سجل المنجزات ونسخها المصدّرة داخل التطبيق.
    /// نسخ ألبوم الصور والأصول لا تُمس، وبصمات منع التكرار
    /// تبقى حتى لا يعاد تسليم نفس الصورة بنفس القالب بصمت.
    func clearFinished() {
        let outputs = ledger.clearFinished()
        let root = rootURL
        Task.detached(priority: .utility) {
            for relative in outputs {
                try? FileManager.default.removeItem(
                    at: root.appendingPathComponent(relative))
            }
        }
        statusMessage = "مُسح سجل المنجزات ونسخها داخل التطبيق. الأصول ونسخ الألبوم كما هي."
        publish(); persist()
    }

    /// نسيان بصمات المسلّم صراحة — بعدها قد تُسلَّم نفس
    /// الصورة بنفس القالب ثانية إن أُدرجت من جديد.
    func forgetDeliveredKeys() {
        ledger.forgetDeliveredKeys()
        statusMessage = "نُسيت بصمات التسليم السابقة. إعادة استقبال صورة مسلّمة بنفس القالب ستسلّمها ثانية."
        persist()
    }

    /// رابط نسخة منجزة للمشاركة بضغطة، إن بقي ملفها.
    func outputURL(for task: DeliveryTask) -> URL? {
        guard task.state == .done,
              let relative = task.outputRelativePath else { return nil }
        let url = rootURL.appendingPathComponent(relative)
        return FileManager.default.fileExists(atPath: url.path)
            ? url : nil
    }

    var doneOutputURLs: [URL] {
        tasks.compactMap { outputURL(for: $0) }
    }

    // MARK: حلقة الطابور

    private func kick() {
        guard loopTask == nil, settings.isEnabled else { return }
        loopTask = Task { [weak self] in
            await self?.runLoop()
            self?.loopTask = nil
            // مهمة أُدرجت أثناء إغلاق الحلقة لا تضيع.
            if let self, self.settings.isEnabled,
               self.ledger.nextQueued() != nil {
                self.kick()
            }
        }
    }

    private func runLoop() async {
        while settings.isEnabled {
            _ = ledger.expirePairHolds()
            publish()
            guard let task = ledger.nextQueued() else { return }
            guard ledger.beginProcessing(id: task.id) else { continue }
            currentTaskID = task.id
            currentFileName = task.fileName
            let cancelFlag = DeliveryCancelFlag()
            currentCancelFlag = cancelFlag
            publish()
            persist()
            // لا يبدأ تصدير قبل ثبات مهمته في الدفتر على
            // القرص — الاسترداد بعد الإغلاق يعتمد على ذلك.
            await persistChain?.value

            let currentEdit = task.editSource == .current
                ? currentEditProvider?(task.photoID) : nil
            let root = rootURL
            let result = await Task.detached(priority: .utility) {
                await InstantDeliveryExecutor.execute(
                    task: task, rootURL: root,
                    currentEdit: currentEdit, cancelFlag: cancelFlag)
            }.value

            currentTaskID = nil
            currentFileName = nil
            currentCancelFlag = nil
            switch result {
            case .done(let relativePath, let byteCount):
                ledger.complete(id: task.id,
                                outputRelativePath: relativePath,
                                outputByteCount: byteCount)
                markExportedProvider?(task.photoID)
                statusMessage = "سُلّمت «\(task.fileName)» \(task.destination == .album ? "إلى ألبوم «\(task.albumName)»" : "إلى مجلد «\(task.folderName)»")."
                errorMessage = nil
            case .failed(let message):
                ledger.fail(id: task.id, message: message)
                errorMessage = "فشل تسليم «\(task.fileName)»: \(message)"
                DiagnosticLog.shared.log(
                    .export, level: .error,
                    source: task.sessionName,
                    message: "تسليم فوري \(task.fileName): \(message)")
            case .cancelled:
                ledger.cancelProcessing(id: task.id)
                statusMessage = "أُلغي تسليم «\(task.fileName)» قبل إتمامه. الأصل كما هو في الجلسة."
            }
            ledger.pruneFinished()
            publish()
            persist()
            schedulePairTimer()
        }
    }

    private func schedulePairTimer() {
        pairTimerTask?.cancel()
        pairTimerTask = nil
        guard let deadline = ledger.earliestPairDeadline else { return }
        let delay = max(0, deadline.timeIntervalSinceNow)
        pairTimerTask = Task { [weak self] in
            try? await Task.sleep(
                nanoseconds: UInt64(delay * 1_000_000_000) + 50_000_000)
            guard !Task.isCancelled, let self else { return }
            if !self.ledger.expirePairHolds().isEmpty {
                self.publish()
                self.persist()
                self.kick()
            }
            self.schedulePairTimer()
        }
    }

    private func publish() {
        tasks = ledger.tasks.sorted { $0.enqueuedAt > $1.enqueuedAt }
        summary = ledger.summary
    }

    /// حفظ دفتر متسلسل في الخلفية: لقطة بعد لقطة بلا سباق
    /// كتابة، وبأولوية منخفضة لا تزاحم الاستقبال.
    private func persist() {
        let snapshot = ledger
        let fileURL = ledgerFileURL
        let previous = persistChain
        persistChain = Task.detached(priority: .utility) {
            await previous?.value
            try? DeliveryLedgerStore.save(snapshot, fileURL: fileURL)
        }
    }
}

// MARK: - منفذ مهمة واحدة (خلفية، أولوية منخفضة)

enum InstantDeliveryExecutor {
    enum Result: Sendable {
        case done(outputRelativePath: String?, byteCount: Int64)
        case failed(message: String)
        case cancelled
    }

    static func execute(task: DeliveryTask, rootURL: URL,
                        currentEdit: EditSettings?,
                        cancelFlag: DeliveryCancelFlag) async -> Result {
        if cancelFlag.isCancelled { return .cancelled }
        do {
            let outcome = try await perform(
                task: task, rootURL: rootURL,
                currentEdit: currentEdit, cancelFlag: cancelFlag)
            return outcome
        } catch let error as InstantDeliveryError {
            if case .cancelled = error { return .cancelled }
            return .failed(message: error.errorDescription
                           ?? "فشل التسليم.")
        } catch let error as LocalizedError {
            return .failed(message: error.errorDescription
                           ?? error.localizedDescription)
        } catch {
            return .failed(message: error.localizedDescription)
        }
    }

    private static func perform(task: DeliveryTask, rootURL: URL,
                                currentEdit: EditSettings?,
                                cancelFlag: DeliveryCancelFlag)
        async throws -> Result {
        // قالب التصدير بالاسم من المخزن الحي — حذف/إعادة
        // تسمية القالب بعد الإدراج فشل صريح قابل لإعادة
        // المحاولة بعد اختيار قالب، لا قالب بديل بصمت.
        guard let template = ExportTemplateStore.load().first(where: {
            $0.name.caseInsensitiveCompare(task.templateName)
                == .orderedSame
        }) else {
            throw InstantDeliveryError.templateNotFound(task.templateName)
        }

        let preview = loadPreview(task: task, rootURL: rootURL)
        let edit = try resolvedEdit(task: task, preview: preview,
                                    currentEdit: currentEdit)

        var photo = PhotoItem(
            fileName: task.fileName, format: task.format,
            fileSize: task.fileSize, iso: task.iso,
            originalURL: rootURL.appendingPathComponent(
                task.relativePath))
        photo.id = task.photoID
        photo.previewData = preview
        photo.previewSize = CGSize(width: task.previewWidth,
                                   height: task.previewHeight)
        photo.fingerprint = task.fingerprint
        photo.relativePath = task.relativePath
        photo.hasPreview = task.hasPreview
        photo.edit = edit

        let folderLabel = task.destination == .album
            ? task.albumName : task.folderName
        let directory = rootURL
            .appendingPathComponent("Delivery", isDirectory: true)
            .appendingPathComponent(
                sanitizedFolder(folderLabel), isDirectory: true)
        try StorageLayout.ensureDirectory(directory)

        if cancelFlag.isCancelled {
            throw InstantDeliveryError.cancelled
        }
        // الوصفة حُسمت هنا (أوتو/بريست/حالي + نويز) فتُمرر
        // كوصفة جاهزة لمحرك التصدير؛ القالب والعلامة والتصغير
        // والترميز والتحقق كلها من ExportEngine نفسه.
        let job = ExportEngine.Job(
            template: template,
            editSource: .preset(name: sourceLabel(task: task),
                                edit: edit),
            applyNoiseByISO: false,
            sessionName: task.sessionName)
        let exported = try ExportEngine.exportOne(
            photo: photo, sequence: task.sequence,
            job: job, directory: directory)

        if cancelFlag.isCancelled {
            // نسختنا المصدّرة فقط تُحذف؛ الأصل لا يُمس.
            try? FileManager.default.removeItem(at: exported.url)
            throw InstantDeliveryError.cancelled
        }

        if task.destination == .album {
            try await saveToAlbum(fileURL: exported.url,
                                  albumName: task.albumName)
        }
        return .done(
            outputRelativePath: relativePath(of: exported.url,
                                             rootURL: rootURL),
            byteCount: exported.byteCount)
    }

    private static func sourceLabel(task: DeliveryTask) -> String {
        switch task.editSource {
        case .auto: return "أوتو"
        case .preset: return task.presetName
        case .current: return "الحالي"
        }
    }

    /// حسم الوصفة: أوتو بتحليل الصورة، بريست بالاسم من
    /// بريستات المستخدم أو الجاهزة، أو تعديلات الصورة
    /// الحالية من سجلها. ثم نويز: ISO إن طُلب/عُرف، وفي
    /// التكيفي بلا ISO تقدير NoiseEstimator من المعاينة.
    private static func resolvedEdit(task: DeliveryTask,
                                     preview: Data?,
                                     currentEdit: EditSettings?)
        throws -> EditSettings {
        var edit: EditSettings
        switch task.editSource {
        case .auto:
            guard let preview else {
                throw InstantDeliveryError.noPreviewForAuto(task.fileName)
            }
            edit = AutoEnhance.analyze(data: preview, iso: task.iso)
        case .preset:
            let name = task.presetName
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else {
                throw InstantDeliveryError.presetNotChosen
            }
            if let user = PresetStore.load().first(where: {
                $0.name.caseInsensitiveCompare(name) == .orderedSame
            }) {
                edit = user.edit
            } else if let builtIn = PresetLibrary.all.first(where: {
                $0.name.caseInsensitiveCompare(name) == .orderedSame
            }) {
                edit = builtIn.edit
            } else {
                throw InstantDeliveryError.presetNotFound(name)
            }
        case .current:
            // بلا سجل متاح (حُذفت الصورة من الجلسة مثلًا)
            // الوصفة المحايدة = كما استُلمت، بلا اختراع تعديل.
            edit = currentEdit ?? EditSettings()
        }

        switch task.noiseMode {
        case .off:
            break
        case .byISO:
            if let suggestion = NoiseCurve.suggested(iso: task.iso) {
                edit = NoiseCurve.applying(suggestion, to: edit)
            }
        case .adaptive:
            if let suggestion = NoiseEstimator.suggestion(
                iso: task.iso, data: preview) {
                edit = NoiseCurve.applying(suggestion, to: edit)
            }
        }
        return edit
    }

    /// معاينة للتحليل/الأوتو: كاش المعاينات أولًا، ثم
    /// المدمجة من RAW، ثم مولدة منه، ولغير RAW الملف نفسه.
    private static func loadPreview(task: DeliveryTask,
                                    rootURL: URL) -> Data? {
        let cacheURL = StorageLayout.previewCacheURL(
            photoID: task.photoID, root: rootURL)
        if let cached = try? Data(contentsOf: cacheURL) {
            return cached
        }
        let original = rootURL.appendingPathComponent(task.relativePath)
        guard let data = try? Data(contentsOf: original,
                                   options: [.mappedIfSafe])
        else { return nil }
        if RawFormat.isRaw(extension: task.format) {
            return EmbeddedPreviewExtractor.extract(from: data)?.data
                ?? RawEngine.generatedPreview(url: original)?.data
        }
        #if canImport(UIKit)
        return UIImage(data: data) != nil ? data : nil
        #else
        return data
        #endif
    }

    private static func sanitizedFolder(_ name: String) -> String {
        let clean = ExportNaming.sanitized(name)
        return clean.isEmpty ? "تسليم فوري" : clean
    }

    private static func relativePath(of url: URL, rootURL: URL)
        -> String? {
        let rootPath = rootURL.standardizedFileURL.path
        let path = url.standardizedFileURL.path
        guard path.hasPrefix(rootPath + "/") else { return nil }
        return String(path.dropFirst(rootPath.count + 1))
    }

    /// حفظ حقيقي في ألبوم صور باسم مضبوط: بحث عن ألبوم
    /// بنفس العنوان أو إنشاؤه، ثم إضافة الأصل المصدّر إليه.
    /// يحتاج إذن قراءة/كتابة لأن البحث عن الألبوم بالاسم
    /// لا يتاح بإذن الإضافة فقط — الرفض فشل صريح.
    private static func saveToAlbum(fileURL: URL,
                                    albumName: String) async throws {
        let title = albumName
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let albumTitle = title.isEmpty ? "وصلة — تسليم فوري" : title
        let status = await PHPhotoLibrary.requestAuthorization(
            for: .readWrite)
        guard status == .authorized || status == .limited else {
            throw InstantDeliveryError.albumPermissionDenied
        }
        let options = PHFetchOptions()
        options.predicate = NSPredicate(
            format: "title == %@", albumTitle)
        let existing = PHAssetCollection.fetchAssetCollections(
            with: .album, subtype: .any, options: options).firstObject
        do {
            try await PHPhotoLibrary.shared().performChanges {
                guard let assetRequest = PHAssetChangeRequest
                        .creationRequestForAssetFromImage(
                            atFileURL: fileURL),
                      let placeholder =
                        assetRequest.placeholderForCreatedAsset
                else { return }
                if let existing {
                    PHAssetCollectionChangeRequest(for: existing)?
                        .addAssets([placeholder] as NSArray)
                } else {
                    let collectionRequest =
                        PHAssetCollectionChangeRequest
                        .creationRequestForAssetCollection(
                            withTitle: albumTitle)
                    collectionRequest.addAssets(
                        [placeholder] as NSArray)
                }
            }
        } catch {
            throw InstantDeliveryError.albumSaveFailed(
                error.localizedDescription)
        }
    }
}
