import Foundation
import ImageCaptureCore

/// ربط USB عبر ImageCaptureCore من Apple (متاح iOS 13+): اكتشاف
/// كاميرات موصلة بكابل، فتح جلسة، تصفح ملفات البطاقة، تنزيلها،
/// وقراءة البطارية إن أعلنها الجهاز.
///
/// حدود iOS الصريحة: لا وصول خام لمنافذ USB ولا PTP حر خارج هذه
/// الواجهة؛ ما يظهر هنا هو ما يسمح به النظام والكاميرا. بعض الأجسام
/// تحتاج وضع USB على «PTP/استيراد صور» لا «تخزين/شحن»، وبعضها لا
/// يظهر أصلًا على آيفون/آيباد. لا حذف من الكاميرا أبدًا.
final class USBCameraClient: NSObject, @unchecked Sendable {
    private let browser = ICDeviceBrowser()
    private var devices: [String: ICCameraDevice] = [:]
    private var connectedDevice: ICCameraDevice?
    private var onDevicesChanged: (@Sendable ([DiscoveredCamera]) -> Void)?
    private var readyContinuation: CheckedContinuation<Void, Error>?
    private var readyGate = ResumeGate()
    private var downloadProgress: Progress?
    /// معلومات جهاز PTP إن قبل الجهاز أوامر PTP عبر USB (مرحلة 09).
    private(set) var deviceInfo: PTPDeviceInfo?
    private var ptpTransactionID: UInt32 = 0
    /// ملفات جديدة ظهرت على الكاميرا (التقاط على الجسم أو عن بعد).
    var onNewItems: (@Sendable ([CameraFileInfo]) -> Void)?

    override init() {
        super.init()
        browser.delegate = self
        // على iOS لا توجد عضوا local/remote في ICDeviceTypeMask؛
        // قناع الكاميرا وحده هو المتاح.
        browser.browsedDeviceTypeMask = .camera
    }

    func startDiscovery(onChange: @escaping @Sendable ([DiscoveredCamera]) -> Void) {
        onDevicesChanged = onChange
        browser.start()
        publishDevices()
    }

    func stopDiscovery() {
        browser.stop()
        onDevicesChanged = nil
    }

    var discovered: [DiscoveredCamera] {
        devices.values.map { device in
            DiscoveredCamera(
                id: "usb:\(deviceKey(device))",
                name: device.name ?? "كاميرا USB",
                brandID: Self.brandID(fromName: device.name ?? ""),
                transport: .usb)
        }.sorted { $0.name < $1.name }
    }

    func connect(id: String) async throws -> ConnectedCameraInfo {
        let key = id.hasPrefix("usb:") ? String(id.dropFirst(4)) : id
        guard let device = devices[key] else {
            throw CameraEngineError.connectionFailed(
                "الكاميرا لم تعد ظاهرة عبر USB. أعد توصيل الكابل وتأكد من وضع USB في الكاميرا.")
        }
        connectedDevice = device
        readyGate = ResumeGate()
        device.delegate = self
        if !device.hasOpenSession {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                readyContinuation = continuation
                device.requestOpenSession()
                DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in
                    guard let self, self.readyGate.claim() else { return }
                    self.readyContinuation?.resume(throwing: CameraEngineError.timedOut(
                        "فتح جلسة USB — قد تكون الكاميرا تفهرس بطاقة كبيرة"))
                    self.readyContinuation = nil
                }
            }
        }
        await probePTP(device: device)
        return info(for: device)
    }

    func disconnect() {
        if let device = connectedDevice, device.hasOpenSession {
            device.requestCloseSession()
        }
        connectedDevice = nil
        deviceInfo = nil
    }

    /// هل يعلن الجهاز قبول أوامر PTP عبر ImageCaptureCore؟
    var canAcceptPTPCommands: Bool {
        guard let device = connectedDevice else { return false }
        return device.capabilities.contains(
            ICDeviceCapability.cameraDeviceCanAcceptPTPCommands.rawValue)
    }

    /// فحص PTP اختياري: GetDeviceInfo فقط إن أعلن الجهاز قبول
    /// الأوامر. فشله لا يكسر الاتصال الأساسي (تصفح/نقل/بطارية).
    private func probePTP(device: ICCameraDevice) async {
        deviceInfo = nil
        guard device.capabilities.contains(
            ICDeviceCapability.cameraDeviceCanAcceptPTPCommands.rawValue)
        else { return }
        if let result = try? await transactRaw(
            operationCode: PTPOperation.getDeviceInfo.rawValue),
           result.response.isOK,
           let info = try? PTPDeviceInfo.parse(result.data) {
            deviceInfo = info
        }
    }

    /// معاملة PTP واحدة عبر USB: حاوية أمر قياسية، وبيانات خارجة
    /// اختيارية، والرد حاوية استجابة قياسية. جلسة ImageCaptureCore
    /// مفتوحة أصلًا فلا نفتح جلسة PTP ثانية هنا.
    func transactRaw(operationCode: UInt16, parameters: [UInt32] = [],
                     dataOut: Data? = nil)
        async throws -> (data: Data, response: PTPOperationResponse) {
        guard let device = connectedDevice else {
            throw CameraEngineError.notConnected
        }
        guard canAcceptPTPCommands else {
            throw CameraEngineError.unsupportedByCamera(
                "أوامر PTP عبر USB على هذا الجهاز")
        }
        ptpTransactionID &+= 1
        if ptpTransactionID == 0 { ptpTransactionID = 1 }
        let tid = ptpTransactionID
        let command = PTPOperationRequest(
            operationCode: operationCode, transactionID: tid,
            parameters: parameters).usbCommandContainer()
        let (responseData, data) = try await withCheckedThrowingContinuation {
            (continuation: CheckedContinuation<(Data, Data), Error>) in
            let gate = ResumeGate()
            device.requestSendPTPCommand(command, outData: dataOut) {
                response, data, error in
                guard gate.claim() else { return }
                if let error {
                    continuation.resume(throwing: CameraEngineError.protocolError(
                        "أمر PTP عبر USB: \(error.localizedDescription)"))
                } else {
                    continuation.resume(returning: (response, data))
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 30) {
                guard gate.claim() else { return }
                continuation.resume(throwing: CameraEngineError.timedOut(
                    "أمر PTP عبر USB"))
            }
        }
        // حاوية الاستجابة: طول، نوع 3، كود رد، معرّف معاملة، معاملات
        guard responseData.count >= 12 else {
            throw CameraEngineError.protocolError(
                "رد PTP عبر USB قصير غير متوقع")
        }
        var reader = PTPReader(data: responseData)
        _ = try reader.u32()
        _ = try reader.u16()
        let rawCode = try reader.u16()
        let responseTID = try reader.u32()
        var responseParams: [UInt32] = []
        while reader.remaining >= 4 {
            responseParams.append(try reader.u32())
        }
        let response = PTPOperationResponse(
            code: PTPResponseCode(rawValue: rawCode) ?? .generalError,
            rawCode: rawCode, transactionID: responseTID,
            parameters: responseParams)
        return (data, response)
    }

    func listFiles() throws -> [CameraFileInfo] {
        guard let device = connectedDevice else { throw CameraEngineError.notConnected }
        let items = device.mediaFiles ?? []
        return items.compactMap { item -> CameraFileInfo? in
            guard let file = item as? ICCameraFile else { return nil }
            let name = file.name ?? file.originalFilename ?? "ملف"
            return CameraFileInfo(
                id: "usbfile:\(name):\(file.fileSize)",
                fileName: CameraInputValidation.safeFileName(name),
                fileSize: Int64(file.fileSize),
                format: (name as NSString).pathExtension.uppercased(),
                captureDate: file.creationDate)
        }
        .filter(\.isImage)
        .sorted { ($0.captureDate ?? .distantPast) > ($1.captureDate ?? .distantPast) }
    }

    func download(file: CameraFileInfo, to destination: URL,
                  progress: @escaping @Sendable (Int64, Int64) -> Void = { _, _ in })
        async throws {
        guard let device = connectedDevice else { throw CameraEngineError.notConnected }
        guard let item = (device.mediaFiles ?? []).first(where: { item in
            guard let candidate = item as? ICCameraFile else { return false }
            let name = candidate.name ?? candidate.originalFilename ?? ""
            return "usbfile:\(name):\(candidate.fileSize)" == file.id
        }) as? ICCameraFile else {
            throw CameraEngineError.protocolError("الملف لم يعد ظاهرًا على الكاميرا — حدّث القائمة")
        }
        let directory = destination.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: destination)
        let options: [ICDownloadOption: Any] = [
            .downloadsDirectoryURL: directory,
            .saveAsFilename: destination.lastPathComponent,
            .overwrite: true,
        ]
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let gate = ResumeGate()
            downloadProgress = item.requestDownload(options: options) { _, error in
                guard gate.claim() else { return }
                if let error {
                    continuation.resume(throwing: CameraEngineError.transferFailed(
                        name: file.fileName, reason: error.localizedDescription))
                } else {
                    continuation.resume()
                }
            }
            // تقدم التنزيل عبر KVO على Progress إن توفر
            if let downloadProgress {
                let observation = downloadProgress.observe(\.fractionCompleted) { value, _ in
                    progress(Int64(value.fractionCompleted * Double(max(file.fileSize, 1))),
                             file.fileSize)
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 600) {
                    observation.invalidate()
                }
            }
        }
        let size = (try? FileManager.default.attributesOfItem(atPath: destination.path)[.size]
            as? NSNumber)?.int64Value ?? 0
        if file.fileSize > 0, size != file.fileSize {
            try? FileManager.default.removeItem(at: destination)
            throw CameraEngineError.sizeMismatch(
                name: file.fileName, expected: file.fileSize, received: size)
        }
    }

    func cancelDownload() {
        // cancelDownload() على الجهاز غير متاحة في iOS؛ إلغاء Progress
        // هو المسار المتاح، ويُتحقق من الحجم بعدها فلا يُحفظ ناقص كنجاح.
        downloadProgress?.cancel()
    }

    // MARK: - داخلي

    private func info(for device: ICCameraDevice) -> ConnectedCameraInfo {
        var caps: CameraCapabilities = [.browseCard, .fileTransfer]
        var battery: Int?
        if device.batteryLevelAvailable {
            caps.insert(.batteryLevel)
            battery = (0...100).contains(device.batteryLevel) ? device.batteryLevel : nil
        }
        if let deviceInfo {
            caps.formUnion(CameraControlCapabilities.derive(deviceInfo: deviceInfo))
        }
        return ConnectedCameraInfo(
            displayName: deviceInfo?.model.isEmpty == false
                ? deviceInfo!.model : (device.name ?? "كاميرا USB"),
            manufacturer: deviceInfo?.manufacturer.isEmpty == false
                ? deviceInfo!.manufacturer : nil,
            model: deviceInfo?.model.isEmpty == false
                ? deviceInfo!.model : device.name,
            serialNumber: nil, // serialNumberString غير متاحة في iOS
            firmwareVersion: deviceInfo?.deviceVersion.isEmpty == false
                ? deviceInfo!.deviceVersion : nil,
            transport: .usb, host: nil,
            capabilities: caps,
            batteryPercent: battery,
            storageDescription: nil)
    }

    private func deviceKey(_ device: ICDevice) -> String {
        // الرقم التسلسلي غير متاح في iOS؛ المفتاح من البائع/المنتج/الاسم.
        return "usb-\(device.usbVendorID)-\(device.usbProductID)-\(device.name ?? "camera")"
    }

    private func publishDevices() {
        onDevicesChanged?(discovered)
    }

    static func brandID(fromName name: String) -> String? {
        let lower = name.lowercased()
        if lower.contains("canon") || lower.contains("eos") { return "canon" }
        if lower.contains("nikon") { return "nikon" }
        if lower.contains("sony") || lower.contains("ilce") { return "sony" }
        if lower.contains("fuji") { return "fujifilm" }
        if lower.contains("panasonic") || lower.contains("lumix") { return "panasonic" }
        if lower.contains("olympus") || lower.contains("om-") { return "om-system" }
        if lower.contains("leica") { return "leica" }
        if lower.contains("pentax") || lower.contains("ricoh") { return "pentax" }
        return nil
    }
}

extension USBCameraClient: ICDeviceBrowserDelegate {
    func deviceBrowser(_ browser: ICDeviceBrowser, didAdd device: ICDevice,
                       moreComing: Bool) {
        if let camera = device as? ICCameraDevice {
            devices[deviceKey(camera)] = camera
            publishDevices()
        }
    }

    func deviceBrowser(_ browser: ICDeviceBrowser, didRemove device: ICDevice,
                       moreGoing: Bool) {
        devices.removeValue(forKey: deviceKey(device))
        publishDevices()
    }
}

extension USBCameraClient: ICCameraDeviceDelegate {
    func deviceDidBecomeReady(_ device: ICDevice) {
        if readyGate.claim() {
            readyContinuation?.resume()
            readyContinuation = nil
        }
    }

    func device(_ device: ICDevice, didOpenSessionWithError error: Error?) {
        if let error, readyGate.claim() {
            readyContinuation?.resume(throwing: CameraEngineError.connectionFailed(
                error.localizedDescription))
            readyContinuation = nil
        }
    }

    func device(_ device: ICDevice, didCloseSessionWithError error: Error?) {}

    func device(_ device: ICDevice, didEncounterError error: Error?) {}

    func cameraDevice(_ camera: ICCameraDevice, didAdd items: [ICCameraItem]) {
        // ملفات جديدة أثناء الاتصال: غالبًا التقاط على الجسم أو عن بعد.
        // تُبلَّغ للمحرك ليدخلها جلسة المباراة إن اختار المستخدم ذلك.
        let files = items.compactMap { item -> CameraFileInfo? in
            guard let file = item as? ICCameraFile else { return nil }
            let name = file.name ?? file.originalFilename ?? "ملف"
            return CameraFileInfo(
                id: "usbfile:\(name):\(file.fileSize)",
                fileName: CameraInputValidation.safeFileName(name),
                fileSize: Int64(file.fileSize),
                format: (name as NSString).pathExtension.uppercased(),
                captureDate: file.creationDate)
        }.filter(\.isImage)
        if !files.isEmpty { onNewItems?(files) }
    }

    func cameraDevice(_ camera: ICCameraDevice, didRemove items: [ICCameraItem]) {}

    func cameraDevice(_ camera: ICCameraDevice, didRenameItems items: [ICCameraItem]) {}

    func cameraDevice(_ camera: ICCameraDevice,
                      didReceiveMetadata metadata: [AnyHashable: Any]?,
                      for item: ICCameraItem, error: Error?) {}

    func cameraDevice(_ camera: ICCameraDevice,
                      didReceiveThumbnail thumbnail: CGImage?,
                      for item: ICCameraItem, error: Error?) {}

    func cameraDevice(_ camera: ICCameraDevice, didReceivePTPEvent eventData: Data) {}

    func cameraDeviceDidChangeCapability(_ camera: ICCameraDevice) {}

    func cameraDeviceDidRemoveAccessRestriction(_ device: ICDevice) {}

    func cameraDeviceDidEnableAccessRestriction(_ device: ICDevice) {}

    func didRemove(_ device: ICDevice) {
        devices.removeValue(forKey: deviceKey(device))
        publishDevices()
    }

    func deviceDidBecomeReady(withCompleteContentCatalog device: ICCameraDevice) {
        if readyGate.claim() {
            readyContinuation?.resume()
            readyContinuation = nil
        }
    }
}
