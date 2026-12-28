import Foundation
import ImageIO
import SwiftData
import UserNotifications
#if canImport(UIKit)
import UIKit
#endif

/// منسّق الاستقبال الفوري — المرحلة 04.
/// يربط خادم FTP داخل التطبيق بطابور الاستقبال ثم بجلسة المباراة
/// (SessionImporter + PhotoRecord)، ويعرض الحالة للواجهة: تشغيل،
/// عنوان ومنفذ وبيانات دخول لضبط الكاميرا، طابور وسرعة وتقدم،
/// وإشعارات نجاح/فشل. الاستقبال يعمل أثناء التعديل ما دام التطبيق
/// في المقدمة؛ iOS يعلّق الاستماع في الخلفية ولا وعد بخلاف ذلك.
@MainActor
final class ReceiveCoordinator: ObservableObject {
    enum FormatChoice: String, CaseIterable, Identifiable {
        case rawAndJpeg = "RAW + JPEG"
        case jpegOnly = "JPEG فقط"
        case rawOnly = "RAW فقط"
        var id: String { rawValue }
        func allows(_ kind: ReceiveFileKind) -> Bool {
            switch self {
            case .rawAndJpeg: return kind == .raw || kind == .jpeg || kind == .otherImage
            case .jpegOnly: return kind == .jpeg
            case .rawOnly: return kind == .raw
            }
        }
    }

    @Published private(set) var isRunning = false
    @Published private(set) var items: [ReceiveItem] = []
    @Published private(set) var summary = ReceiveQueueSummary()
    @Published private(set) var speedText = ""
    @Published private(set) var statusMessage: String?
    @Published private(set) var errorMessage: String? {
        didSet {
            if let errorMessage, errorMessage != oldValue {
                DiagnosticLog.shared.log(
                    .receive, level: .error,
                    source: sessionName.isEmpty ? "استقبال FTP" : sessionName,
                    message: errorMessage)
            }
        }
    }
    @Published private(set) var localAddress: String?
    @Published var formatChoice: FormatChoice = .rawAndJpeg

    /// خط «التسليم الفوري» بعد الاستقبال: يُدرج فقط هنا،
    /// والتصدير طابور منخفض الأولوية لا ينتظره الاستقبال.
    let delivery = InstantDeliveryManager()

    let username = "wasla"
    let port: UInt16 = 2121
    @Published private(set) var password = ""

    private var server: FTPServer?
    private var queue: ReceiveQueue?
    private var sessionID: UUID?
    private var sessionName = ""
    private weak var modelContext: ModelContext?
    private let secrets: SecretStore = KeychainSecretStore()
    private var lastProgressByFile: [String: Int64] = [:]
    private var speedTimer: Task<Void, Never>?

    var pendingCount: Int { summary.waiting + summary.processing }

    /// ربط المنسّق بجلسة المباراة الحالية قبل التشغيل.
    func configure(session: SessionRecord?, modelContext: ModelContext,
                   knownFingerprints: Set<String>) {
        sessionID = session?.id
        sessionName = session?.name ?? ""
        self.modelContext = modelContext
        // مصدر «الحالي» يقرأ تعديلات السجل وقت تنفيذ التسليم،
        // والتسليم المؤكد يعلّم السجل «صُدّرت» فقط — لا مساس
        // بتعديلات المستخدم ولا بالأصل.
        delivery.currentEditProvider = { [weak self] photoID in
            guard let context = self?.modelContext else { return nil }
            var descriptor = FetchDescriptor<PhotoRecord>(
                predicate: #Predicate { $0.id == photoID })
            descriptor.fetchLimit = 1
            return (try? context.fetch(descriptor))?.first?.edit
        }
        delivery.markExportedProvider = { [weak self] photoID in
            guard let context = self?.modelContext else { return }
            var descriptor = FetchDescriptor<PhotoRecord>(
                predicate: #Predicate { $0.id == photoID })
            descriptor.fetchLimit = 1
            guard let record = (try? context.fetch(descriptor))?.first
            else { return }
            record.exportedAt = Date()
            try? context.save()
        }
        if let queue {
            Task { await queue.setKnownFingerprints(knownFingerprints) }
        }
        if password.isEmpty {
            password = secrets.read(account: "wasla.ftp.receive") ?? ""
        }
        localAddress = Self.localIPv4Address()
    }

    func start() {
        guard !isRunning else { return }
        guard sessionID != nil, modelContext != nil else {
            errorMessage = "اختر جلسة مباراة أولًا قبل تشغيل الاستقبال."
            return
        }
        if password.isEmpty {
            password = ReceiveLogic.generatePassword()
            do {
                try secrets.save(secret: password, account: "wasla.ftp.receive")
            } catch {
                errorMessage = "تعذّر حفظ كلمة مرور الاستقبال في Keychain، فلم يُشغَّل الخادم."
                password = ""
                return
            }
        }
        let policy = ReceivePolicy(filter: .all, allowOtherImages: true)
        let queue = ReceiveQueue(
            policy: policy, maxAttempts: 2,
            processor: { [weak self] item, report in
                guard let self else { throw ReceiveCoordinatorError.stopped }
                return try await self.process(item: item, report: report)
            },
            onEvent: { [weak self] event in
                Task { @MainActor [weak self] in self?.handle(queueEvent: event) }
            })
        self.queue = queue
        let config = FTPServerConfiguration(
            username: username, password: password, port: port, policy: policy)
        let server = FTPServer(configuration: config) { [weak self] event in
            Task { @MainActor [weak self] in self?.handle(serverEvent: event) }
        }
        self.server = server
        do {
            try server.start()
            isRunning = true
            errorMessage = nil
            localAddress = Self.localIPv4Address()
            statusMessage = "الاستقبال يعمل. اضبط الكاميرا على إرسال FTP إلى هذا الجهاز، وابقَ داخل التطبيق أثناء المباراة."
            requestNotificationPermission()
            startSpeedTimer()
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
            self.server = nil
            self.queue = nil
        }
    }

    func stop() {
        server?.stop()
        server = nil
        isRunning = false
        speedTimer?.cancel()
        speedText = ""
        statusMessage = "أُوقف الاستقبال. الصور المستلمة محفوظة في الجلسة، وما في الطابور يبقى للمعالجة."
    }

    func regeneratePassword() {
        guard !isRunning else {
            errorMessage = "أوقف الاستقبال قبل تغيير كلمة المرور."
            return
        }
        let new = ReceiveLogic.generatePassword()
        do {
            try secrets.save(secret: new, account: "wasla.ftp.receive")
            password = new
            statusMessage = "كلمة مرور جديدة جاهزة — حدّثها في الكاميرا قبل التشغيل."
        } catch {
            errorMessage = "تعذّر حفظ كلمة المرور الجديدة في Keychain."
        }
    }

    func pauseQueue() { Task { await queue?.pause() } }
    func resumeQueue() { Task { await queue?.resume() } }
    func cancelCurrent() { Task { await queue?.cancelCurrent() } }
    func retryFailed() { Task { _ = await queue?.retryFailed(); await refresh() } }
    func clearFinished() { Task { _ = await queue?.clearFinished(); await refresh() } }

    // MARK: - أحداث الخادم والطابور

    private func handle(serverEvent: FTPServerEvent) {
        switch serverEvent {
        case .started(let port):
            statusMessage = "الاستقبال يستمع على المنفذ \(port). الصور تصل إلى جلسة «\(sessionName)» مباشرة."
        case .stopped:
            isRunning = false
        case .clientConnected(let address):
            statusMessage = "اتصلت الكاميرا من \(address)."
        case .clientDisconnected:
            break
        case .authenticationFailed(let address):
            errorMessage = "محاولة دخول فاشلة من \(address). تأكد من اسم المستخدم وكلمة المرور في الكاميرا."
        case .transferProgress(let fileName, let bytes):
            let previous = lastProgressByFile[fileName] ?? 0
            if bytes > previous, let queue {
                let delta = bytes - previous
                Task { await queue.recordReceivedBytes(delta: delta) }
            }
            lastProgressByFile[fileName] = bytes
        case .fileReceived(let file):
            lastProgressByFile[file.fileName] = nil
            guard formatChoice.allows(file.kind) else {
                try? FileManager.default.removeItem(at: file.temporaryURL)
                statusMessage = "رُفض «\(file.fileName)»: خارج اختيار الصيغ (\(formatChoice.rawValue))."
                return
            }
            guard let queue else {
                try? FileManager.default.removeItem(at: file.temporaryURL)
                return
            }
            let item = ReceiveItem(receivedFile: file)
            Task {
                let outcome = await queue.enqueue(item)
                if case .rejected(let name, let reason) = outcome {
                    try? FileManager.default.removeItem(at: file.temporaryURL)
                    await MainActor.run {
                        self.errorMessage = "رُفض «\(name)»: \(reason.arabicMessage)"
                    }
                }
                await self.refresh()
            }
        case .fileRejected(let fileName, let reason):
            lastProgressByFile[fileName] = nil
            errorMessage = "رُفض «\(fileName)»: \(reason)"
            notify(title: "فشل استقبال صورة", body: "\(fileName): \(reason)")
        case .notice(let message):
            statusMessage = message
        case .failed(let message):
            errorMessage = message
            isRunning = false
            notify(title: "توقف الاستقبال", body: message)
        }
    }

    private func handle(queueEvent: ReceiveQueueEvent) {
        Task { await refresh() }
        switch queueEvent {
        case .itemCompleted(let item):
            statusMessage = "وصلت «\(item.fileName)» وحُفظت في جلسة «\(sessionName)»."
        case .itemFailed(let item, let message):
            errorMessage = "فشل حفظ «\(item.fileName)»: \(message)"
            notify(title: "فشل حفظ صورة واردة", body: "\(item.fileName): \(message)")
        case .itemDuplicate(let item):
            statusMessage = "«\(item.fileName)» مكررة موجودة في الجلسة، فلم تُحفظ ثانية."
        case .queueDrained:
            if summary.completed > 0 {
                notify(title: "اكتمل الاستقبال",
                       body: "حُفظت \(summary.completed) صورة في جلسة «\(sessionName)»"
                           + (summary.failed > 0 ? "، وفشلت \(summary.failed)." : "."))
            }
        case .itemUpdated, .pausedChanged:
            break
        }
    }

    private func refresh() async {
        guard let queue else { return }
        items = await queue.snapshot()
        summary = await queue.summary()
    }

    private func startSpeedTimer() {
        speedTimer?.cancel()
        speedTimer = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let self, self.isRunning, let queue = self.queue else { return }
                let speed = await queue.receiveSpeedBytesPerSecond()
                self.speedText = speed > 0
                    ? ReceiveLogic.formattedSpeed(bytesPerSecond: speed) : ""
                await self.refresh()
            }
        }
    }

    // MARK: - الحفظ في الجلسة

    private func process(item: ReceiveItem,
                         report: @escaping @Sendable (Int64) -> Void)
        async throws -> ReceiveProcessResult {
        guard let sessionID, let modelContext else {
            throw ReceiveCoordinatorError.stopped
        }
        let captureDate = Self.captureDate(ofFileAt: item.sourceURL)
        let outcome = await Task.detached(priority: .userInitiated) {
            SessionImporter.importOne(url: item.sourceURL, sessionID: sessionID,
                                      existing: [], allowDuplicates: false)
        }.value
        try? FileManager.default.removeItem(at: item.sourceURL)
        switch outcome {
        case .imported(let imported):
            let record = PhotoRecord(
                id: imported.id, sessionID: sessionID,
                fileName: item.fileName, format: imported.format,
                fileSize: imported.fileSize, iso: imported.iso,
                fingerprint: imported.fingerprint,
                relativePath: imported.relativePath,
                previewWidth: imported.previewWidth,
                previewHeight: imported.previewHeight,
                hasPreview: imported.hasPreview,
                editJSON: (try? JSONEncoder().encode(EditSettings())) ?? Data())
            record.captureDate = captureDate
            record.pairKey = ReceiveLogic.pairKey(fileName: item.fileName)
            record.sourceRaw = "ftp-receive"
            modelContext.insert(record)
            do {
                try modelContext.save()
            } catch {
                modelContext.delete(record)
                throw ReceiveCoordinatorError.saveFailed
            }
            report(item.fileSize)
            // إدراج للتسليم الفوري إن كان مفعّلًا — إدراج فقط،
            // التصدير في طابوره المنخفض ولا ينتظره الاستقبال.
            delivery.enqueue(candidate: DeliveryCandidate(
                photoID: imported.id,
                sessionID: sessionID,
                sessionName: sessionName,
                fileName: item.fileName,
                format: imported.format,
                fingerprint: imported.fingerprint,
                pairKey: record.pairKey,
                relativePath: imported.relativePath,
                iso: imported.iso,
                fileSize: imported.fileSize,
                previewWidth: imported.previewWidth,
                previewHeight: imported.previewHeight,
                hasPreview: imported.hasPreview))
            return .saved(fingerprint: imported.fingerprint, photoID: imported.id)
        case .duplicate:
            return .duplicate
        case .failed:
            throw ReceiveCoordinatorError.importFailed(item.fileName)
        }
    }

    /// وقت الالتقاط من EXIF إن وُجد — الترتيب به، وغيابه يعني
    /// الترتيب بوقت الوصول بصراحة.
    nonisolated static func captureDate(ofFileAt url: URL) -> Date? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil)
                as? [String: Any],
              let exif = props[kCGImagePropertyExifDictionary as String]
                as? [String: Any],
              let text = exif[kCGImagePropertyExifDateTimeOriginal as String]
                as? String else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return formatter.date(from: text)
    }

    // MARK: - عنوان الجهاز وإشعارات

    /// عنوان IPv4 المحلي لعرضه على المستخدم لضبط الكاميرا.
    nonisolated static func localIPv4Address() -> String? {
        var address: String?
        var interfaces: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&interfaces) == 0, let first = interfaces else { return nil }
        defer { freeifaddrs(interfaces) }
        var pointer: UnsafeMutablePointer<ifaddrs>? = first
        while let current = pointer {
            let flags = Int32(current.pointee.ifa_flags)
            if let addr = current.pointee.ifa_addr,
               addr.pointee.sa_family == UInt8(AF_INET),
               flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0 {
                var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(addr, socklen_t(addr.pointee.sa_len),
                               &host, socklen_t(host.count),
                               nil, 0, NI_NUMERICHOST) == 0 {
                    let name = String(cString: host)
                    let iface = String(cString: current.pointee.ifa_name)
                    if iface == "en0" { return name }
                    if address == nil { address = name }
                }
            }
            pointer = current.pointee.ifa_next
        }
        return address
    }

    private func requestNotificationPermission() {
        UNUserNotificationCenter.current()
            .requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private func notify(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(
            identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }
}

enum ReceiveCoordinatorError: LocalizedError, Sendable {
    case stopped
    case saveFailed
    case importFailed(String)

    var errorDescription: String? {
        switch self {
        case .stopped:
            return "توقف الاستقبال قبل حفظ الصورة."
        case .saveFailed:
            return "تعذّر حفظ سجل الصورة في قاعدة الجلسات."
        case .importFailed(let name):
            return "تعذّر استيراد «\(name)» إلى الجلسة (قراءة أو نسخ أو معاينة)."
        }
    }
}
