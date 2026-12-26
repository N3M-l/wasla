import Foundation
import SwiftData

/// منسّق محرك ربط الكاميرات — المرحلة 03.
/// يجمع تنفيذات عائلات البروتوكول (PTP/IP، FTP/FTPS، USB) خلف حالة
/// واحدة للواجهة: اكتشاف، اتصال، قدرات معلنة من الكاميرا، تصفح
/// بطاقة، نقل إلى جلسة المرحلة 02، وإعادة اتصال تلقائي للكاميرات
/// المحفوظة أثناء عمل التطبيق في المقدمة (قيود iOS في الخلفية
/// موثقة في README — لا وعد باستقبال والهاتف مقفل).
@MainActor
final class CameraEngine: ObservableObject {
    enum State: Equatable {
        case idle
        case discovering
        case connecting(String)
        case connected
        case browsing
        case transferring
        case failed(String)
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var discoveredNetwork: [DiscoveredCamera] = []
    @Published private(set) var discoveredUSB: [DiscoveredCamera] = []
    @Published private(set) var connected: ConnectedCameraInfo?
    @Published private(set) var files: [CameraFileInfo] = []
    @Published private(set) var filesTruncated = false
    @Published private(set) var progressText = ""
    @Published private(set) var transferFraction: Double?
    @Published var statusMessage: String?
    @Published var errorMessage: String?

    private let ptpClient = PTPIPClient()
    private let ftpClient = FTPClient()
    private let usbClient = USBCameraClient()
    private let discovery = DiscoveryService()
    let secrets: SecretStore

    private var activeTransport: CameraTransportKind?
    private var operationTask: Task<Void, Never>?
    private var reconnectTask: Task<Void, Never>?
    private var lastSavedCameraID: UUID?
    private var lastSavedCamera: SavedCameraRecord?

    init(secrets: SecretStore = KeychainSecretStore()) {
        self.secrets = secrets
    }

    var isConnected: Bool { connected != nil }
    var isBusy: Bool {
        switch state {
        case .connecting, .browsing, .transferring: return true
        default: return false
        }
    }

    // MARK: - اكتشاف

    func startDiscovery() {
        state = .discovering
        discovery.start { [weak self] cameras in
            Task { @MainActor in self?.discoveredNetwork = cameras }
        }
        usbClient.startDiscovery { [weak self] cameras in
            Task { @MainActor in self?.discoveredUSB = cameras }
        }
    }

    func stopDiscovery() {
        discovery.stop()
        usbClient.stopDiscovery()
        if state == .discovering { state = connected == nil ? .idle : .connected }
    }

    // MARK: - اتصال

    /// اتصال بكاميرا مكتشفة: Bonjour يُحل عنوانها أولًا، وUSB مباشرة.
    func connect(discovered camera: DiscoveredCamera) {
        operationTask?.cancel()
        operationTask = Task { [weak self] in
            guard let self else { return }
            do {
                state = .connecting(camera.name)
                errorMessage = nil
                let info: ConnectedCameraInfo
                switch camera.transport {
                case .usb:
                    info = try await usbClient.connect(id: camera.id)
                case .ptpIP, .ftp, .ftps:
                    var host = camera.host
                    var port = camera.port
                    if host == nil, let serviceType = camera.serviceType {
                        let resolved = try await DiscoveryService.resolve(
                            serviceName: camera.name, serviceType: serviceType)
                        host = resolved.host
                        port = resolved.port
                    }
                    guard let host else {
                        throw CameraEngineError.invalidHost(camera.name)
                    }
                    info = try await connectNetwork(
                        transport: camera.transport, host: host, port: port,
                        username: "", password: "")
                }
                finishConnect(info, transport: camera.transport, savedID: nil)
            } catch is CancellationError {
                state = connected == nil ? .idle : .connected
            } catch {
                fail(error)
            }
        }
    }

    /// اتصال بكاميرا محفوظة (يدوي/مقترنة) — كلمة المرور من Keychain.
    func connect(saved camera: SavedCameraRecord) {
        operationTask?.cancel()
        let password = secrets.read(account: camera.id.uuidString) ?? ""
        operationTask = Task { [weak self] in
            guard let self else { return }
            do {
                state = .connecting(camera.name)
                errorMessage = nil
                let info = try await connectNetwork(
                    transport: camera.transport, host: camera.host, port: camera.port,
                    username: camera.username, password: password)
                camera.lastConnectedAt = Date()
                camera.lastSeenDescription = info.displayName
                finishConnect(info, transport: camera.transport, savedID: camera.id)
                if camera.autoReconnect {
                    lastSavedCamera = camera
                    scheduleReconnect()
                }
            } catch is CancellationError {
                state = connected == nil ? .idle : .connected
            } catch {
                fail(error)
                if camera.autoReconnect {
                    lastSavedCamera = camera
                    scheduleReconnect()
                }
            }
        }
    }

    private func connectNetwork(transport: CameraTransportKind, host: String,
                                port: Int, username: String,
                                password: String) async throws -> ConnectedCameraInfo {
        switch transport {
        case .ptpIP:
            return try await ptpClient.connect(host: host, port: port)
        case .ftp:
            return try await ftpClient.connect(
                host: host, port: port, useTLS: false,
                username: username.isEmpty ? "anonymous" : username,
                password: password)
        case .ftps:
            return try await ftpClient.connect(
                host: host, port: port, useTLS: true,
                username: username, password: password)
        case .usb:
            throw CameraEngineError.protocolError("USB لا يتصل بعنوان شبكة")
        }
    }

    private func finishConnect(_ info: ConnectedCameraInfo,
                               transport: CameraTransportKind, savedID: UUID?) {
        connected = info
        activeTransport = transport
        lastSavedCameraID = savedID
        files = []
        filesTruncated = false
        state = .connected
        statusMessage = "متصلة: \(info.displayName) عبر \(transport.arabicName). "
            + "الحالة تبقى «يحتاج اختبار جهاز» حتى ينجح تصفح ونقل فعليان على هذا الجسم."
    }

    func disconnect() {
        operationTask?.cancel()
        reconnectTask?.cancel()
        ptpClient.disconnect()
        ftpClient.disconnect()
        usbClient.disconnect()
        connected = nil
        activeTransport = nil
        files = []
        state = .idle
        statusMessage = "قُطع الاتصال بالكاميرا."
    }

    /// إعادة اتصال تلقائي بتراجع متدرج ما دام التطبيق في المقدمة
    /// والكاميرا المحفوظة مفعّلة الخيار. iOS يوقف الشبكة في الخلفية
    /// غالبًا، فلا وعد هنا خارج المقدمة.
    private func scheduleReconnect() {
        reconnectTask?.cancel()
        reconnectTask = Task { [weak self] in
            var delay: UInt64 = 5
            for _ in 0..<6 {
                try? await Task.sleep(nanoseconds: delay * 1_000_000_000)
                guard let self, !Task.isCancelled else { return }
                if self.connected != nil { return }
                guard let camera = self.lastSavedCamera, camera.autoReconnect else { return }
                self.statusMessage = "محاولة إعادة اتصال تلقائي بـ«\(camera.name)»…"
                self.connect(saved: camera)
                // ننتظر نتيجة المحاولة قبل تراجع أطول
                try? await Task.sleep(nanoseconds: 12_000_000_000)
                if self.connected != nil { return }
                delay = min(delay * 2, 60)
            }
            self?.statusMessage = "تعذّرت إعادة الاتصال التلقائي بعد محاولات. تأكد أن الكاميرا على نفس الشبكة ثم صِل يدويًا."
        }
    }

    // MARK: - تصفح ونقل

    func browseCard() {
        guard let transport = activeTransport, connected != nil else {
            errorMessage = CameraEngineError.notConnected.errorDescription
            return
        }
        operationTask?.cancel()
        operationTask = Task { [weak self] in
            guard let self else { return }
            do {
                state = .browsing
                errorMessage = nil
                progressText = "قراءة قائمة البطاقة…"
                switch transport {
                case .ptpIP:
                    let result = try await ptpClient.listFiles { done, total in
                        Task { @MainActor [weak self] in
                            self?.progressText = "فحص ملفات البطاقة: \(done) من \(total)"
                        }
                    }
                    files = result.files
                    filesTruncated = result.truncated
                case .ftp, .ftps:
                    files = try await ftpClient.listFiles()
                    filesTruncated = false
                case .usb:
                    files = try usbClient.listFiles()
                    filesTruncated = false
                }
                state = .connected
                progressText = ""
                statusMessage = files.isEmpty
                    ? "لا صور ظاهرة على البطاقة بهذه الطريقة. جرّب مجلدًا آخر أو طريقة ربط أخرى."
                    : "على البطاقة \(files.count) صورة قابلة للنقل"
                        + (filesTruncated ? " (القائمة مقصوصة عند الحد الأعلى — انقل ثم حدّث)" : "")
            } catch is CancellationError {
                state = .connected
            } catch {
                fail(error, keepConnected: true)
            }
        }
    }

    /// نقل ملفات مختارة إلى جلسة: تنزيل مؤقت ← تحقق حجم ← استيراد
    /// بنفس مسار المرحلة 02 (بصمة ومكررات ومعاينة) ← سجل محفوظ.
    /// لا نجاح يُعرض قبل حفظ السجل، والمكرر يُبلَّغ ولا يُحذف.
    func transfer(selected: [CameraFileInfo], to session: SessionRecord,
                  existingFingerprints: Set<String>,
                  modelContext: ModelContext) {
        guard let transport = activeTransport, connected != nil else {
            errorMessage = CameraEngineError.notConnected.errorDescription
            return
        }
        guard !selected.isEmpty else { return }
        operationTask?.cancel()
        operationTask = Task { [weak self] in
            guard let self else { return }
            var tally = OperationTally()
            state = .transferring
            errorMessage = nil
            let sessionID = session.id
            var knownFingerprints = existingFingerprints
            for (index, file) in selected.enumerated() {
                if Task.isCancelled { break }
                progressText = "نقل \(index + 1) من \(selected.count): \(file.fileName)"
                transferFraction = 0
                let tempURL = FileManager.default.temporaryDirectory
                    .appendingPathComponent("wasla-camera-\(UUID().uuidString)-\(file.fileName)")
                do {
                    let progress: @Sendable (Int64, Int64) -> Void = { received, total in
                        Task { @MainActor [weak self] in
                            if total > 0 {
                                self?.transferFraction = Double(received) / Double(total)
                            }
                        }
                    }
                    switch transport {
                    case .ptpIP:
                        try await ptpClient.download(file: file, to: tempURL, progress: progress)
                    case .ftp, .ftps:
                        try await ftpClient.download(file: file, to: tempURL, progress: progress)
                    case .usb:
                        try await usbClient.download(file: file, to: tempURL, progress: progress)
                    }
                    let outcome = await Task.detached(priority: .userInitiated) {
                        SessionImporter.importOne(
                            url: tempURL, sessionID: sessionID,
                            existing: knownFingerprints, allowDuplicates: false)
                    }.value
                    try? FileManager.default.removeItem(at: tempURL)
                    switch outcome {
                    case .imported(let imported):
                        let record = PhotoRecord(
                            id: imported.id, sessionID: sessionID,
                            fileName: file.fileName, format: imported.format,
                            fileSize: imported.fileSize,
                            fingerprint: imported.fingerprint,
                            relativePath: imported.relativePath,
                            previewWidth: imported.previewWidth,
                            previewHeight: imported.previewHeight,
                            hasPreview: imported.hasPreview,
                            editJSON: (try? JSONEncoder().encode(EditSettings())) ?? Data())
                        modelContext.insert(record)
                        knownFingerprints.insert(imported.fingerprint)
                        do {
                            try modelContext.save()
                            tally.recordSuccess()
                        } catch {
                            modelContext.delete(record)
                            tally.recordFailure()
                        }
                    case .duplicate:
                        tally.recordSkipped()
                    case .failed:
                        tally.recordFailure()
                    }
                } catch is CancellationError {
                    try? FileManager.default.removeItem(at: tempURL)
                    break
                } catch CameraEngineError.cancelled {
                    try? FileManager.default.removeItem(at: tempURL)
                    break
                } catch {
                    try? FileManager.default.removeItem(at: tempURL)
                    tally.recordFailure()
                    errorMessage = (error as? LocalizedError)?.errorDescription
                        ?? error.localizedDescription
                }
            }
            session.updatedAt = Date()
            try? modelContext.save()
            transferFraction = nil
            progressText = ""
            state = .connected
            statusMessage = tally.summary(action: "النقل إلى «\(session.name)»")
                + " (المتخطى: مكرر موجود في الجلسة أصلًا)"
        }
    }

    func cancelOperation() {
        operationTask?.cancel()
        usbClient.cancelDownload()
        progressText = ""
        transferFraction = nil
        if connected != nil { state = .connected }
    }

    private func fail(_ error: Error, keepConnected: Bool = false) {
        let message = (error as? LocalizedError)?.errorDescription
            ?? error.localizedDescription
        errorMessage = message
        if keepConnected, connected != nil {
            state = .connected
        } else {
            connected = nil
            activeTransport = nil
            state = .failed(message)
        }
        progressText = ""
        transferFraction = nil
    }
}
