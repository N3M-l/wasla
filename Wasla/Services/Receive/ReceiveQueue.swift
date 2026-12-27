import Foundation

/// طابور استقبال متسلسل — المرحلة 04.
///
/// يستقبل ملفات اكتمل وصولها (من خادم FTP أو أي مصدر آخر) ويعالجها
/// واحدًا واحدًا بترتيب وقت الالتقاط: بصمة محتوى أولًا، فمنع تكرار
/// قبل الحفظ، ثم الحفظ الفعلي عبر معالج يمرره التكامل
/// (`SessionImporter.importOne` مع إنشاء سجل الصورة في الجلسة).
///
/// حدود صدق:
/// - الطابور في الذاكرة: إغلاق التطبيق يفقده. الملفات المؤقتة تبقى
///   على القرص لكن إعادة إدراجها بعد إعادة التشغيل مسؤولية تكامل
///   لاحقة، لا يدّعيها هذا الكود. الاستئناف هنا إيقاف/استئناف
///   وإعادة محاولة داخل الجلسة الحية.
/// - الإلغاء تعاوني: يوقف المعالج الذي يحترم إلغاء Task؛ إن أكمل
///   المعالج الحفظ رغم الإلغاء فالحالة «اكتمل» بصدق لا «أُلغي».
/// - سرعة الاستقبال تُغذى من أحداث تقدم FTP عبر
///   `recordReceivedBytes`، وسرعة المعالجة من بايتات العناصر
///   الفعلية؛ كلتاهما محسوبة من بايتات حقيقية لا مقدّرة.

enum ReceiveItemState: String, Equatable, Sendable {
    case waiting
    case processing
    case completed
    case failed
    case duplicate
    case cancelled

    var arabicName: String {
        switch self {
        case .waiting: return "منتظر"
        case .processing: return "جارٍ"
        case .completed: return "اكتمل"
        case .failed: return "فشل"
        case .duplicate: return "مكرر"
        case .cancelled: return "أُلغي"
        }
    }
}

/// عنصر استقبال واحد. `sourceURL` ملف مؤقت ملكيته للطابور حتى
/// اكتمال المعالجة؛ حذفه بعد الحفظ أو الرفض مسؤولية المعالج/التكامل
/// لأن الطابور لا يعرف إن كان المصدر مؤقتًا أم أصلًا خارجيًا.
struct ReceiveItem: Identifiable, Equatable, Sendable {
    var id: UUID
    var fileName: String
    var sourceURL: URL
    var fileSize: Int64
    var kind: ReceiveFileKind
    var pairKey: String?
    /// وقت الالتقاط من EXIF إن توفر، وإلا nil فيُرتب بوقت الوصول.
    var captureDate: Date?
    var receivedAt: Date
    var isProtected: Bool?
    var rating: Int?
    var state: ReceiveItemState
    var progressBytes: Int64
    var fingerprint: String?
    var attempts: Int
    var failureMessage: String?
    var savedPhotoID: UUID?

    init(id: UUID = UUID(), fileName: String, sourceURL: URL, fileSize: Int64,
         captureDate: Date? = nil, receivedAt: Date = Date(),
         isProtected: Bool? = nil, rating: Int? = nil) {
        self.id = id
        self.fileName = fileName
        self.sourceURL = sourceURL
        self.fileSize = fileSize
        self.kind = ReceiveLogic.classify(fileName: fileName)
        self.pairKey = ReceiveLogic.pairKey(fileName: fileName)
        self.captureDate = captureDate
        self.receivedAt = receivedAt
        self.isProtected = isProtected
        self.rating = rating
        self.state = .waiting
        self.progressBytes = 0
        self.fingerprint = nil
        self.attempts = 0
        self.failureMessage = nil
        self.savedPhotoID = nil
    }

    /// عنصر من ملف سلّمه خادم FTP.
    init(receivedFile: FTPReceivedFile, captureDate: Date? = nil,
         isProtected: Bool? = nil, rating: Int? = nil) {
        self.init(fileName: receivedFile.fileName,
                  sourceURL: receivedFile.temporaryURL,
                  fileSize: receivedFile.fileSize,
                  captureDate: captureDate,
                  receivedAt: receivedFile.receivedAt,
                  isProtected: isProtected, rating: rating)
        kind = receivedFile.kind
    }

    var progressFraction: Double {
        ReceiveLogic.progressFraction(receivedBytes: progressBytes,
                                      totalBytes: fileSize)
    }
}

/// نتيجة المعالج الفعلي للحفظ.
enum ReceiveProcessResult: Equatable, Sendable {
    /// حُفظ في الجلسة؛ البصمة بصمة المحتوى المحسوبة، ومعرّف
    /// الصورة إن أنشأ التكامل سجلًا لها.
    case saved(fingerprint: String, photoID: UUID?)
    /// اكتشف الحفظ نفسه أنه مكرر في الجلسة.
    case duplicate
}

/// معالج حفظ عنصر واحد. يستلم العنصر وبصمته محسوبة سلفًا، وردّ
/// تقدم اختياري بالبايتات المعالجة. يرمي خطأ عربيًا عند الفشل.
typealias ReceiveProcessor = @Sendable (
    _ item: ReceiveItem,
    _ reportProgress: @escaping @Sendable (Int64) -> Void
) async throws -> ReceiveProcessResult

/// أحداث الطابور للواجهة — إشعارات نجاح/فشل عبر callback فقط،
/// بلا UNUserNotificationCenter هنا (قرار تكامل لاحق).
enum ReceiveQueueEvent: Sendable {
    case itemUpdated(ReceiveItem)
    case itemCompleted(ReceiveItem)
    case itemFailed(item: ReceiveItem, message: String)
    case itemDuplicate(ReceiveItem)
    case queueDrained
    case pausedChanged(isPaused: Bool)
}

enum ReceiveEnqueueOutcome: Equatable, Sendable {
    case enqueued(ReceiveItem)
    case rejected(fileName: String, reason: ReceiveRejection)
}

/// ملخص عددي حقيقي لحالة الطابور.
struct ReceiveQueueSummary: Equatable, Sendable {
    var waiting = 0
    var processing = 0
    var completed = 0
    var failed = 0
    var duplicate = 0
    var cancelled = 0
    var totalBytes: Int64 = 0
    var completedBytes: Int64 = 0

    var total: Int { waiting + processing + completed + failed + duplicate + cancelled }
    var progressFraction: Double {
        ReceiveLogic.progressFraction(receivedBytes: completedBytes,
                                      totalBytes: totalBytes)
    }
}

/// مجموعة زوج بنفس الاسم الأساسي (RAW+JPEG غالبًا).
struct ReceivePairGroup: Equatable, Sendable {
    var pairKey: String
    var itemIDs: [UUID]
    var hasRaw: Bool
    var hasJPEG: Bool
    var isCompletePair: Bool { hasRaw && hasJPEG }
}

actor ReceiveQueue {
    private var items: [ReceiveItem] = []
    private var knownFingerprints: Set<String>
    private let policy: ReceivePolicy
    private let processor: ReceiveProcessor
    private let fingerprintProvider: @Sendable (URL) throws -> String
    private let onEvent: @Sendable (ReceiveQueueEvent) -> Void
    private let now: @Sendable () -> Date
    private let maxAttempts: Int
    private let retryDelaySeconds: TimeInterval

    private var paused = false
    private var loopTask: Task<Void, Never>?
    private var currentItemID: UUID?
    private var cancelCurrentRequested = false
    private var drainWaiters: [CheckedContinuation<Void, Never>] = []

    private var receivedCumulativeBytes: Int64 = 0
    private var receivedSamples: [ReceiveLogic.SpeedSample] = []
    private var processedCumulativeBytes: Int64 = 0
    private var processedSamples: [ReceiveLogic.SpeedSample] = []
    private var lastProgressByItem: [UUID: Int64] = [:]

    /// - Parameters:
    ///   - knownFingerprints: بصمات صور الجلسة الموجودة أصلًا،
    ///     لمنع تكرار قبل الحفظ.
    ///   - maxAttempts: محاولات تلقائية لكل عنصر قبل «فشل»
    ///     (1 يعني بلا إعادة تلقائية؛ إعادة المحاولة اليدوية متاحة
    ///     دائمًا عبر `retry`/`retryFailed`).
    init(policy: ReceivePolicy = ReceivePolicy(),
         knownFingerprints: Set<String> = [],
         maxAttempts: Int = 1,
         retryDelaySeconds: TimeInterval = 2,
         processor: @escaping ReceiveProcessor,
         fingerprintProvider: @escaping @Sendable (URL) throws -> String = {
             try FileFingerprint.fingerprint(ofFileAt: $0)
         },
         onEvent: @escaping @Sendable (ReceiveQueueEvent) -> Void = { _ in },
         now: @escaping @Sendable () -> Date = { Date() }) {
        self.policy = policy
        self.knownFingerprints = knownFingerprints
        self.maxAttempts = max(1, maxAttempts)
        self.retryDelaySeconds = max(0, retryDelaySeconds)
        self.processor = processor
        self.fingerprintProvider = fingerprintProvider
        self.onEvent = onEvent
        self.now = now
    }

    // MARK: - إدراج

    /// إدراج عنصر بعد تحقق قبول كامل (اسم/صيغة/حجم/فلتر).
    /// الرفض صريح بسبب عربي، ولا يدخل الطابور.
    @discardableResult
    func enqueue(_ item: ReceiveItem) -> ReceiveEnqueueOutcome {
        if let existing = items.first(where: { $0.id == item.id }) {
            return .enqueued(existing)
        }
        let decision = ReceiveLogic.decide(
            candidate: ReceiveCandidate(fileName: item.fileName,
                                        fileSize: item.fileSize,
                                        isProtected: item.isProtected,
                                        rating: item.rating),
            policy: policy)
        switch decision {
        case .reject(let reason):
            return .rejected(fileName: item.fileName, reason: reason)
        case .accept(let kind, let sanitizedName):
            var accepted = item
            accepted.fileName = sanitizedName
            accepted.kind = kind
            accepted.pairKey = ReceiveLogic.pairKey(fileName: sanitizedName)
            accepted.state = .waiting
            accepted.progressBytes = 0
            accepted.failureMessage = nil
            items.append(accepted)
            sortItems()
            onEvent(.itemUpdated(accepted))
            startLoopIfNeeded()
            return .enqueued(accepted)
        }
    }

    @discardableResult
    func enqueue(contentsOf newItems: [ReceiveItem]) -> [ReceiveEnqueueOutcome] {
        newItems.map { enqueue($0) }
    }

    // MARK: - حالة ولقطات

    /// كل العناصر بترتيب وقت الالتقاط (ثم الوصول ثم الاسم).
    func snapshot() -> [ReceiveItem] { items }

    func item(id: UUID) -> ReceiveItem? {
        items.first { $0.id == id }
    }

    func summary() -> ReceiveQueueSummary {
        var summary = ReceiveQueueSummary()
        for item in items {
            switch item.state {
            case .waiting: summary.waiting += 1
            case .processing: summary.processing += 1
            case .completed:
                summary.completed += 1
                summary.completedBytes += item.fileSize
            case .failed: summary.failed += 1
            case .duplicate: summary.duplicate += 1
            case .cancelled: summary.cancelled += 1
            }
            summary.totalBytes += item.fileSize
        }
        return summary
    }

    var isPaused: Bool { paused }

    /// مجموعات الأزواج (نفس الاسم الأساسي، عنصران فأكثر).
    func pairGroups() -> [ReceivePairGroup] {
        var byKey: [String: [ReceiveItem]] = [:]
        for item in items {
            guard let key = item.pairKey else { continue }
            byKey[key, default: []].append(item)
        }
        return byKey
            .filter { $0.value.count >= 2 }
            .map { key, group in
                ReceivePairGroup(
                    pairKey: key,
                    itemIDs: group.map(\.id),
                    hasRaw: group.contains { $0.kind == .raw },
                    hasJPEG: group.contains { $0.kind == .jpeg })
            }
            .sorted { $0.pairKey < $1.pairKey }
    }

    func pairedItemIDs(for itemID: UUID) -> [UUID] {
        guard let item = item(id: itemID), let key = item.pairKey else { return [] }
        return items.filter { $0.pairKey == key && $0.id != itemID }.map(\.id)
    }

    // MARK: - تحكم

    /// إيقاف مؤقت: العنصر الجاري يكمل، ولا يبدأ غيره حتى الاستئناف.
    func pause() {
        guard !paused else { return }
        paused = true
        onEvent(.pausedChanged(isPaused: true))
    }

    func resume() {
        guard paused else { return }
        paused = false
        onEvent(.pausedChanged(isPaused: false))
        startLoopIfNeeded()
    }

    /// إلغاء العنصر الجاري فقط (تعاونيًا)؛ الباقي يستمر.
    func cancelCurrent() {
        guard currentItemID != nil else { return }
        cancelCurrentRequested = true
        loopTask?.cancel()
    }

    /// إلغاء كل شيء: المنتظر يصبح «أُلغي» والجاري يُلغى تعاونيًا.
    /// إعادة المحاولة اليدوية تحيي الملغى لاحقًا.
    func cancelAll() {
        for index in items.indices where items[index].state == .waiting {
            items[index].state = .cancelled
            onEvent(.itemUpdated(items[index]))
        }
        cancelCurrent()
        checkDrained()
    }

    /// إعادة محاولة عنصر فاشل أو ملغى. يعيد false لغيرهما.
    @discardableResult
    func retry(itemID: UUID) -> Bool {
        guard let index = items.firstIndex(where: { $0.id == itemID }),
              items[index].state == .failed || items[index].state == .cancelled
        else { return false }
        items[index].state = .waiting
        items[index].progressBytes = 0
        items[index].failureMessage = nil
        sortItems()
        if let updated = item(id: itemID) { onEvent(.itemUpdated(updated)) }
        startLoopIfNeeded()
        return true
    }

    /// إعادة محاولة كل الفاشل والملغى؛ يعيد عددها.
    @discardableResult
    func retryFailed() -> Int {
        let ids = items
            .filter { $0.state == .failed || $0.state == .cancelled }
            .map(\.id)
        return ids.reduce(0) { $0 + (retry(itemID: $1) ? 1 : 0) }
    }

    /// إزالة عنصر غير جارٍ من الطابور. لا يحذف ملفه المصدر.
    @discardableResult
    func remove(itemID: UUID) -> Bool {
        guard let index = items.firstIndex(where: { $0.id == itemID }),
              items[index].state != .processing else { return false }
        items.remove(at: index)
        lastProgressByItem[itemID] = nil
        checkDrained()
        return true
    }

    /// مسح المكتمل والمكرر من القائمة؛ يعيد عددها.
    @discardableResult
    func clearFinished() -> Int {
        let before = items.count
        items.removeAll { $0.state == .completed || $0.state == .duplicate }
        checkDrained()
        return before - items.count
    }

    /// تحديث بصمات الجلسة المعروفة (مثلًا بعد تحميل صورها).
    func setKnownFingerprints(_ fingerprints: Set<String>) {
        knownFingerprints = fingerprints
    }

    func addKnownFingerprints(_ fingerprints: Set<String>) {
        knownFingerprints.formUnion(fingerprints)
    }

    /// انتظار فراغ الطابور (لا منتظر ولا جارٍ). إن كان موقوفًا
    /// مؤقتًا وفيه منتظر فلن يعود حتى الاستئناف أو الإلغاء.
    func waitUntilDrained() async {
        if !items.contains(where: { $0.state == .waiting || $0.state == .processing }) {
            return
        }
        await withCheckedContinuation { continuation in
            drainWaiters.append(continuation)
        }
    }

    // MARK: - سرعة من بايتات فعلية

    /// تغذية سرعة الاستقبال من تقدم FTP: فرق بايتات وصل فعلًا.
    func recordReceivedBytes(delta: Int64) {
        guard delta > 0 else { return }
        let timestamp = now()
        if receivedSamples.isEmpty {
            receivedSamples.append(.init(date: timestamp,
                                         cumulativeBytes: receivedCumulativeBytes))
        }
        receivedCumulativeBytes += delta
        receivedSamples.append(.init(date: timestamp,
                                     cumulativeBytes: receivedCumulativeBytes))
        pruneSamples(&receivedSamples, now: timestamp)
    }

    func receiveSpeedBytesPerSecond(window: TimeInterval = 5) -> Double {
        ReceiveLogic.windowedBytesPerSecond(samples: receivedSamples,
                                            window: window, now: now())
    }

    func processingSpeedBytesPerSecond(window: TimeInterval = 5) -> Double {
        ReceiveLogic.windowedBytesPerSecond(samples: processedSamples,
                                            window: window, now: now())
    }

    private func recordProcessedBytes(delta: Int64) {
        guard delta > 0 else { return }
        let timestamp = now()
        if processedSamples.isEmpty {
            processedSamples.append(.init(date: timestamp,
                                          cumulativeBytes: processedCumulativeBytes))
        }
        processedCumulativeBytes += delta
        processedSamples.append(.init(date: timestamp,
                                      cumulativeBytes: processedCumulativeBytes))
        pruneSamples(&processedSamples, now: timestamp)
    }

    private func pruneSamples(_ samples: inout [ReceiveLogic.SpeedSample], now: Date) {
        // احتفظ بآخر دقيقتين فقط حتى لا تنمو العينات بلا حد.
        samples.removeAll { now.timeIntervalSince($0.date) > 120 }
    }

    // MARK: - حلقة المعالجة المتسلسلة

    private func sortItems() {
        items = ReceiveLogic.sortedByCaptureOrder(
            items,
            captureDate: { $0.captureDate },
            receivedAt: { $0.receivedAt },
            fileName: { $0.fileName })
    }

    private func startLoopIfNeeded() {
        guard !paused, loopTask == nil else { return }
        guard items.contains(where: { $0.state == .waiting }) else {
            checkDrained()
            return
        }
        loopTask = Task { await self.runLoop() }
    }

    private func runLoop() async {
        while !paused,
              let next = items.first(where: { $0.state == .waiting }) {
            await processItem(id: next.id)
            if Task.isCancelled {
                // مهمة ملغاة لا تصلح لعنصر جديد (ستلغي معالجه فورًا):
                // اخرج وأعد البدء بمهمة نظيفة إن بقي منتظر.
                break
            }
        }
        loopTask = nil
        currentItemID = nil
        if !paused, items.contains(where: { $0.state == .waiting }) {
            startLoopIfNeeded()
        } else {
            checkDrained()
            if !items.contains(where: {
                $0.state == .waiting || $0.state == .processing
            }) {
                onEvent(.queueDrained)
            }
        }
    }

    private func processItem(id: UUID) async {
        guard let index = items.firstIndex(where: { $0.id == id }),
              items[index].state == .waiting else { return }
        items[index].state = .processing
        items[index].attempts += 1
        items[index].progressBytes = 0
        items[index].failureMessage = nil
        currentItemID = id
        cancelCurrentRequested = false
        lastProgressByItem[id] = 0
        onEvent(.itemUpdated(items[index]))
        let snapshot = items[index]

        // 1) بصمة قبل الحفظ، خارج الـ actor حتى لا تتجمد الإدراجات.
        let fingerprint: String
        do {
            let provider = fingerprintProvider
            let sourceURL = snapshot.sourceURL
            fingerprint = try await Task.detached(priority: .utility) {
                try provider(sourceURL)
            }.value
        } catch {
            await finishWithFailure(id: id, message:
                "تعذّرت قراءة «\(snapshot.fileName)» لحساب بصمته: \(error.localizedDescription)")
            return
        }

        if Task.isCancelled || cancelCurrentRequested {
            finishCancelled(id: id)
            return
        }

        // 2) منع تكرار بالبصمة قبل أي حفظ.
        updateItem(id: id) { $0.fingerprint = fingerprint }
        if knownFingerprints.contains(fingerprint) {
            updateItem(id: id) { $0.state = .duplicate }
            if let updated = item(id: id) {
                onEvent(.itemUpdated(updated))
                onEvent(.itemDuplicate(updated))
            }
            currentItemID = nil
            return
        }

        // 3) الحفظ الفعلي عبر معالج التكامل.
        guard let processingItem = item(id: id) else {
            currentItemID = nil
            return
        }
        do {
            let result = try await processor(processingItem) { [weak self] bytes in
                guard let self else { return }
                Task { await self.noteProgress(itemID: id, bytes: bytes) }
            }
            switch result {
            case .saved(let savedFingerprint, let photoID):
                knownFingerprints.insert(fingerprint)
                knownFingerprints.insert(savedFingerprint)
                let alreadyCounted = lastProgressByItem[id] ?? 0
                recordProcessedBytes(delta: max(0, snapshot.fileSize - alreadyCounted))
                updateItem(id: id) {
                    $0.state = .completed
                    $0.progressBytes = $0.fileSize
                    $0.savedPhotoID = photoID
                    $0.failureMessage = nil
                }
                if let updated = item(id: id) {
                    onEvent(.itemUpdated(updated))
                    onEvent(.itemCompleted(updated))
                }
            case .duplicate:
                knownFingerprints.insert(fingerprint)
                updateItem(id: id) { $0.state = .duplicate }
                if let updated = item(id: id) {
                    onEvent(.itemUpdated(updated))
                    onEvent(.itemDuplicate(updated))
                }
            }
        } catch is CancellationError {
            finishCancelled(id: id)
            return
        } catch {
            let message = (error as? LocalizedError)?.errorDescription
                ?? "فشل حفظ «\(snapshot.fileName)»: \(error.localizedDescription)"
            await finishWithFailure(id: id, message: message)
            return
        }
        currentItemID = nil
    }

    private func finishCancelled(id: UUID) {
        updateItem(id: id) {
            $0.state = .cancelled
            $0.failureMessage = "أُلغيت معالجة «\($0.fileName)»."
        }
        if let updated = item(id: id) { onEvent(.itemUpdated(updated)) }
        currentItemID = nil
    }

    private func finishWithFailure(id: UUID, message: String) async {
        guard let current = item(id: id) else {
            currentItemID = nil
            return
        }
        if current.attempts < maxAttempts, !cancelCurrentRequested {
            // إعادة تلقائية ضمن الحد: يعود منتظرًا وتلتقطه الحلقة.
            updateItem(id: id) {
                $0.state = .waiting
                $0.progressBytes = 0
                $0.failureMessage = message
            }
            if let updated = item(id: id) { onEvent(.itemUpdated(updated)) }
            if retryDelaySeconds > 0 {
                // انتظار فعلي قابل للإلغاء داخل الحلقة المتسلسلة:
                // لا يبدأ عنصر آخر قبل انقضائه، والإلغاء أثناءه
                // يحوّل العنصر إلى «أُلغي» بدل إعادة محاولته.
                currentItemID = id
                do {
                    try await Task.sleep(
                        nanoseconds: UInt64(retryDelaySeconds * 1_000_000_000))
                } catch {
                    if cancelCurrentRequested {
                        finishCancelled(id: id)
                        return
                    }
                }
            }
            currentItemID = nil
            return
        }
        updateItem(id: id) {
            $0.state = .failed
            $0.failureMessage = message
        }
        if let updated = item(id: id) {
            onEvent(.itemUpdated(updated))
            onEvent(.itemFailed(item: updated, message: message))
        }
        currentItemID = nil
    }

    private func noteProgress(itemID: UUID, bytes: Int64) {
        guard let index = items.firstIndex(where: { $0.id == itemID }),
              items[index].state == .processing else { return }
        let clamped = min(max(0, bytes), items[index].fileSize)
        let previous = lastProgressByItem[itemID] ?? 0
        if clamped > previous {
            recordProcessedBytes(delta: clamped - previous)
            lastProgressByItem[itemID] = clamped
        }
        items[index].progressBytes = clamped
        onEvent(.itemUpdated(items[index]))
    }

    private func updateItem(id: UUID, mutate: (inout ReceiveItem) -> Void) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        mutate(&items[index])
    }

    private func checkDrained() {
        guard !items.contains(where: {
            $0.state == .waiting || $0.state == .processing
        }) else { return }
        let waiters = drainWaiters
        drainWaiters.removeAll()
        waiters.forEach { $0.resume() }
    }
}
